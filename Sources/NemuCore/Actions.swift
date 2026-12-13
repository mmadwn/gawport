import Foundation

/// Device actions shared by the GUI and the CLI so both run the same path.
///
/// Every entry point resolves adb through `Engine.adb` and fails with a
/// user-facing error instead of silently doing nothing.
public enum Actions {
    public static func adb(for instance: Instance) throws -> Adb {
        guard let adb = Engine.adb(instance) else {
            throw NemuError.missingTool("adb")
        }
        return adb
    }

    public static func install(_ instance: Instance, apk: URL) throws -> CommandResult {
        try adb(for: instance).install(apk: apk)
    }

    public static func launch(_ instance: Instance, packageID: String) throws -> CommandResult {
        try adb(for: instance).launch(package: packageID)
    }

    public static func screenshotPNG(_ instance: Instance) throws -> Data {
        let data = try adb(for: instance).screenshotPNG()
        guard !data.isEmpty else { throw NemuError.failed("screencap returned no data") }
        return data
    }

    public static func keyEvent(_ instance: Instance, _ androidKey: Int) throws {
        _ = try adb(for: instance).shell("input keyevent \(androidKey)")
    }

    public static func tap(_ instance: Instance, x: Int, y: Int) throws {
        _ = try adb(for: instance).shell("input tap \(x) \(y)")
    }

    public static func setDisplaySize(_ instance: Instance, width: Int, height: Int) throws {
        _ = try adb(for: instance).shell("wm size \(width)x\(height)")
    }
}
