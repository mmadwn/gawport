import Darwin
import Foundation

public struct Instance: Codable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var avdName: String
    public var port: Int
    public var cores: Int
    public var memoryMB: Int
    public var width: Int
    public var height: Int
    public var dpi: Int
    public var systemImage: String
    public var device: String
    public var createdAt: Date
    public var lastPid: Int32
    /// Nil in lists from before there was a choice.
    public var graphicsDriver: GraphicsDriver?
    /// The guest's cameras show this Mac's camera instead of a test scene.
    public var usesMacCamera: Bool?
    /// The guest's microphone hears this Mac's.
    public var usesMacMicrophone: Bool?
    /// Keeps `SharedFolder` in sync while the app runs.
    public var sharesFolder: Bool?
    /// Shows the guest's notifications on the Mac while the app runs.
    public var forwardsNotifications: Bool?
    /// False for a new one that is still to get Gawport's wallpaper, true once it was set or left out for
    /// one that somebody chose. Nil for those from before there was one: what they show is a choice too.
    public var hasWallpaper: Bool?
    /// The same for our home screen and the short list of apps, which come together.
    public var hasHome: Bool?
    /// Starts at which Android refused our home screen, as long as it is still to come.
    var homeRefusals: Int?
    /// Apps of the short list that somebody switched on in Gawport. They stay on.
    var keptOn: Set<String>?
    /// Whether the app shows everything that came with Android. Nil until somebody opens or closes it.
    public var showsAllApps: Bool?

    public init(id: String, name: String, avdName: String, port: Int,
                cores: Int, memoryMB: Int, width: Int, height: Int, dpi: Int,
                systemImage: String, device: String, createdAt: Date, lastPid: Int32,
                graphicsDriver: GraphicsDriver? = nil, hasWallpaper: Bool? = nil, hasHome: Bool? = nil) {
        self.id = id
        self.name = name
        self.avdName = avdName
        self.port = port
        self.cores = cores
        self.memoryMB = memoryMB
        self.width = width
        self.height = height
        self.dpi = dpi
        self.systemImage = systemImage
        self.device = device
        self.createdAt = createdAt
        self.lastPid = lastPid
        self.graphicsDriver = graphicsDriver
        self.hasWallpaper = hasWallpaper
        self.hasHome = hasHome
    }

    /// It still gets our wallpaper or our home screen after its first start.
    public var isNew: Bool { hasWallpaper == false || hasHome == false }
    public var serial: String { "emulator-\(port)" }
    public var grpcPort: Int { port + 1000 }
    public var isRunning: Bool { EngineProcess.isEngine(lastPid, avd: avdName) }
    public var avdDir: URL { GawportPaths.avdRoot.appendingPathComponent("\(avdName).avd") }
    public var avdIni: URL { GawportPaths.avdRoot.appendingPathComponent("\(avdName).ini") }
    public var configFile: URL { avdDir.appendingPathComponent("config.ini") }
    public var logFile: URL { GawportPaths.logFile(avdName) }
}


/// Named display configurations for instance hardware settings.
public struct ResolutionPreset: Sendable {
    public let name: String
    public let width: Int
    public let height: Int
    public let dpi: Int

    public var label: String { "\(name) (\(width)x\(height) @ \(dpi))" }

    public init(name: String, width: Int, height: Int, dpi: Int) {
        self.name = name
        self.width = width
        self.height = height
        self.dpi = dpi
    }

    public static let all: [ResolutionPreset] = [
        ResolutionPreset(name: "720p", width: 720, height: 1600, dpi: 320),
        ResolutionPreset(name: "1080p", width: 1080, height: 1920, dpi: 440),
        ResolutionPreset(name: "1440p", width: 1440, height: 2560, dpi: 560),
        ResolutionPreset(name: "720p-land", width: 1600, height: 720, dpi: 320),
        ResolutionPreset(name: "1080p-land", width: 1920, height: 1080, dpi: 440),
        ResolutionPreset(name: "1440p-land", width: 2560, height: 1440, dpi: 560),
        // 16:9 landscape with a lower density: larger UI, cheaper guest work.
        ResolutionPreset(name: "720p-land-ld", width: 1280, height: 720, dpi: 240),
        ResolutionPreset(name: "1080p-land-ld", width: 1920, height: 1080, dpi: 320),
        ResolutionPreset(name: "1440p-land-ld", width: 2560, height: 1440, dpi: 420),
    ]

    public static func named(_ value: String) -> ResolutionPreset? {
        let needle = value.lowercased()
        return all.first { preset in
            preset.name.lowercased() == needle ||
            preset.label.lowercased() == needle ||
            preset.label.lowercased().hasPrefix(needle)
        }
    }
}

public final class InstanceStore: @unchecked Sendable {
    public static let shared = InstanceStore()
    private let lock = NSLock()
    private var items: [Instance] = []
    private var diskStamp: (Date, Int)?
    private var holdsFileLock = false

    private init() { refreshLocked() }

    public var all: [Instance] {
        lock.lock(); defer { lock.unlock() }
        refreshLocked()
        return items.sorted { $0.createdAt < $1.createdAt }
    }

    public func get(_ id: String) -> Instance? {
        lock.lock(); defer { lock.unlock() }
        refreshLocked()
        return items.first { $0.id == id }
    }

    /// The one that somebody means by its number in the list, or by its name
    /// when no other has it too.
    public func find(_ text: String) throws -> Instance {
        let all = all, named = all.filter { $0.name == text }
        if let instance = all.first(where: { $0.id == text }) ?? (named.count == 1 ? named[0] : nil) { return instance }
        throw GawportError.failed(named.isEmpty ? "No device named \(text)" :
            "\(named.count) devices are named \(text). Say which by its number: \(named.map(\.id).joined(separator: ", "))")
    }

    /// Without a list yet, the one that is rebuilt from the disk already has
    /// the files of this instance, hence the replacing.
    public func add(_ instance: Instance) {
        write { items in
            items.removeAll { $0.id == instance.id }
            items.append(instance)
        }
    }

    /// Changes one instance in place. Works on the list as it is on disk now,
    /// so a caller holding an old copy cannot undo someone else's change.
    @discardableResult
    public func update(_ id: String, _ change: (inout Instance) -> Void) -> Instance? {
        var updated: Instance?
        write { items in
            guard let i = items.firstIndex(where: { $0.id == id }) else { return }
            change(&items[i])
            updated = items[i]
        }
        return updated
    }

    public func remove(_ id: String) {
        write { $0.removeAll { $0.id == id } }
    }

    private func write(_ change: (inout [Instance]) -> Void) {
        lock.lock(); defer { lock.unlock() }
        withFileLock {
            refreshLocked()
            change(&items)
            persistLocked()
        }
    }

    /// Keeps another process from writing between our read and our write.
    private func withFileLock(_ body: () -> Void) {
        try? GawportPaths.ensure()
        let fd = open(GawportPaths.support.appendingPathComponent("instances.lock").path,
                      O_RDWR | O_CREAT, 0o644)
        if fd >= 0 { flock(fd, LOCK_EX) }
        holdsFileLock = true
        body()
        holdsFileLock = false
        if fd >= 0 { close(fd) }
    }

    /// The GUI and the CLI are separate processes sharing one JSON file; re-read
    /// it when another process wrote it instead of serving a stale cache.
    private func refreshLocked() {
        let attrs = try? FileManager.default.attributesOfItem(atPath: GawportPaths.instances.path)
        let date = attrs?[.modificationDate] as? Date
        let size = (attrs?[.size] as? NSNumber)?.intValue
        if let stamp = diskStamp, let date, let size, stamp == (date, size) { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let date, let size {
            diskStamp = (date, size)
            if let data = try? Data(contentsOf: GawportPaths.instances),
               let decoded = try? decoder.decode([Instance].self, from: data) {
                var seen = Set<String>()
                items = decoded.filter { seen.insert($0.id).inserted }
                return
            }
        }
        diskStamp = nil
        let ids = Engine.avdIDsOnDisk()
        guard size != nil || !ids.isEmpty else {
            items = []
            return
        }
        guard holdsFileLock else {
            // Look again under the lock: another process may be repairing it.
            withFileLock { refreshLocked() }
            return
        }
        if size != nil {
            // Writing over a list that cannot be read would lose it for good.
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            try? FileManager.default.moveItem(
                at: GawportPaths.instances,
                to: GawportPaths.support.appendingPathComponent("instances.damaged-\(stamp).json"))
        }
        items = Self.recover(ids)
        persistLocked()
    }

    /// Rebuilds the list from the AVDs on disk, for when it is lost or damaged.
    static func recover(_ ids: Set<Int>) -> [Instance] {
        var found: [Instance] = []
        for id in ids.sorted() {
            let avd = "gawport_\(id)"
            let dir = GawportPaths.avdRoot.appendingPathComponent("\(avd).avd")
            guard let cfg = try? ConfigFile(url: dir.appendingPathComponent("config.ini")) else { continue }
            let created = (try? FileManager.default.attributesOfItem(atPath: dir.path))?[.creationDate] as? Date
            // A running engine keeps the port it was started with.
            let pid = EngineProcess.find(avd)
            let port = pid.flatMap(EngineProcess.engineArguments)
                .flatMap { EngineProcess.value(of: "-port", in: $0) }.flatMap(Int.init)
            let image = (cfg["image.sysdir.1"] ?? "").split(separator: "/").joined(separator: ";")
            func setting(_ key: String, _ fallback: Int) -> Int { cfg[key].flatMap(Int.init) ?? fallback }
            found.append(Instance(
                id: String(id), name: cfg["avd.ini.displayname"] ?? "Device \(id)", avdName: avd,
                port: port ?? Engine.allocatePort(excluding: Set(found.map(\.port))),
                cores: setting("hw.cpu.ncore", 4), memoryMB: setting("hw.ramSize", 3072),
                width: setting("hw.lcd.width", 720), height: setting("hw.lcd.height", 1600),
                dpi: setting("hw.lcd.density", 320), systemImage: image,
                device: cfg["hw.device.name"] ?? "medium_phone",
                createdAt: created ?? Date(), lastPid: pid ?? 0))
        }
        return found
    }

    private func persistLocked() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(items) {
            try? data.write(to: GawportPaths.instances, options: .atomic)
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: GawportPaths.instances.path)
        let date = attrs?[.modificationDate] as? Date
        let size = (attrs?[.size] as? NSNumber)?.intValue
        diskStamp = (date != nil && size != nil) ? (date!, size!) : nil
    }
}
