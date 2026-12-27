import Foundation

/// The disk with what people keep on a device. The engine makes it at the first start, and only with 1.2 times the
/// storage free, although the file is empty and grows as it fills. So Gawport makes the same one before: the size that
/// was chosen, none of it written, with the file system that the engine would put into it, by the engine's own tools.
enum DataDisk {
    /// In the log of the run that a disk of ours was made for.
    private static let mark = "Gawport made the disk of this device"

    static func file(_ avd: URL) -> URL { avd.appendingPathComponent("userdata-qemu.img") }

    /// Only for the engine that this was seen working with, and only for images whose disk starts empty: before
    /// Android 35 they bring one along. For all others the engine makes it, as it always did.
    static func canMake(for systemImage: String) -> Bool {
        guard let engine = EngineBinary.current, engine.isTested, let image = SystemImage(id: systemImage), let sdk = Sdk.root(with: image) else { return false }
        return ["bin64/mkfs.ext4", "qemu-img"].allSatisfy { FileManager.default.isExecutableFile(atPath: tool($0, of: engine).path) }
            && FileManager.default.fileExists(atPath: sdk.appendingPathComponent(image.path + "/data/empty_data_disk").path)
    }

    private static func tool(_ name: String, of engine: EngineBinary) -> URL { engine.url.deletingLastPathComponent().appendingPathComponent(name) }

    /// Before a first start. True when there is one of ours now; without it the engine makes its own.
    static func make(for instance: Instance, by engine: EngineBinary, lastLog: String) -> Bool {
        let fm = FileManager.default, disk = file(instance.avdDir)
        // The engine lays its own file over the disk before Android runs. If it quit without that, it did not take
        // ours, in which nothing was written yet, and gets to make its own.
        if lastLog.contains(GuestHelper.mark + mark), LifecycleStore.shared.snapshot(instance.avdName).failure?.kind == .engineExited,
           !fm.fileExists(atPath: disk.path + ".qcow2") {
            try? fm.removeItem(at: disk)
            return false
        }
        guard !fm.fileExists(atPath: disk.path), canMake(for: instance.systemImage),
              let size = (try? ConfigFile(url: instance.configFile))?["disk.dataPartition.size"], size.hasSuffix("G"),
              let gigabytes = UInt64(size.dropLast()), Engine.storageSizes.contains(Int(gigabytes)) else { return false }
        // Whoever finds the disk under its name takes it for a whole one.
        let plain = disk.appendingPathExtension("plain"), packed = disk.appendingPathExtension("packed")
        defer { [plain, packed].forEach { try? fm.removeItem(at: $0) } }
        do {
            try Data().write(to: plain)
            let handle = try FileHandle(forWritingTo: plain)
            try handle.truncate(atOffset: gigabytes << 30)
            try handle.close()
            // Every option is what `tune2fs -l` says about a disk of the engine's. The journal is zeros, which the file is already.
            guard try Shell.run(tool("bin64/mkfs.ext4", of: engine), [
                "-q", "-F", "-t", "ext4", "-b", "4096", "-I", "256", "-m", "0", "-E", "lazy_journal_init=1",
                "-O", "none,has_journal,ext_attr,resize_inode,filetype,extent,sparse_super,large_file,uninit_bg", plain.path,
            ], timeout: 60).ok,
                // As the engine keeps its own. Restored from a backup, a plain file would take all of its size.
                try Shell.run(tool("qemu-img", of: engine), ["convert", "-f", "raw", "-O", "qcow2", plain.path, packed.path], timeout: 60).ok
            else { return false }
            try fm.moveItem(at: packed, to: disk)
            return true
        } catch { return false }
    }

    static func note(in instance: Instance) { GuestHelper.note(mark, in: instance.logFile, isFirst: true) }
}
