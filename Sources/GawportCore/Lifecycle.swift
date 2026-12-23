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
        case engineExited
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

    public init(kind: Kind, message: String, occurredAt: Date = Date()) {
        self.kind = kind
        self.message = message
        self.occurredAt = occurredAt
        switch kind {
        case .spawn, .portInUse:
            recovery = [.retry, .openLog]
        case .engineExited, .bootTimeout:
            recovery = [.retry, .coldBoot, .openLog]
        case .adbUnavailable:
            recovery = [.openLog]
        case .unknown:
            recovery = [.retry, .openLog]
        }
    }

    public var title: String {
        switch kind {
        case .spawn: return tr("Engine failed to start")
        case .portInUse: return tr("gRPC port is busy")
        case .engineExited: return tr("Engine exited during boot")
        case .bootTimeout: return tr("Boot timed out")
        case .adbUnavailable: return tr("Gawport cannot talk to Android")
        case .unknown: return tr("Launch failed")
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
            let reason = tr("cold boot: last state not saved")
            return phase == .ready ? tr("ready") + " · " + reason : reason
        }
        switch phase {
        case .spawning:
            return tr("starting… \(seconds(elapsed))")
        case .booting:
            if let g = milestones.seconds(from: milestones.spawnedAt, to: milestones.grpcReadyAt) {
                return tr("booting · engine ready after \(seconds(g))")
            }
            return tr("booting… \(seconds(elapsed))")
        case .ready:
            if let b = milestones.seconds(from: milestones.spawnedAt, to: milestones.bootCompletedAt) {
                return tr("ready · booted in \(seconds(b))")
            }
            return tr("ready")
        case .stopping:
            return tr("stopping…")
        case .failed:
            return failure.map { tr("failed") + " · \($0.title) · \($0.message)" } ?? tr("failed")
        case .stopped:
            return tr("stopped")
        }
    }
}

/// File-backed so the CLI and the GUI observe the same state.
public final class LifecycleStore: @unchecked Sendable {
    public static let shared = LifecycleStore()
    public static let changed = Notification.Name("GawportLifecycleChanged")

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
            snap.failure = nil
            snap.milestones = BootMilestones(spawnedAt: Date())
        }
    }

    /// Two watch each boot, and the slower one must not take back "ready".
    public func grpcReady(_ avd: String) {
        mutate(avd) { snap in
            if ![.ready, .stopping, .stopped].contains(snap.phase) { snap.phase = .booting }
            if snap.milestones.grpcReadyAt == nil { snap.milestones.grpcReadyAt = Date() }
        }
    }

    public func adbReady(_ avd: String) {
        mutate(avd) { snap in
            if snap.milestones.adbReadyAt == nil { snap.milestones.adbReadyAt = Date() }
        }
    }

    public func bootCompleted(_ avd: String) {
        mutate(avd) { snap in
            snap.phase = .ready
            snap.failure = nil
            if snap.milestones.bootCompletedAt == nil { snap.milestones.bootCompletedAt = Date() }
        }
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
    public func observe(_ avd: String, running: Bool, grpcOpen: Bool, booted: Bool) {
        mutate(avd) { snap in
            if !running {
                if snap.phase != .stopped && snap.phase != .failed && snap.phase != .stopping {
                    snap.phase = .stopped
                }
                return
            }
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

    public func fail(_ avd: String, _ kind: LaunchFailure.Kind = .unknown, _ message: String) {
        mutate(avd) { snap in
            snap.phase = .failed
            snap.failure = LaunchFailure(kind: kind, message: message)
        }
    }

    private func mutate(_ avd: String, _ body: (inout LifecycleSnapshot) -> Void) {
        lock.lock()
        var snap = loadLocked(avd)
        body(&snap)
        snap.avd = avd
        snap.updatedAt = Date()
        saveLocked(snap)
        lock.unlock()
        NotificationCenter.default.post(name: Self.changed, object: nil, userInfo: ["avd": avd])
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
