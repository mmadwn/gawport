import Foundation

/// An emulator build Nemu can run: one installed with an Android SDK, or a
/// binary built from source.
public struct EngineBinary: Equatable, Sendable {
    /// Older engines can crash, or stop sending frames, when they stream
    /// through shared memory on Apple silicon (Google issue 537802959).
    public static let minimumVersion = "37.2.12"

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

    public var label: String { version.map { "Android Emulator \($0)" } ?? "Local build" }

    /// Every engine found on this Mac, newest first.
    public static var installed: [EngineBinary] {
        var seen = Set<String>()
        return Sdk.roots.map { $0.appendingPathComponent("emulator/emulator") }
            .filter { FileManager.default.isExecutableFile(atPath: $0.path)
                && seen.insert($0.resolvingSymlinksInPath().path).inserted }
            .map(EngineBinary.init)
            .sorted { ($0.version ?? "").compare($1.version ?? "", options: .numeric) == .orderedDescending }
    }

    /// The engine the next boot uses: `NEMU_ENGINE_BIN`, then the one picked in
    /// Settings, then the newest installed one.
    public static var current: EngineBinary? {
        let picked = ProcessInfo.processInfo.environment["NEMU_ENGINE_BIN"] ?? NemuSettings.load().enginePath
        if let picked { return EngineBinary(url: URL(fileURLWithPath: picked).standardizedFileURL) }
        return installed.first
    }

    /// `current`, or an error that says how to get an engine that works.
    static func usable() throws -> EngineBinary {
        guard let engine = current, FileManager.default.isExecutableFile(atPath: engine.url.path) else {
            throw NemuError.failed(current.map { "The chosen engine is gone: \($0.url.path). Pick another one in Settings." }
                ?? "No Android Emulator found. Install it with: sdkmanager emulator")
        }
        guard engine.isSupported else {
            throw NemuError.failed("""
            Android Emulator \(engine.version ?? "") is too old: it can crash while streaming. \
            Nemu needs \(minimumVersion) or later. Update it with: sdkmanager emulator
            """)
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

/// Choices that hold for every instance, shared by the app and `nemuctl`.
public struct NemuSettings: Codable, Equatable, Sendable {
    /// Nil picks the newest installed engine.
    public var enginePath: String?

    private static var file: URL { NemuPaths.support.appendingPathComponent("settings.json") }

    public init() {}

    public static func load() -> NemuSettings {
        guard let data = try? Data(contentsOf: file) else { return NemuSettings() }
        return (try? JSONDecoder().decode(NemuSettings.self, from: data)) ?? NemuSettings()
    }

    public func save() throws {
        try NemuPaths.ensure()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.file, options: .atomic)
    }
}
