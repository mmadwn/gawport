import Foundation

public struct Adb: Sendable {
    /// Limit for the commands the GUI repeats on a timer, so a hung adb cannot
    /// hold a queue for good.
    public static let probeTimeout: TimeInterval = 15

    public let exe: URL
    public let serial: String

    public init?(serial: String) {
        guard let exe = Sdk.adb else { return nil }
        self.exe = exe
        self.serial = serial
    }

    private func base(_ args: [String]) -> [String] { ["-s", serial] + args }

    public func run(_ args: [String], timeout: TimeInterval? = nil) throws -> CommandResult {
        try Shell.run(exe, base(args), timeout: timeout)
    }

    /// Like `run`, with a file as the input and the output byte for byte.
    func raw(_ args: [String], input: URL? = nil, timeout: TimeInterval? = nil) throws -> (status: Int32, out: Data, err: Data) {
        try Shell.raw(exe, base(args), input: input, timeout: timeout)
    }

    /// Runs a command in the guest and returns what it prints. Throws when it
    /// fails, or never gets there.
    public func shell(_ command: String, timeout: TimeInterval? = nil) throws -> String {
        let result = try run(["shell", command], timeout: timeout)
        guard result.ok else {
            throw GawportError.failed(result.combined.isEmpty ? tr("Android did not accept the command.") : result.combined)
        }
        return result.out
    }

    public func shellData(_ command: String, timeout: TimeInterval? = nil) throws -> Data {
        try Shell.data(exe, base(["exec-out", command]), timeout: timeout)
    }

    public func isBooted() -> Bool { bootState() == .ready }

    enum BootState { case silent, starting, ready }

    /// Android answers well before it is up.
    func bootState() -> BootState {
        guard let r = try? run(["shell", "getprop", "sys.boot_completed"], timeout: Self.probeTimeout), r.ok else { return .silent }
        return r.out == "1" ? .ready : .starting
    }

    /// Android wants someone to confirm this Mac's key on its screen first.
    var needsApproval: Bool {
        (try? run(["get-state"], timeout: Self.probeTimeout))?.err.contains("unauthorized") == true
    }

    /// The size before rotation (`wm size`) and the rotation in quarter turns.
    public func displayState() -> (size: PixelSize, rotation: Int)? {
        guard let out = try? shell("wm size; dumpsys window | grep -m1 'Display{#0'; true", timeout: Self.probeTimeout)
        else { return nil }
        return Self.displayState(from: out)
    }

    public static func displayState(from output: String) -> (size: PixelSize, rotation: Int)? {
        var size: PixelSize?
        var rotation = 0
        for line in output.split(whereSeparator: \.isNewline) {
            // "Physical size: 720x1600", then "Override size: ..." when set.
            if let value = line.range(of: " size: ") {
                let sides = line[value.upperBound...].split(separator: "x").compactMap { Int($0) }
                if sides.count == 2, sides.allSatisfy({ $0 > 0 }) { size = PixelSize(sides[0], sides[1]) }
            } else if let r = line.range(of: "ROTATION_") {
                rotation = (Int(line[r.upperBound...].prefix { $0.isNumber }) ?? 0) / 90 % 4
            }
        }
        return size.map { ($0, rotation) }
    }

    /// The package whose activity is in front.
    public func frontApp() -> String? {
        guard let out = try? shell("dumpsys activity activities | grep -m1 topResumedActivity", timeout: Self.probeTimeout)
        else { return nil }
        // topResumedActivity=ActivityRecord{25412432 u0 com.example/.MainActivity t31}
        return out.split(separator: " ").first { $0.contains("/") }?.split(separator: "/").first.map(String.init)
    }

    public func screenshotPNG() throws -> Data {
        try shellData("screencap -p", timeout: Self.probeTimeout)
    }

    /// The screen, to remember a device by. Empty while Android asks there whether to switch it off, and after a yes.
    public func glance() throws -> Data {
        try shellData("""
        [ -n "$(getprop sys.shutdown.requested)" ] || dumpsys window displays 2>/dev/null | grep 'mCurrentFocus=.*ActionsDialog' >/dev/null || screencap -p
        """, timeout: Self.probeTimeout)
    }

    public func install(apk: URL) throws -> CommandResult {
        try run(["install", "-r", apk.path])
    }

    /// Every package, or only those that somebody installed (-3), that are on (-e) or off (-d).
    func packages(_ which: String = "") throws -> [String] {
        try Self.packageNames(from: shell("pm list packages \(which)", timeout: Self.probeTimeout))
    }

    /// Parses `pm list packages` output: one `package:<name>` per line, LF or
    /// CRLF, blank lines ignored, sorted.
    public static func packageNames(from output: String) -> [String] {
        output.split(whereSeparator: { $0.isNewline })
            .map { $0.replacingOccurrences(of: "package:", with: "")
                      .trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted()
    }

    public func uninstall(package: String) throws -> CommandResult { try run(["uninstall", package], timeout: 60) }

    /// Opens an app the way a launcher does. `monkey` is shorter, and turned a rotated device upright again.
    public func launch(package: String) throws -> CommandResult {
        let intent = "-a android.intent.action.MAIN -c android.intent.category.LAUNCHER"
        // The first of its activities, like the one that the list of apps has the name and the icon of.
        return try run(["shell", "a=$(cmd package query-activities --brief \(intent) \(package) | grep -m 1 -o '\(package)/[^ ]*') && am start \(intent) -f 0x10200000 -n \"$a\""])
    }

    /// False when the engine was not reached, as in its first seconds.
    func kill() -> Bool { (try? run(["emu", "kill"], timeout: Self.probeTimeout))?.ok == true }
}
