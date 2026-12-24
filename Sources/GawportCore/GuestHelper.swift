import Foundation

/// Runs `tools/guest-helper` in the guest as the user of `adb shell`, for what
/// no adb command can do. It relies on calls that Android hides and may take
/// away, so every use needs an answer to its failure.
enum GuestHelper {
    /// `GAWPORT_GUEST_HELPER` names the one to use without a bundle.
    static var program: URL? { bundled("guest-helper.dex", or: "GAWPORT_GUEST_HELPER") }

    /// Something of ours for the guest. In the app bundle it is next to the folder of the programs.
    static func bundled(_ name: String, or variable: String) -> URL? {
        let file = ProcessInfo.processInfo.environment[variable].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/\(name)")
        return file.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// Returns what the job prints, byte for byte.
    static func call(_ job: String, input: URL? = nil, on adb: Adb) throws -> Data {
        guard let program else { throw GawportError.failed("guest-helper.dex is missing") }
        // A name of its own: two jobs may run at once, and each cleans up.
        let copy = "/data/local/tmp/gawport-\(UUID().uuidString).dex"
        let pushed = try adb.run(["push", program.path, copy], timeout: Adb.probeTimeout)
        guard pushed.ok else { throw GawportError.failed(pushed.combined) }
        let result = try adb.raw(["shell", "-T", "CLASSPATH=\(copy) app_process / Helper \(job); s=$?; rm -f \(copy); exit $s"],
                                 input: input, timeout: 60)
        guard result.status == 0 else {
            let reason = String(decoding: result.err, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw GawportError.failed(reason.isEmpty ? "the guest helper ended with \(result.status)" : reason)
        }
        return result.out
    }

    /// How a line of ours begins in a log.
    static let mark = "Gawport      | "

    /// Adds a line to the instance's log, once per run. One line, whatever the guest puts into its words.
    /// `isFirst` also makes a log for an instance that never ran.
    static func note(_ text: String, in log: URL, isFirst: Bool = false) {
        let line = Data("\(mark)\(text.split(whereSeparator: \.isNewline).joined(separator: " "))\n".utf8)
        guard let logged = (try? Data(contentsOf: log)) ?? (isFirst ? Data() : nil), logged.range(of: line) == nil else { return }
        // The engine is writing to it too, so only ever append.
        let file = open(log.path, O_WRONLY | O_APPEND | (isFirst ? O_CREAT : 0), 0o644)
        guard file >= 0 else { return }
        try? FileHandle(fileDescriptor: file, closeOnDealloc: true).write(contentsOf: line)
    }
}
