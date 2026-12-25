import Foundation

/// Lifecycle of one instance as observed by whichever process launched it.
public enum InstancePhase: String, Codable, Sendable {
    case stopped
    case spawning
    case booting
    case ready
    case stopping
    case failed
}

public struct BootMilestones: Codable, Equatable, Sendable {
    public var spawnedAt: Date?
    public var grpcReadyAt: Date?
    /// Android answers for the first time, long before it is up.
    public var adbReadyAt: Date?
    public var bootCompletedAt: Date?
    public var firstFrameAt: Date?
    /// A new device has its wallpaper and its home screen, or will not get them.
    public var settledAt: Date?

    public init(spawnedAt: Date? = nil, grpcReadyAt: Date? = nil, adbReadyAt: Date? = nil,
                bootCompletedAt: Date? = nil, firstFrameAt: Date? = nil) {
        self.spawnedAt = spawnedAt
        self.grpcReadyAt = grpcReadyAt
        self.adbReadyAt = adbReadyAt
        self.bootCompletedAt = bootCompletedAt
        self.firstFrameAt = firstFrameAt
    }

    public func seconds(from start: Date?, to end: Date?) -> Double? {
        guard let start, let end else { return nil }
        return end.timeIntervalSince(start)
    }
}

public struct LaunchFailure: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case spawn
        case portInUse
        case noRoom
        case engineExited
        /// It was up, and nobody stopped it.
        case died
        case bootTimeout
        case adbUnavailable
        case unknown
    }

    public enum Recovery: String, Codable, Sendable {
        case retry
        case coldBoot
        case openLog
    }

    public var kind: Kind
    public var message: String
    public var occurredAt: Date
    public var recovery: [Recovery]
    /// With `noRoom`: its words are for the language of whoever reads them.
    public private(set) var room: Room?

    public init(kind: Kind, message: String, occurredAt: Date = Date()) {
        self.kind = kind
        self.message = message
        self.occurredAt = occurredAt
        switch kind {
        case .spawn, .portInUse:
            recovery = [.retry, .openLog]
        case .engineExited, .bootTimeout:
            recovery = [.retry, .coldBoot, .openLog]
        case .noRoom:
            recovery = [.retry]
        case .adbUnavailable:
            recovery = [.openLog]
        case .died, .unknown:
            recovery = [.retry, .openLog]
        }
    }

    init(_ room: Room) {
        self.init(kind: .noRoom, message: room.words)
        self.room = room
    }

    public static var portInUse: String {
        tr("Another program on this Mac uses the connection that this device needs. Quit other Android emulators, then try again.")
    }

    public var title: String {
        switch kind {
        case .spawn: return tr("Android Emulator did not start")
        case .portInUse: return tr("The connection is in use")
        case .noRoom: return tr("Not enough free space")
        case .engineExited: return tr("Android quit while it was starting")
        case .died: return tr("Ended unexpectedly")
        case .bootTimeout: return tr("The start took too long")
        case .adbUnavailable: return tr("Gawport cannot talk to Android")
        case .unknown: return tr("Could not start")
        }
    }
}

public struct LifecycleSnapshot: Codable, Equatable, Sendable {
    public var avd: String
    public var phase: InstancePhase
    public var milestones: BootMilestones
    public var failure: LaunchFailure?
    /// Seconds that the latest starts took, the last one at the end.
    public var starts: [Double]?
    public var updatedAt: Date
    /// This boot is a cold one, because the run before it saved no state.
    public var lostState: Bool?
    /// PID of the engine that this is about. Nil until it is launched.
    var engine: Int32?
    /// The Mac's `systemUptime` when it was launched: seconds that no clock change and no sleep adds to.
    var launchedAt: Double?

    public init(avd: String, phase: InstancePhase, milestones: BootMilestones,
                failure: LaunchFailure? = nil, starts: [Double]? = nil, updatedAt: Date = Date()) {
        self.avd = avd
        self.phase = phase
        self.milestones = milestones
        self.failure = failure
        self.starts = starts
        self.updatedAt = updatedAt
    }

    /// What a start usually takes: the middle one of the latest, so that a first start or a cold
    /// one between quick ones does not count for all of them.
    public var usualStart: Double? {
        starts.flatMap { $0.isEmpty ? nil : $0.sorted()[($0.count - 1) / 2] }
    }

    /// Short progress line for the UI: "spawning… 0.4s", "booting · grpc 1.2s".
    public func statusLine(now: Date = Date()) -> String {
        let base = milestones.spawnedAt ?? updatedAt
        let elapsed = now.timeIntervalSince(base)
        func seconds(_ s: Double) -> String { String(format: "%.1f s", s) }
        // In place of the times: the line has little room.
        if lostState == true, [.spawning, .booting, .ready].contains(phase) {
            let reason = tr("started fresh: the last state was not saved")
            return phase == .ready ? tr("ready") + " · " + reason : reason
        }
        switch phase {
        case .spawning:
            return tr("starting… \(seconds(elapsed))")
        case .booting:
            if let g = milestones.seconds(from: milestones.spawnedAt, to: milestones.grpcReadyAt) {
                return tr("starting · Android Emulator ready after \(seconds(g))")
            }
            return tr("starting… \(seconds(elapsed))")
        case .ready:
            if let b = milestones.seconds(from: milestones.spawnedAt, to: milestones.bootCompletedAt) {
                return tr("ready · started in \(seconds(b))")
            }
            return tr("ready")
        case .stopping:
            return tr("stopping…")
        case .failed:
            return [tr("failed"), failure?.title ?? "", failure?.message ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        case .stopped:
            return tr("stopped")
        }
    }
}

/// File-backed so the CLI and the GUI observe the same state.
public final class LifecycleStore: @unchecked Sendable {
    public static let shared = LifecycleStore()

    private let root: URL
    private let lock = NSLock()

    public init(root: URL? = nil) {
        self.root = root ?? GawportPaths.support.appendingPathComponent("lifecycle")
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    private func url(_ avd: String) -> URL {
        let safe = avd.replacingOccurrences(of: "/", with: "-")
        return root.appendingPathComponent("\(safe).json")
    }

    public func snapshot(_ avd: String) -> LifecycleSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked(avd)
    }

    public func begin(_ avd: String, lostState: Bool = false) {
        mutate(avd) { snap in
            // A start is given up after four minutes. Whatever seems longer was seen late.
            if let last = snap.milestones.seconds(from: snap.milestones.spawnedAt, to: snap.milestones.bootCompletedAt), last < 240 {
                snap.starts = ((snap.starts ?? []) + [last]).suffix(5)
            }
            snap.phase = .spawning
            snap.lostState = lostState
            snap.engine = nil
            snap.failure = nil
            snap.milestones = BootMilestones(spawnedAt: Date())
        }
    }

    func launched(_ avd: String, _ engine: Int32) { mutate(avd) { ($0.engine, $0.launchedAt) = (engine, ProcessInfo.processInfo.systemUptime) } }

    /// Two watch each boot, and the slower one must not take back "ready".
    /// Whoever watches one engine names it in `by`. Once that one was stopped and
    /// another start began, it has nothing more to say.
    public func grpcReady(_ avd: String, by engine: Int32? = nil) {
        mutate(avd, by: engine) { snap in
            if ![.ready, .stopping, .stopped].contains(snap.phase) { snap.phase = .booting }
            if snap.milestones.grpcReadyAt == nil { snap.milestones.grpcReadyAt = Date() }
        }
    }

    public func adbReady(_ avd: String, by engine: Int32? = nil) {
        mutate(avd, by: engine) { snap in
            if snap.milestones.adbReadyAt == nil { snap.milestones.adbReadyAt = Date() }
        }
    }

    public func bootCompleted(_ avd: String, by engine: Int32? = nil) {
        mutate(avd, by: engine) { snap in
            // Android may be up in the moment that somebody stops it.
            if engine != nil, [.stopping, .stopped].contains(snap.phase) { return }
            snap.phase = .ready
            snap.failure = nil
            if snap.milestones.bootCompletedAt == nil { snap.milestones.bootCompletedAt = Date() }
        }
    }

    /// Nothing more is done to a new device.
    func settled(_ avd: String, by engine: Int32) {
        mutate(avd, by: engine) { $0.milestones.settledAt = Date() }
    }

    public func firstFrame(_ avd: String) {
        mutate(avd) { snap in
            if snap.milestones.firstFrameAt == nil { snap.milestones.firstFrameAt = Date() }
        }
    }

    public func stopping(_ avd: String) {
        mutate(avd) { snap in
            snap.phase = .stopping
            snap.failure = nil
        }
    }

    public func stopped(_ avd: String) {
        mutate(avd) { snap in
            snap.phase = .stopped
            snap.failure = nil
        }
    }

    /// Drops the record of a deleted instance.
    public func forget(_ avd: String) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url(avd))
    }

    /// Reconciles the stored phase with a live probe. Safe to call from any
    /// process; fills milestones the first time each step is observed.
    /// `endedInOrder` is asked about an engine that is gone.
    public func observe(_ avd: String, running: Bool, grpcOpen: Bool, booted: Bool, endedInOrder: () -> Bool = { true }) {
        mutate(avd) { snap in
            if !running {
                // Between the click and the engine there is a moment, and more than one on a busy Mac.
                if snap.phase == .spawning, snap.engine == nil, let start = snap.milestones.spawnedAt, -start.timeIntervalSinceNow < 60 { return }
                if [.spawning, .booting].contains(snap.phase), let start = snap.milestones.spawnedAt, -start.timeIntervalSinceNow < 300 {
                    // Launched a moment ago, and not in the list of instances yet.
                    if let engine = snap.engine, pidAlive(engine) { return }
                    // Nobody stopped it, so it quit on its way up. Whoever watches that start adds the engine's last
                    // words. This look only came first, and "stopped" would have silenced the watcher.
                    snap.phase = .failed
                    snap.failure = LaunchFailure(kind: .engineExited, message: "")
                } else if snap.phase == .ready, !endedInOrder() {
                    snap.phase = .failed
                    snap.failure = LaunchFailure(kind: .died, message: "")
                } else if ![.stopped, .failed].contains(snap.phase) {
                    snap.phase = .stopped
                }
                return
            }
            // Android answers until its engine is gone, also while somebody stops it. No stop takes longer than
            // this: one that was cut off, as by ⌃C, leaves a device that goes on.
            if snap.phase == .stopping, -snap.updatedAt.timeIntervalSinceNow < Double(2 * Engine.stopTimeout) { return }
            if booted {
                snap.phase = .ready
                snap.failure = nil
                if snap.milestones.bootCompletedAt == nil { snap.milestones.bootCompletedAt = Date() }
                if grpcOpen && snap.milestones.grpcReadyAt == nil {
                    snap.milestones.grpcReadyAt = Date()
                }
            } else if grpcOpen && snap.phase == .spawning {
                snap.phase = .booting
                if snap.milestones.grpcReadyAt == nil { snap.milestones.grpcReadyAt = Date() }
            }
        }
    }

    public func fail(_ avd: String, _ kind: LaunchFailure.Kind = .unknown, _ message: String, by engine: Int32? = nil) {
        fail(avd, LaunchFailure(kind: kind, message: message), by: engine)
    }

    func fail(_ avd: String, _ failure: LaunchFailure, by engine: Int32? = nil) {
        mutate(avd, by: engine) { snap in
            // An engine that ends because somebody stops it has not failed.
            if engine != nil, [.stopping, .stopped].contains(snap.phase) { return }
            snap.phase = .failed
            snap.failure = failure
        }
    }

    private func mutate(_ avd: String, by engine: Int32? = nil, _ body: (inout LifecycleSnapshot) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        // The app, `gawport` and its watchers all write here. Without a turn for each, one that had just
        // looked wrote back what it had read, and a failure that another had noted meanwhile was gone.
        let turn = open(root.appendingPathComponent("lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        if turn >= 0 { flock(turn, LOCK_EX) }
        defer { if turn >= 0 { close(turn) } }
        let before = loadLocked(avd)
        var snap = before
        if let engine, engine != snap.engine { return }
        body(&snap)
        snap.avd = avd
        guard snap != before else { return }
        snap.updatedAt = Date()
        saveLocked(snap)
    }

    private func loadLocked(_ avd: String) -> LifecycleSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url(avd)),
           let snap = try? decoder.decode(LifecycleSnapshot.self, from: data) {
            return snap
        }
        return LifecycleSnapshot(avd: avd, phase: .stopped, milestones: BootMilestones())
    }

    private func saveLocked(_ snap: LifecycleSnapshot) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snap) {
            try? data.write(to: url(snap.avd), options: .atomic)
        }
    }
}
