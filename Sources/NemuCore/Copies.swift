import Foundation

/// Whole instances as files: a copy next to the original, or one file to keep.
extension Engine {
    /// State that belongs to one run or one place. Snapshots stay behind too:
    /// they are tied to the exact disk they were saved with.
    private static let leftBehind = ["snapshots", "multiinstance.lock", "hardware-qemu.ini.lock", "hardware-qemu.ini",
                                     "tmpAdbCmds", "emu-launch-params.txt", "snapshot.trace", "read-snapshot.txt"]

    /// Copies a stopped instance. On APFS both share their blocks until one
    /// changes, so it is quick and takes no space at first.
    public static func clone(_ instance: Instance, named name: String) throws -> Instance {
        try requireStopped(instance)
        return try adopt(name: name, like: instance) { folder in
            try copy(instance.avdDir, to: folder)
        }
    }

    /// Writes a stopped instance into one file.
    public static func backUp(_ instance: Instance, to file: URL) throws {
        try requireStopped(instance)
        try inScratch(near: file) { scratch in
            try copy(instance.avdDir, to: scratch.appendingPathComponent("avd"))
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(instance).write(to: scratch.appendingPathComponent("instance.json"))
            let partial = file.appendingPathExtension("partial")
            defer { try? FileManager.default.removeItem(at: partial) }
            try archive(["archive", "-d", scratch.path, "-o", partial.path, "-a", "lz4"])
            _ = try FileManager.default.replaceItemAt(file, withItemAt: partial)
        }
    }

    /// Brings a backup back as a new instance.
    public static func restoreBackup(_ file: URL, named name: String? = nil) throws -> Instance {
        try NemuPaths.ensure()
        try FileManager.default.createDirectory(at: NemuPaths.avdRoot, withIntermediateDirectories: true)
        return try inScratch(near: NemuPaths.avdRoot.appendingPathComponent("x")) { scratch in
            try archive(["extract", "-d", scratch.path, "-i", file.path])
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let avd = scratch.appendingPathComponent("avd")
            guard let data = try? Data(contentsOf: scratch.appendingPathComponent("instance.json")),
                  let original = try? decoder.decode(Instance.self, from: data),
                  FileManager.default.fileExists(atPath: avd.appendingPathComponent("config.ini").path) else {
                throw NemuError.failed("“\(file.lastPathComponent)” is not a Nemu backup.")
            }
            return try adopt(name: name ?? original.name, like: original) { folder in
                try FileManager.default.moveItem(at: avd, to: folder)
            }
        }
    }

    private static func requireStopped(_ instance: Instance) throws {
        guard EngineProcess.pid(of: instance) == nil else {
            throw NemuError.failed("Stop \(instance.name) first: a disk that is in use cannot be copied safely.")
        }
    }

    private static func copy(_ avd: URL, to target: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        for item in try fm.contentsOfDirectory(atPath: avd.path) where !leftBehind.contains(item) {
            try fm.copyItem(at: avd.appendingPathComponent(item), to: target.appendingPathComponent(item))
        }
    }

    /// Lists a new instance around AVD files that `fill` puts in place.
    private static func adopt(name: String, like original: Instance, _ fill: (URL) throws -> Void) throws -> Instance {
        let name = try validName(name)
        guard let images = SystemImage(id: original.systemImage).map({ _ in original.systemImage }),
              Sdk.roots.contains(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent(
                images.replacingOccurrences(of: ";", with: "/")).path) }) else {
            throw NemuError.failed("This instance needs \(original.systemImage), which is not installed.")
        }
        let listed = InstanceStore.shared.all
        let id = String((avdIDsOnDisk().union(listed.compactMap { Int($0.id) }).max() ?? 0) + 1)
        var copy = original
        (copy.id, copy.name, copy.avdName) = (id, name, "nemu_\(id)")
        (copy.createdAt, copy.lastPid, copy.sharesFolder, copy.forwardsNotifications) = (Date(), 0, nil, nil)
        copy.port = allocatePort(excluding: Set(listed.map(\.port)))
        do {
            try fill(copy.avdDir)
            var config = try ConfigFile(url: copy.configFile)
            // A backup may come from someone else; it must not point the engine
            // at files outside its own folder.
            config.remove { $0.contains("=/") || $0.contains("..") }
            config["avd.id"] = copy.avdName
            config["avd.name"] = copy.avdName
            config["avd.ini.displayname"] = name
            try config.write(to: copy.configFile)
            let release = copy.systemImage.split(separator: ";").dropFirst().first.map(String.init) ?? "android-36.1"
            try "avd.ini.encoding=UTF-8\npath=\(copy.avdDir.path)\npath.rel=avd/\(copy.avdName).avd\ntarget=\(release)\n"
                .write(to: copy.avdIni, atomically: true, encoding: .utf8)
        } catch {
            try? FileManager.default.removeItem(at: copy.avdDir)
            try? FileManager.default.removeItem(at: copy.avdIni)
            throw error
        }
        InstanceStore.shared.add(copy)
        return copy
    }

    /// A folder on the same volume as `url`, so moving out of it is instant.
    private static func inScratch<T>(near url: URL, _ work: (URL) throws -> T) throws -> T {
        let scratch = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                  appropriateFor: url.deletingLastPathComponent(), create: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        return try work(scratch)
    }

    private static func archive(_ arguments: [String]) throws {
        let result = try Shell.run(URL(fileURLWithPath: "/usr/bin/aa"), arguments)
        guard result.ok else { throw NemuError.failed(result.combined.isEmpty ? "The archive could not be read." : result.combined) }
    }
}
