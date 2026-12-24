import Foundation

/// An emulator build Gawport can run: one installed with an Android SDK, or a
/// binary built from source.
public struct EngineBinary: Equatable, Sendable {
    /// Older engines can crash, or stop sending frames, when they stream
    /// through shared memory on Apple silicon (Google issue 537802959).
    public static let minimumVersion = "37.2.12"
    /// The one that Gawport was tested with. Later ones may run, but nobody
    /// has seen it, so they are only used when there is no other.
    public static let testedVersion = "37.3.10"

    public let url: URL
    /// Nil for a build from source, which has no release number.
    public let version: String?

    public init(url: URL) {
        self.url = url
        let properties = url.deletingLastPathComponent().appendingPathComponent("source.properties")
        version = (try? ConfigFile(url: properties))?["Pkg.Revision"]
    }

    public var isSupported: Bool {
        version.map { $0.compare(Self.minimumVersion, options: .numeric) != .orderedAscending } ?? true
    }

    /// The very one. Those between the oldest that works and this one are
    /// accepted, and nothing more is said about them.
    public var isTested: Bool { version == Self.testedVersion }

    /// Later than the tested one, or a build from source, which is nobody's release.
    public var isUntested: Bool { version.map(Self.isUntested) ?? true }

    static func isUntested(_ version: String) -> Bool {
        version.compare(testedVersion, options: .numeric) == .orderedDescending
    }

    private var isAccepted: Bool { isSupported && !isUntested }

    public var label: String { version.map { "Android Emulator \($0)" } ?? tr("Local build") }

    /// What Gawport knows about it, in a word or two. Nil when there is nothing to say.
    public var standing: String? {
        isTested ? tr("tested") : isUntested ? tr("untested") : isSupported ? nil : tr("too old, needs \(Self.minimumVersion)")
    }

    /// "Android Emulator 37.3.10 (tested)"
    public var fullLabel: String { standing.map { "\(label) (\($0))" } ?? label }

    /// Every engine found on this Mac, newest first.
    public static var installed: [EngineBinary] {
        var seen = Set<String>()
        return Sdk.roots.map { $0.appendingPathComponent("emulator/emulator") }
            .filter { FileManager.default.isExecutableFile(atPath: $0.path)
                && seen.insert($0.resolvingSymlinksInPath().path).inserted }
            .map(EngineBinary.init)
            .sorted { ($0.version ?? "").compare($1.version ?? "", options: .numeric) == .orderedDescending }
    }

    /// The one to use when nobody picked any: the newest up to the tested one,
    /// or else simply the newest.
    public static var automatic: EngineBinary? {
        let all = installed
        return all.first(where: \.isAccepted) ?? all.first
    }

    /// Whether devices can run without a download. An engine that was picked and is too old does not count
    /// when a good one is there: the error of a start says to choose that one in Settings.
    public static var isInstalled: Bool {
        automatic?.isSupported == true || current.map { $0.isSupported && FileManager.default.isExecutableFile(atPath: $0.url.path) } == true
    }

    /// How to get from an engine that is too old or untested to a better one.
    public enum WayBack { case use, download }

    public static func wayBack(from current: EngineBinary?, automatic: EngineBinary? = automatic) -> WayBack? {
        current?.isAccepted == true ? nil : automatic?.isAccepted == true ? .use : .download
    }

    /// The engine the next boot uses: `GAWPORT_ENGINE_BIN`, then the one picked in
    /// Settings, then the automatic one.
    public static var current: EngineBinary? {
        let picked = ProcessInfo.processInfo.environment["GAWPORT_ENGINE_BIN"] ?? GawportSettings.load().enginePath
        if let picked { return EngineBinary(url: URL(fileURLWithPath: picked).standardizedFileURL) }
        return automatic
    }

    /// `current`, or an error that says how to get an engine that works.
    static func usable() throws -> EngineBinary {
        guard let engine = current else { throw GawportError.failed(tr("The Android Emulator is not installed.")) }
        guard FileManager.default.isExecutableFile(atPath: engine.url.path) else {
            throw GawportError.failed(tr("The chosen Android Emulator is gone: \(engine.url.path). Choose another one in Settings."))
        }
        guard engine.isSupported else {
            throw GawportError.failed(tr("Android Emulator \(engine.version ?? "") is too old: it can crash while it shows a device. Gawport needs \(minimumVersion) or later. Choose another one in Settings."))
        }
        return engine
    }

    /// What a binary from a build tree needs to find its libraries. It sits in
    /// `<objs>/qemu/<os>-<arch>/`; the SDK's launcher sets this up by itself.
    var environment: [String: String] {
        guard url.lastPathComponent.hasPrefix("qemu-system-") else { return [:] }
        let objs = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return ["ANDROID_EMULATOR_LAUNCHER_DIR": objs.path,
                "DYLD_LIBRARY_PATH": ["lib64", "lib64/qt/lib"]
                    .map { objs.appendingPathComponent($0).path }.joined(separator: ":")]
    }
}
