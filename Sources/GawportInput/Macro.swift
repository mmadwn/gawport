import Foundation
import GawportCore

/// A recorded series of touches and keys that can be played back on any
/// instance: positions are fractions of the picture, not pixels.
public struct Macro: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        /// Seconds since the recording started.
        public var at: Double
        public var action: PlayerInput.Action

        public init(at: Double, action: PlayerInput.Action) {
            self.at = at
            self.action = action
        }
    }

    public var steps: [Step]
    /// Recording time, so a loop keeps the pause after the last step.
    public var duration: Double

    public init(steps: [Step] = [], duration: Double = 0) {
        self.steps = steps
        self.duration = duration
    }

    /// Releases for whatever is still down, so stopping halfway is safe.
    public static func releases(after steps: some Sequence<Step>) -> [PlayerInput.Action] {
        var fingers: [Int32: PlayerInput.Action] = [:], keys = Set<Int32>()
        for step in steps {
            switch step.action {
            case .touch(let x, let y, let down, let finger):
                fingers[finger] = down ? .touch(x: x, y: y, down: false, finger: finger) : nil
            case .key(let code, let down):
                if down { keys.insert(code) } else { keys.remove(code) }
            }
        }
        return fingers.values + keys.map { .key($0, down: false) }
    }

    /// Plays it `times` times, or until the task is cancelled when nil.
    @MainActor
    public func play(times: Int? = 1, speed: Double = 1, perform: (PlayerInput.Action) -> Void) async {
        var round = 0
        while !Task.isCancelled, times.map({ round < $0 }) ?? true {
            let start = ContinuousClock.now
            var done = 0
            defer { Self.releases(after: steps.prefix(done)).forEach(perform) }
            for step in steps {
                try? await Task.sleep(until: start + .seconds(step.at / speed), clock: .continuous)
                if Task.isCancelled { return }
                perform(step.action)
                done += 1
            }
            try? await Task.sleep(until: start + .seconds(max(duration / speed, 0.01)), clock: .continuous)
            round += 1
        }
    }

    // MARK: Files

    private static var folder: URL { GawportPaths.support.appendingPathComponent("macros") }

    private static func file(_ name: String) throws -> URL {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else {
            throw GawportError.failed(tr("“\(name)” cannot be a macro's name."))
        }
        return folder.appendingPathComponent(name + ".json")
    }

    public static var names: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    public static func load(_ name: String) throws -> Macro {
        guard let data = try? Data(contentsOf: file(name)) else { throw GawportError.failed(tr("No macro named \(name)")) }
        return try JSONDecoder().decode(Macro.self, from: data)
    }

    public func save(as name: String) throws {
        let file = try Self.file(name)
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    public static func delete(_ name: String) throws { try FileManager.default.removeItem(at: file(name)) }
}

/// Collects what is played while it runs.
@MainActor
public final class MacroRecorder {
    private let started = ContinuousClock.now
    private var steps: [Macro.Step] = []

    public init() {}

    private var elapsed: Double {
        let d = (ContinuousClock.now - started).components
        return Double(d.seconds) + Double(d.attoseconds) / 1e18
    }

    public func add(_ action: PlayerInput.Action) { steps.append(.init(at: elapsed, action: action)) }

    public func finish() -> Macro { Macro(steps: steps, duration: elapsed) }
}
