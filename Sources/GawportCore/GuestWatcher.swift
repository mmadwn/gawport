import Foundation

/// What the player needs to know about the guest as it happens.
public enum GuestEvent: Equatable, Sendable {
    /// Display rotation in quarter turns.
    case rotation(Int)
    /// The on-screen keyboard opened or closed, so a text field has focus.
    case typing(Bool)
    /// This package came to the front.
    case app(String)
    /// Android was switched off, and not to start again.
    case off

    static let logTags = ["WindowManager:I", "ImeTracker:I", "wm_set_resumed_activity:I", "ShutdownThread:I"]

    /// Android announces all of them in its own log.
    public init?(logLine line: String) {
        if let r = line.range(of: "Display id=0 rotation changed to ") {
            guard let turns = line[r.upperBound...].first?.wholeNumberValue else { return nil }
            self = .rotation(turns)
        } else if line.range(of: #"^\S+ \S+ +(1000|system) +\d+ +\d+ I ShutdownThread: Performing low-level shutdown\.\.\.$"#, options: .regularExpression) != nil {
            // Any app can write the same words. Only Android itself is the user 1000.
            self = .off
        } else if line.contains("ImeTracker") {
            if line.hasSuffix(": onShown") { self = .typing(true) }
            else if line.hasSuffix(": onHidden") { self = .typing(false) }
            else { return nil }
        } else if let r = line.range(of: "wm_set_resumed_activity: [") {
            // [0,com.example/.MainActivity,reason]; the buffer may cut the end.
            let fields = line[r.upperBound...].split(separator: ",")
            // Apps can write to this log too, and the name becomes a file's.
            guard fields.count > 1, let package = fields[1].split(separator: "/").first,
                  package.range(of: "^[A-Za-z0-9_]+(\\.[A-Za-z0-9_]+)+$", options: .regularExpression) != nil else { return nil }
            self = .app(String(package))
        } else {
            return nil
        }
    }
}

/// Cuts a stream of data into lines. Used from one pipe's callbacks only.
final class LineReader: @unchecked Sendable {
    private var pending = Data()

    func lines(adding data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let end = pending.firstIndex(of: 0x0A) {
            lines.append(String(decoding: pending[pending.startIndex..<end], as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines))
            pending.removeSubrange(pending.startIndex...end)
        }
        return lines
    }
}

/// Follows the guest's log and reports events on the main queue until stopped.
public final class GuestWatcher: @unchecked Sendable {
    private let adb: Adb
    private let onEvent: @MainActor @Sendable (GuestEvent) -> Void
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false

    public init(adb: Adb, onEvent: @escaping @MainActor @Sendable (GuestEvent) -> Void) {
        self.adb = adb
        self.onEvent = onEvent
        start()
    }

    deinit { process?.terminate() }

    public func stop() {
        lock.lock()
        stopped = true
        process?.terminate()
        lock.unlock()
    }

    private func start() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        let p = Process()
        p.executableURL = adb.exe
        p.arguments = ["-s", adb.serial, "logcat", "-b", "events,main,system", "-T", "1", "-v", "threadtime", "-v", "uid", "-s"] + GuestEvent.logTags
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        let reader = LineReader()
        out.fileHandleForReading.readabilityHandler = { [onEvent] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            for event in reader.lines(adding: data).compactMap(GuestEvent.init(logLine:)) {
                DispatchQueue.main.async { onEvent(event) }
            }
        }
        // logcat ends when adb restarts or the guest is still coming up.
        p.terminationHandler = { [weak self] _ in self?.restartSoon() }
        if (try? p.run()) != nil { process = p } else { restartSoon() }
    }

    private func restartSoon() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
    }
}
