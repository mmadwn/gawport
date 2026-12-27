import Foundation

/// The room on the disk that a start needs, and what there is. Android Emulator refuses to start without it. It
/// counts the plain free blocks, so what macOS could clear away is no room.
public struct Room: Codable, Equatable, Sendable {
    public let needed: Int64, free: Int64
    /// The storage of a device that has never started, if one with less of it would start.
    private let storageGB: Int?

    /// Every start needs this much, also of a device that has its disk. A first start writes about as much.
    private static let least: Int64 = 2 << 30

    private init(needed: Int64, free: Int64) { (self.needed, self.free, storageGB) = (needed, free, nil) }

    private init(storageGB: Int?, others: Int = 0, isRefused: Bool = false) {
        // Its disk only grows as it fills, but the engine wants a fifth more than all of it once.
        func space(_ storageGB: Int) -> Int64 { Int64((Double(storageGB << 30) * 1.2).rounded(.up)) + Int64(others) * Self.least }
        let smallest = Engine.storageSizes[0], free = Self.free
        needed = storageGB.map(space) ?? Self.least
        self.free = isRefused ? min(free, needed - 1) : free
        self.storageGB = storageGB.flatMap { $0 > smallest && free >= space(smallest) ? $0 : nil }
    }

    /// For a device that is yet to be made. Others that have not been up yet will take their part before it.
    public static func toCreate(storageGB: Int?) -> Room {
        Room(storageGB: storageGB, others: InstanceStore.shared.all.filter {
            storage(ofUnstarted: $0.avdDir) != nil || $0.isNew && [.spawning, .booting].contains(LifecycleStore.shared.snapshot($0.avdName).phase)
        }.count)
    }

    /// `isRefused`: the engine has said that it is too little, and there may be more again by now.
    static func toStart(_ avd: URL, isRefused: Bool = false) -> Room { Room(storageGB: storage(ofUnstarted: avd), isRefused: isRefused) }

    /// Nil once the engine has made the disk. Without a size it makes one of 6 GB.
    static func storage(ofUnstarted avd: URL) -> Int? {
        guard !FileManager.default.fileExists(atPath: avd.appendingPathComponent("userdata-qemu.img").path) else { return nil }
        return (try? ConfigFile(url: avd.appendingPathComponent("config.ini")))?["disk.dataPartition.size"].flatMap { Int($0.dropLast()) } ?? 6
    }

    /// What a new device gets unless somebody chooses: 16 GB, or less if only that starts.
    public static var usualStorage: Int { Engine.storageSizes.last { $0 <= 16 && toCreate(storageGB: $0).isEnough } ?? Engine.storageSizes[0] }

    public static var free: Int64 {
        // For the tests and the gallery.
        if let given = ProcessInfo.processInfo.environment["GAWPORT_FREE_SPACE"].flatMap(Int64.init) { return given }
        var volume = statvfs()
        guard statvfs(GawportPaths.avdRoot.path, &volume) == 0 || statvfs(NSHomeDirectory(), &volume) == 0 else { return .max }
        return Int64(volume.f_bavail) * Int64(volume.f_frsize)
    }

    public var isEnough: Bool { free >= needed }

    /// Never less than it takes, and never more than there is.
    public var neededGB: Int { Self.roundedUp(needed) }
    public var freeGB: Int { Int(free / 1_000_000_000) }
    fileprivate static func roundedUp(_ bytes: Int64) -> Int { Int((bytes + 999_999_999) / 1_000_000_000) }

    /// Why it does not start, and what to do.
    public var words: String {
        let missing = Self.roundedUp(max(1, needed - free))
        guard let storageGB else {
            return tr("Android needs \(neededGB) GB of free space to start, and this Mac has \(freeGB) GB. Free up at least \(missing) GB first.")
        }
        return tr("The first start of a device with \(storageGB) GB of storage needs \(neededGB) GB of free space, and this Mac has \(freeGB) GB. Free up \(missing) GB, or create a device with less storage.")
    }

    func check() throws { if !isEnough { throw GawportError.failed(words) } }
}

extension Room {
    /// What it takes to save the state of a device: all of its memory, and what the next start needs. The state of the
    /// stop before makes way for it. The engine would save into the last free bytes, and then the device does not start.
    public static func toSave(_ instance: Instance) -> Room {
        let old = instance.avdDir.appendingPathComponent("snapshots/\(Engine.quickBoot)")
        let files = (try? FileManager.default.contentsOfDirectory(at: old, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])) ?? []
        let taken = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
        return Room(needed: Int64(instance.memoryMB << 20 - taken) + least, free: free)
    }

    /// Said before a stop that saves no state.
    public var unsaved: String {
        tr("This Mac has \(freeGB) GB of free space, and saving the state of the device needs \(neededGB) GB. Without it, whatever is open on the device and not saved is lost, and the next start takes longer. Its apps, accounts and files stay.")
    }
}

/// Little room, but enough to start. A device that runs makes macOS move up to 5 GB of memory to the disk, and saving
/// its state takes about 4 GB. Nothing is held up for that: people are told, once for each start, and again when the
/// disk is about to be full.
public struct LowSpace: Equatable, Sendable {
    /// It is said below the first and over from the second. Memory comes and goes on the disk by the gigabyte, and
    /// must not use up the one time that it is said.
    private static let little: Int64 = 10_000_000_000, enough: Int64 = 12_000_000_000
    /// With nothing left, Android freezes for good, and files that it was writing are broken. macOS takes a
    /// gigabyte at a time for memory, so this is where there is still time to do something.
    private static let critical: Int64 = 3_000_000_000, better: Int64 = 4_000_000_000

    /// The start that people were last told about.
    public private(set) var told: Date?
    /// True while the disk is about to be full.
    public private(set) var isCritical = false
    private var freeGB: Int?, missingGB = 0

    public init() {}

    /// `run`: when the device was started. Nil while it is off.
    public mutating func look(run: Date?, free: Int64 = Room.free) {
        let isShown = freeGB != nil && told == run
        isCritical = run != nil && free < (isCritical ? Self.better : Self.critical)
        guard let run, isCritical || isShown || told != run, free < (isShown ? Self.enough : Self.little) else { return freeGB = nil }
        (told, freeGB, missingGB) = (run, Int(max(0, free) / 1_000_000_000), Room.roundedUp(Self.enough - free))
    }

    /// Nil when there is nothing to say.
    public var words: String? {
        if isCritical, let freeGB {
            return tr("This Mac has less than \(freeGB + 1) GB of free space left. With none, Android freezes and loses what it was writing. Free up some space, or stop the device.")
        }
        return freeGB.map { tr("This Mac has \($0) GB of free space, and a running device may need about 9 GB more. If the space runs out, the device may end unexpectedly or lose its last state. Free up at least \(missingGB) GB.") }
    }
}
