import Foundation

/// An app file as it is passed around: one APK, or an archive of an APK in
/// parts (.apks, .apkm, .xapk), sometimes with game data next to it.
public enum AppPackage {
    public static let extensions = ["apk", "apks", "apkm", "xapk"]

    struct Contents: Equatable {
        /// Paths of the APKs to install together.
        var apks: [String]
        /// Paths of game data, which goes to `Android/obb/<package>/`.
        var data: [String]
    }

    public static func install(_ file: URL, on instance: Instance) throws {
        let adb = try Actions.adb(for: instance)
        // For a device that has been running since before this Gawport.
        OtherGraphics.giveOnce(to: instance)
        guard file.pathExtension.lowercased() != "apk" else { return try check(adb.install(apk: file)) }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gawport-app-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let unpacked = try Shell.run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-qq", "-o", file.path, "-d", folder.path])
        guard unpacked.ok else { throw GawportError.failed(tr("“\(file.lastPathComponent)” is damaged or not an app archive.")) }

        let contents = try choose(from: regularFiles(in: folder))
        let paths = contents.apks.map { folder.appendingPathComponent($0).path }
        try check(adb.run([paths.count == 1 ? "install" : "install-multiple", "-r"] + paths))
        for path in contents.data {
            // main.12.com.example.game.obb names the package it belongs to.
            let name = (path as NSString).lastPathComponent
            let parts = name.split(separator: ".")
            guard parts.count > 3 else { continue }
            let package = parts[2...].dropLast().joined(separator: ".")
            guard package.range(of: "^[A-Za-z0-9_.]+$", options: .regularExpression) != nil else { continue }
            let target = "/sdcard/Android/obb/\(package)/"
            _ = try adb.shell("mkdir -p \(target)", timeout: Adb.probeTimeout)
            try check(adb.run(["push", folder.appendingPathComponent(path).path, target + name]))
        }
    }

    private static func check(_ result: CommandResult) throws {
        guard result.ok, !result.out.contains("Failure [") else { throw GawportError.failed(result.combined) }
    }

    /// Links are left out: an archive must not reach files outside of it.
    private static func regularFiles(in folder: URL) -> [String] {
        guard let all = FileManager.default.enumerator(atPath: folder.path) else { return [] }
        var files: [String] = []
        while let path = all.nextObject() as? String {
            if all.fileAttributes?[.type] as? FileAttributeType == .typeRegular { files.append(path) }
        }
        return files
    }

    /// Picks what this guest needs: an archive holds parts for every kind of
    /// phone, and Android refuses parts for another processor.
    static func choose(from files: [String]) throws -> Contents {
        let data = files.filter { $0.hasSuffix(".obb") }.sorted()
        var apks = files.filter { $0.lowercased().hasSuffix(".apk") }.sorted()
        if let universal = apks.first(where: { ($0 as NSString).lastPathComponent == "universal.apk" }) {
            return Contents(apks: [universal], data: data)
        }
        // bundletool keeps parts in splits/ and whole APKs for old phones next to it.
        let splits = apks.filter { $0.hasPrefix("splits/") }
        if !splits.isEmpty { apks = splits }
        let others = ["armeabi", "x86", "mips", "riscv"]
        let arm64 = apks.filter { $0.contains("arm64") }
        apks = apks.filter { path in
            let name = (path as NSString).lastPathComponent
            return !others.contains { name.contains($0) } || arm64.isEmpty && name.contains("armeabi_v7a")
        }
        guard !apks.isEmpty else { throw GawportError.failed(tr("This archive has no app for this device.")) }
        return Contents(apks: apks, data: data)
    }
}
