import Foundation

/// Device actions shared by the GUI and the CLI so both run the same path.
///
/// Every entry point resolves adb through `Engine.adb` and fails with a
/// user-facing error instead of silently doing nothing.
public enum Actions {
    public static func adb(for instance: Instance) throws -> Adb {
        guard let adb = Engine.adb(instance) else {
            throw GawportError.missingTool("adb")
        }
        return adb
    }

    public static func uninstall(_ instance: Instance, packageID: String) throws {
        let result = try adb(for: instance).uninstall(package: packageID)
        guard result.ok, result.out.contains("Success") else { throw GawportError.failed(result.combined) }
    }

    public static func closeApp(_ instance: Instance, packageID: String) throws {
        _ = try adb(for: instance).shell("am force-stop \(packageID)", timeout: Adb.probeTimeout)
    }

    public static func launch(_ instance: Instance, packageID: String) throws {
        let adb = try adb(for: instance)
        // Before Android 12, `am` ends well whatever happens.
        func opens() throws -> Bool {
            let result = try adb.launch(package: packageID)
            return result.ok && !result.combined.contains("Error:")
        }
        // Whoever opens an app that is off wants it on.
        func switchesOn() throws -> Bool {
            guard try adb.packages("-d").contains(packageID) else { return false }
            try GuestHome.setOn(true, packageID, on: instance)
            return true
        }
        guard try opens() || switchesOn() && opens() else { throw GawportError.failed(tr("\(packageID) has no app to open.")) }
    }

    public static func screenshotPNG(_ instance: Instance) throws -> Data {
        let data = try adb(for: instance).screenshotPNG()
        guard !data.isEmpty else { throw GawportError.failed(tr("Android sent no picture.")) }
        return data
    }

    public static func keyEvent(_ instance: Instance, _ androidKey: Int) throws {
        _ = try adb(for: instance).shell("input keyevent \(androidKey)")
    }

    /// Turns the whole display. Upright, apps choose their own orientation;
    /// landscape is forced, because most launchers and many apps refuse it.
    public static func rotate(_ instance: Instance, landscape: Bool) throws {
        let adb = try adb(for: instance)
        let sideways = landscape == (instance.width < instance.height)
        // Earlier versions faked landscape with a display size override.
        _ = try adb.shell("wm size reset; " + (sideways
            ? "wm fixed-to-user-rotation enabled; wm user-rotation lock 1"
            : "wm fixed-to-user-rotation default; wm user-rotation free 0"), timeout: Adb.probeTimeout)
    }
}

/// Where the app keeps pictures of the guest.
public enum Screenshots {
    public static func save(_ png: Data, of name: String) throws -> URL {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures/Gawport Screenshots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName(name, "png"))
        try png.write(to: url)
        return url
    }

    /// "Pixel-20261223-101500.png"
    public static func fileName(_ name: String, _ type: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(name.replacingOccurrences(of: "/", with: "-"))-\(formatter.string(from: Date())).\(type)"
    }
}
