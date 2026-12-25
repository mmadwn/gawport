import Foundation

public enum Sdk {
    /// The SDK that Gawport downloads into. Android Studio's stays as it is.
    public static var managed: URL { GawportPaths.support.appendingPathComponent("sdk") }

    /// Places an SDK can be, in the order Gawport looks for tools and images.
    static var roots: [URL] {
        let env = ProcessInfo.processInfo.environment
        return [env["ANDROID_SDK_ROOT"], env["ANDROID_HOME"]].compactMap { $0 }.map { URL(fileURLWithPath: $0) }
            + [managed, FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Android/sdk")]
    }

    /// The SDK that has this image; the engine needs it whole.
    static func root(with image: SystemImage) -> URL? {
        roots.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(image.path).path) }
    }

    public static var adb: URL? {
        roots.map { $0.appendingPathComponent("platform-tools/adb") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}

public enum GawportPaths {
    public static let support: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Gawport")
    public static let logs: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Gawport")
    public static var instances: URL { support.appendingPathComponent("instances.json") }
    public static var keymaps: URL { support.appendingPathComponent("keymaps") }
    public static var avdRoot: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".android/avd") }

    /// Something of ours that ships with Gawport. In the app bundle it is next to the folder of the programs.
    /// `variable` names the one to use without a bundle.
    public static func bundled(_ name: String, or variable: String) -> URL? {
        let file = ProcessInfo.processInfo.environment[variable].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/\(name)")
        return file.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// The engine resolves its own files from $HOME.
    static var engineHome: URL {
        ProcessInfo.processInfo.environment["HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    public static func ensure() throws {
        for dir in [support, logs, keymaps] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    public static func logFile(_ avd: String) -> URL {
        logs.appendingPathComponent("\(avd).log")
    }

    public static func keymapFile(_ avd: String) -> URL {
        keymaps.appendingPathComponent("\(avd).json")
    }
}
