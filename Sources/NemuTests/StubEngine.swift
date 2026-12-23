import Darwin
import Foundation
import NemuCore

/// The test binary doubles as the engine: a copy named like the real one
/// records how it was launched, opens the gRPC port and then waits.
func runAsStubEngineIfAsked() {
    let name = (CommandLine.arguments[0] as NSString).lastPathComponent
    guard name == "emulator" || name.hasPrefix("qemu-system-") else { return }
    let env = ProcessInfo.processInfo.environment
    let args = CommandLine.arguments
    func value(_ flag: String) -> String? {
        args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    }
    if env["NEMU_STUB_CRASH"] != nil {
        FileHandle.standardError.write(Data("INFO | starting\ndyld: Library not loaded: @rpath/libfoo.dylib\n".utf8))
        exit(134)
    }
    if let home = env["HOME"] {
        try? (env["ANDROID_EMU_VK_SELECT_ICD"] ?? "").write(toFile: home + "/engine-icd", atomically: true, encoding: .utf8)
        try? (env["DYLD_LIBRARY_PATH"] ?? "").write(toFile: home + "/engine-dyld", atomically: true, encoding: .utf8)
        try? args.joined(separator: "\n").write(toFile: home + "/engine-args", atomically: true, encoding: .utf8)
        try? String(getpid()).write(toFile: home + "/engine-pid", atomically: true, encoding: .utf8)
    }
    if let port = value("-grpc").flatMap(UInt16.init) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        listen(fd, 8)
    }
    // Never outlive a crashed test run.
    sleep(120)
    exit(0)
}

/// A throwaway home and SDK for `nemuctl`, so a test exercises the same path a
/// user does without an emulator or the real instance list. Commands may run
/// on another thread; nothing else changes after set-up.
final class Sandbox: @unchecked Sendable {
    let home: URL
    let sdk: URL
    private let fm = FileManager.default

    init() {
        home = fm.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("nemu-sandbox-\(UUID().uuidString)")
        sdk = home.appendingPathComponent("sdk")
        for dir in ["emulator", "platform-tools", "cmdline-tools/latest/bin",
                    "system-images/android-36.1/google_apis_playstore/arm64-v8a", "java/bin"] {
            try? fm.createDirectory(at: sdk.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try? fm.createDirectory(at: avdRoot, withIntermediateDirectories: true)
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        if let me = Bundle.main.executableURL {
            try? fm.copyItem(at: me, to: sdk.appendingPathComponent("emulator/emulator"))
        }
        setEngineVersion("37.3.10")
        script("java/bin/java", "exit 0")
        // `avdmanager create avd -n NAME ...` as Nemu depends on it.
        script("cmdline-tools/latest/bin/avdmanager", """
        [ "$1" = create ] || exit 0
        root="$CFFIXED_USER_HOME/.android/avd"
        case "$*" in *--force*) ;; *) [ -e "$root/$4.avd" ] && exit 1 ;; esac
        mkdir -p "$root/$4.avd"
        printf 'hw.lcd.vsync=60\\nimage.sysdir.1=system-images/android-36.1/google_apis_playstore/arm64-v8a/\\n' > "$root/$4.avd/config.ini"
        printf 'path=%s\\ntarget=android-0\\n' "$root/$4.avd" > "$root/$4.ini"
        """)
        // A booted guest; `emu kill` ends the engine the way the console does.
        script("platform-tools/adb", """
        echo "$*" >> "$HOME/adb-log"
        case "$*" in
          *sys.boot_completed*) echo 1 ;;
          *monkey*missing*) echo "No activities found to run, monkey aborted."; exit 252 ;;
          *install*bad.apk*) echo "Failure [INSTALL_PARSE_FAILED_NOT_APK]"; exit 1 ;;
          *"emu kill"*) kill "$(cat "$HOME/engine-pid")" ;;
        esac
        """)
    }

    deinit { try? fm.removeItem(at: home) }

    var support: URL { home.appendingPathComponent("Library/Application Support/Nemu") }
    var instances: URL { support.appendingPathComponent("instances.json") }
    var avdRoot: URL { home.appendingPathComponent(".android/avd") }
    /// How the engine was launched; waits for it to come up.
    var engineArguments: [String] {
        for _ in 0..<100 {
            if let text = try? String(contentsOf: home.appendingPathComponent("engine-args"), encoding: .utf8) {
                return text.components(separatedBy: "\n")
            }
            usleep(100_000)
        }
        return []
    }

    func setEngineVersion(_ version: String) {
        try? "Pkg.Revision=\(version)\n".write(
            to: sdk.appendingPathComponent("emulator/source.properties"), atomically: true, encoding: .utf8)
    }

    /// Extra environment for the next commands.
    var env: [String: String] = [:]

    private func script(_ path: String, _ body: String) {
        let url = sdk.appendingPathComponent(path)
        try? "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        chmod(url.path, 0o755)
    }

    struct Output {
        var status: Int32 = -1
        var out = ""
        var combined = "nemuctl did not finish"
        var ok: Bool { status == 0 }
    }

    @discardableResult
    func ctl(_ args: String..., timeout: TimeInterval = 120) -> Output {
        let nemuctl = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("nemuctl")
        let env = ["HOME": home.path, "CFFIXED_USER_HOME": home.path, "ANDROID_SDK_ROOT": sdk.path, "ANDROID_HOME": sdk.path,
                   "JAVA_HOME": sdk.appendingPathComponent("java").path].merging(env) { $1 }
        guard let r = try? Shell.run(nemuctl, args, env: env, timeout: timeout) else { return Output() }
        return Output(status: r.status, out: r.out, combined: r.combined)
    }

    /// Puts an instance on disk without going through `create`.
    func addInstance(_ id: Int, name: String, lastPid: Int32 = 0) {
        let avd = avdRoot.appendingPathComponent("nemu_\(id).avd")
        try? fm.createDirectory(at: avd, withIntermediateDirectories: true)
        try? "hw.cpu.ncore=4\nhw.ramSize=2048\n".write(
            to: avd.appendingPathComponent("config.ini"), atomically: true, encoding: .utf8)
        try? "path=\(avd.path)\n".write(
            to: avdRoot.appendingPathComponent("nemu_\(id).ini"), atomically: true, encoding: .utf8)
        var list = (try? JSONSerialization.jsonObject(with: Data(contentsOf: instances))) as? [[String: Any]] ?? []
        list.append(["id": String(id), "name": name, "avdName": "nemu_\(id)", "port": 5600 + id * 2,
                     "cores": 4, "memoryMB": 2048, "width": 720, "height": 1600, "dpi": 320,
                     "systemImage": "system-images;android-36.1;google_apis_playstore;arm64-v8a",
                     "device": "medium_phone", "createdAt": "2026-01-01T00:00:00Z", "lastPid": Int(lastPid)])
        try? JSONSerialization.data(withJSONObject: list).write(to: instances)
    }

    @discardableResult
    func file(_ path: String, _ contents: String = "x") -> URL {
        let url = home.appendingPathComponent(path)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func exists(_ path: String) -> Bool { fm.fileExists(atPath: home.appendingPathComponent(path).path) }
}
