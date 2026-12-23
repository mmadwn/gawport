import Foundation
import Darwin

public struct CommandResult: Sendable {
    public let status: Int32
    public let out: String
    public let err: String
    public var ok: Bool { status == 0 }

    public var combined: String {
        [out, err].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

public enum GawportError: LocalizedError {
    case missingTool(String)
    case failed(String)
    case alreadyRunning
    case timedOut(String, TimeInterval)

    public var errorDescription: String? {
        switch self {
        case .missingTool(let tool): return tr("\(tool) is not installed.")
        case .failed(let msg): return msg
        case .alreadyRunning: return tr("This device is already running.")
        case .timedOut(let tool, let limit): return tr("\(tool) did not finish within \(Int(limit)) s.")
        }
    }
}

public enum Shell {
    /// `timeout` is opt-in: an install has no useful upper bound.
    /// A command that exceeds it is killed and `GawportError.timedOut` is thrown.
    @discardableResult
    public static func run(
        _ exe: URL,
        _ args: [String],
        env: [String: String] = [:],
        input: String? = nil,
        timeout: TimeInterval? = nil
    ) throws -> CommandResult {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        if !env.isEmpty {
            p.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        }
        if let input {
            let inp = Pipe()
            p.standardInput = inp
            inp.fileHandleForWriting.write(Data(input.utf8))
            try? inp.fileHandleForWriting.close()
        }
        let (out, err) = try capture(p, timeout: timeout)
        return CommandResult(
            status: p.terminationStatus,
            out: String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
            err: String(decoding: err, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    public static func data(_ exe: URL, _ args: [String], timeout: TimeInterval? = nil) throws -> Data {
        try raw(exe, args, timeout: timeout).out
    }

    /// Like `run`, but byte for byte, and with a file as the input: a pipe
    /// takes only so much before someone reads it.
    static func raw(_ exe: URL, _ args: [String], input: URL? = nil,
                    timeout: TimeInterval? = nil) throws -> (status: Int32, out: Data, err: Data) {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        p.standardInput = try input.map(FileHandle.init(forReadingFrom:)) ?? FileHandle.nullDevice
        let (out, err) = try capture(p, timeout: timeout)
        return (p.terminationStatus, out, err)
    }

    /// Runs `p` to its end and returns both streams. They are read while it
    /// runs: a process blocks once a pipe buffer is full and then never exits.
    private static func capture(_ p: Process, timeout: TimeInterval?) throws -> (out: Data, err: Data) {
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        // Boot polling runs hundreds of commands inside one autorelease pool.
        defer {
            try? out.fileHandleForReading.close()
            try? err.fileHandleForReading.close()
        }
        try p.run()
        let deadline = timeout.map { DispatchTime.now() + $0 } ?? .distantFuture
        guard let streams = drain([out.fileHandleForReading, err.fileHandleForReading], until: deadline),
              exited.wait(timeout: deadline) == .success else {
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            throw GawportError.timedOut(p.executableURL?.lastPathComponent ?? "command", timeout ?? 0)
        }
        return (streams[0], streams[1])
    }

    /// Reads every handle to its end, or returns nil once the deadline passes.
    private static func drain(_ handles: [FileHandle], until deadline: DispatchTime) -> [Data]? {
        var streams = handles.map { _ in Data() }
        var fds = handles.map { pollfd(fd: $0.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while fds.contains(where: { $0.fd >= 0 }) {
            let now = DispatchTime.now()
            guard now < deadline else { return nil }
            let left = (deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000 + 1
            guard poll(&fds, nfds_t(fds.count), Int32(clamping: left)) > 0 else { continue }
            for i in fds.indices where fds[i].fd >= 0 && fds[i].revents != 0 {
                let count = read(fds[i].fd, &buffer, buffer.count)
                if count > 0 {
                    streams[i].append(contentsOf: buffer[..<count])
                } else if count == 0 || errno != EINTR {
                    fds[i].fd = -1  // poll skips negative descriptors
                }
            }
        }
        return streams
    }
}

public func pidAlive(_ pid: Int32) -> Bool {
    guard pid > 0 else { return false }
    // A child that exited but was not reaped stays a zombie and still answers
    // kill(pid, 0); reap it here so stop/boot waits see it as dead at once.
    var status: Int32 = 0
    let reaped = waitpid(pid, &status, WNOHANG)
    if reaped == pid { return false }
    if reaped == 0 { return true }
    return kill(pid, 0) == 0
}
