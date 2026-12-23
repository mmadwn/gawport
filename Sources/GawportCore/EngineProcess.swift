import Darwin
import Foundation

/// Finds the engine process of an instance. A PID alone proves nothing: after
/// a restart of the Mac a stored one may belong to any program. The executable,
/// `-avd <name>` and the folder that AVD is in have to match before it is
/// trusted or killed; two homes can both have a `gawport_1`.
public enum EngineProcess {
    /// The live engine of `instance`, preferring the PID Gawport started.
    public static func pid(of instance: Instance) -> Int32? {
        if isEngine(instance.lastPid, avd: instance.avdName) { return instance.lastPid }
        return find(instance.avdName)
    }

    public static func find(_ avd: String) -> Int32? { mine().first { isEngine($0, avd: avd) } }

    /// Every engine of this user, Gawport's or not.
    static func running() -> [Int32] { mine().filter { engineArguments($0) != nil } }

    private static func mine() -> some Sequence<Int32> {
        var pids = [Int32](repeating: 0, count: 8192)
        let bytes = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids,
                                  Int32(pids.count * MemoryLayout<Int32>.size))
        return pids.prefix(max(0, Int(bytes)) / MemoryLayout<Int32>.size)
    }

    static func isEngine(_ pid: Int32, avd: String) -> Bool {
        guard pid > 0, let engine = engine(pid), value(of: "-avd", in: engine.arguments) == avd,
              let folder = engine.environment["ANDROID_AVD_HOME"]
                ?? engine.environment["HOME"].map({ $0 + "/.android/avd" }) else { return false }
        func real(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
        return real(folder) == real(GawportPaths.avdRoot.path)
    }

    static func engineArguments(_ pid: Int32) -> [String]? { engine(pid)?.arguments }

    /// The command line and environment of `pid`, or nil when it is not an emulator. The SDK's
    /// `emulator` launcher becomes `qemu-system-*` by exec, so both count.
    private static func engine(_ pid: Int32) -> (arguments: [String], environment: [String: String])? {
        // A child that exited but was not reaped would still answer.
        guard pidAlive(pid) else { return nil }
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &path, UInt32(path.count)))
        guard length > 0 else { return nil }
        let name = (String(decoding: path[..<length], as: UTF8.self) as NSString).lastPathComponent
        guard name == "emulator" || name.hasPrefix("qemu-system-") else { return nil }
        return commandLine(pid)
    }

    static func value(of flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// KERN_PROCARGS2: argc, the exec path, NUL padding, argc arguments, then
    /// the environment up to an empty string.
    private static func commandLine(_ pid: Int32) -> (arguments: [String], environment: [String: String])? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        let argc = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var rest = buffer[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        var strings: [String] = []
        while let end = rest.firstIndex(of: 0), end > rest.startIndex || strings.count < argc {
            strings.append(String(decoding: rest[..<end], as: UTF8.self))
            rest = rest[(end + 1)...]
        }
        let environment = strings.dropFirst(argc).compactMap { entry -> (String, String)? in
            guard let equals = entry.firstIndex(of: "=") else { return nil }
            return (String(entry[..<equals]), String(entry[entry.index(after: equals)...]))
        }
        return (Array(strings.prefix(argc)), Dictionary(environment) { first, _ in first })
    }
}
