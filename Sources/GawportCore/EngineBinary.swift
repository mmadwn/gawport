import Foundation

/// An emulator build Gawport can run: one installed with an Android SDK, or a
/// binary built from source.
public struct EngineBinary: Equatable, Sendable {
    /// Older engines can crash, or stop sending frames, when they stream
    /// through shared memory on Apple silicon (Google issue 537802959).
    public static let minimumVersion = "37.2.12"
    /// The newest one Gawport was tested with. Later ones may run, but nobody
    /// has seen it, so they are only used when there is no other.
    public static let testedThrough = "37.3.10"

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

    /// A build from source is nobody's release, so it does not count.
    public var isTested: Bool { isSupported && version.map(Self.isUntested) == false }

    static func isUntested(_ version: String) -> Bool {
        version.compare(testedThrough, options: .numeric) == .orderedDescending
    }

    public var label: String { version.map { "Android Emulator \($0)" } ?? tr("Local build") }

    /// What Gawport knows about it, in a word or two.
    public var standing: String {
        isTested ? tr("tested") : isSupported ? tr("untested") : tr("too old, needs \(Self.minimumVersion)")
    }

    /// Every engine found on this Mac, newest first.
    public static var installed: [EngineBinary] {
        var seen = Set<String>()
        return Sdk.roots.map { $0.appendingPathComponent("emulator/emulator") }
            .filter { FileManager.default.isExecutableFile(atPath: $0.path)
                && seen.insert($0.resolvingSymlinksInPath().path).inserted }
            .map(EngineBinary.init)
            .sorted { ($0.version ?? "").compare($1.version ?? "", options: .numeric) == .orderedDescending }
    }

    /// The one to use when nobody picked any: the newest tested one, or else
    /// simply the newest.
    public static var automatic: EngineBinary? {
        let all = installed
        return all.first(where: \.isTested) ?? all.first
    }

    /// How to get from this engine to a tested one.
    public enum WayBack { case use, download }

    /// Nil when `current` is a tested one already.
    public static func wayBack(from current: EngineBinary?, automatic: EngineBinary? = automatic) -> WayBack? {
        current?.isTested == true ? nil : automatic?.isTested == true ? .use : .download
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
            throw GawportError.failed(tr("The chosen engine is gone: \(engine.url.path). Pick another one in Settings."))
        }
        guard engine.isSupported else {
            throw GawportError.failed(tr("Android Emulator \(engine.version ?? "") is too old: it can crash while streaming. Gawport needs \(minimumVersion) or later."))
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
