import Darwin
import Foundation

/// Finds the engine process of an instance. A PID alone proves nothing: after
/// a restart of the Mac a stored one may belong to any program, so the
/// executable and `-avd <name>` have to match before it is trusted or killed.
public enum EngineProcess {
    /// The live engine of `instance`, preferring the PID Nemu started.
    public static func pid(of instance: Instance) -> Int32? {
        if isEngine(instance.lastPid, avd: instance.avdName) { return instance.lastPid }
        return find(instance.avdName)
    }

    public static func find(_ avd: String) -> Int32? { mine().first { isEngine($0, avd: avd) } }

    /// Every engine of this user, Nemu's or not.
    static func running() -> [Int32] { mine().filter { engineArguments($0) != nil } }

    private static func mine() -> some Sequence<Int32> {
        var pids = [Int32](repeating: 0, count: 8192)
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids,
                                  Int32(pids.count * MemoryLayout<Int32>.size))
        return pids.prefix(max(0, Int(bytes)) / MemoryLayout<Int32>.size)
    }

    static func isEngine(_ pid: Int32, avd: String) -> Bool {
        guard pid > 0, let args = engineArguments(pid) else { return false }
        return value(of: "-avd", in: args) == avd
    }

    /// The command line of `pid`, or nil when it is not an emulator. The SDK's
    /// `emulator` launcher becomes `qemu-system-*` by exec, so both count.
    static func engineArguments(_ pid: Int32) -> [String]? {
        // A child that exited but was not reaped would still answer.
        guard pidAlive(pid) else { return nil }
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &path, UInt32(path.count)))
        guard length > 0 else { return nil }
        let name = (String(decoding: path[..<length], as: UTF8.self) as NSString).lastPathComponent
        guard name == "emulator" || name.hasPrefix("qemu-system-") else { return nil }
        return arguments(pid)
    }

    static func value(of flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// KERN_PROCARGS2: argc, the exec path, NUL padding, then argc arguments.
    private static func arguments(_ pid: Int32) -> [String]? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        let argc = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var rest = buffer[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        var args: [String] = []
        while args.count < argc, let end = rest.firstIndex(of: 0) {
            args.append(String(decoding: rest[..<end], as: UTF8.self))
            rest = rest[(end + 1)...]
        }
        return args
    }
}
