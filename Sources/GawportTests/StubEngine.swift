import Darwin
import Foundation
import GawportCore

/// While this file is there, the engine takes its time to stop.
nonisolated(unsafe) private var slowStop: UnsafeMutablePointer<CChar>?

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
    if env["GAWPORT_STUB_CRASH"] != nil {
        FileHandle.standardError.write(Data("INFO | starting\ndyld: Library not loaded: @rpath/libfoo.dylib\n".utf8))
        exit(134)
    }
    // Seen on the real engine, when the room went between our look and its own.
    if env["GAWPORT_STUB_FULL"] != nil {
        FileHandle.standardError.write(Data("FATAL        | Not enough space to create userdata partition. Available: 33944.68 MB at /x, need 39321.60 MB.\n".utf8))
        exit(1)
    }
    if let home = env["HOME"] {
        try? (env["ANDROID_EMU_VK_SELECT_ICD"] ?? "").write(toFile: home + "/engine-icd", atomically: true, encoding: .utf8)
        try? (env["TMPDIR"] ?? "").write(toFile: home + "/engine-tmpdir", atomically: true, encoding: .utf8)
        try? (env["ANDROID_EMULATOR_WAIT_TIME_BEFORE_KILL"] ?? "").write(toFile: home + "/engine-patience", atomically: true, encoding: .utf8)
        try? (env["DYLD_LIBRARY_PATH"] ?? "").write(toFile: home + "/engine-dyld", atomically: true, encoding: .utf8)
        try? String(getpid()).write(toFile: home + "/engine-pid", atomically: true, encoding: .utf8)
        // The last one: whoever sees it finds the others too.
        try? args.joined(separator: "\n").write(toFile: home + "/engine-args", atomically: true, encoding: .utf8)
    }
    slowStop = strdup((env["HOME"] ?? "") + "/slow-stop")
    func log(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }
    let isStarting = env["GAWPORT_STUB_STARTING"] != nil
    if isStarting {
        // The first start of a device: making its disks takes a moment.
        usleep(1_500_000)
        try? "whole".write(toFile: (env["HOME"] ?? "") + "/engine-disks", atomically: true, encoding: .utf8)
        // Seen on the real engine: it goes on to load the state, then quits.
        signal(SIGTERM) { _ in
            let line = "INFO         | Successfully loaded snapshot 'default_boot' using 763 ms\n"
            _ = line.withCString { write(STDOUT_FILENO, $0, strlen($0)) }
            _exit(0)
        }
    } else if env["GAWPORT_STUB_UNSAVED"] == nil {
        signal(SIGTERM) { _ in
            if let slowStop, access(slowStop, F_OK) == 0 { return }
            // Seen on the real engine: an open Vulkan app, and it still says how long that took.
            let refusal = "WARNING      | Not saving state: current state does not support snapshotting. Reason: UNSUPPORTED_VK_APP\n"
            if getenv("GAWPORT_STUB_REFUSES") != nil { _ = refusal.withCString { write(STDOUT_FILENO, $0, strlen($0)) } }
            let line = "INFO         | Saving snapshot 'default_boot' took 5 ms\n"
            _ = line.withCString { write(STDOUT_FILENO, $0, strlen($0)) }
            _exit(0)
        }
    }
    // Never outlive a crashed test run.
    alarm(120)
    if let port = value("-grpc").flatMap(UInt16.init) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in(), on: Int32 = 1
        // The port may still be warm from the engine of the test before.
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        listen(fd, 8)
        if !isStarting { log("INFO         | Boot completed in 5 ms") }
        // Whoever only looks whether the port is open is let go again. Left waiting, the ninth found it closed.
        while true { close(accept(fd, nil, nil)) }
    }
    while true { pause() }
}

/// A throwaway home and SDK for `gawport`, so a test exercises the same path a
/// user does without an emulator or the real instance list. Commands may run
/// on another thread; nothing else changes after set-up.
final class Sandbox: @unchecked Sendable {
    let home: URL
    let sdk: URL
    private let fm = FileManager.default, isOwn: Bool

    /// One file for all sandboxes: macOS scans every program that it has not seen before it lets it run,
    /// and on a busy Mac that took ten seconds for each copy.
    private static let engine: URL = {
        let copy = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("emulator")
        try? FileManager.default.copyItem(at: Bundle.main.executableURL!, to: copy)
        return copy
    }()

    /// Without a home it makes one of its own, which goes when it goes.
    init(home: URL? = nil) {
        isOwn = home == nil
        self.home = home ?? fm.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("gawport-sandbox-\(UUID().uuidString)")
        sdk = self.home.appendingPathComponent("sdk")
        for dir in ["emulator", "platform-tools", "system-images"] {
            try? fm.createDirectory(at: sdk.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try? fm.createDirectory(at: avdRoot, withIntermediateDirectories: true)
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        try? fm.linkItem(at: Self.engine, to: sdk.appendingPathComponent("emulator/emulator"))
        setEngineVersion("37.3.10")
        file("sdk/system-images/android-36.1/google_apis_playstore/arm64-v8a/system.img")
        // A booted guest; `emu kill` ends the engine the way the console does.
        script("platform-tools/adb", """
        echo "$*" >> "$HOME/adb-log"
        [ -e "$HOME/unapproved" ] && { echo "error: device unauthorized." >&2; exit 1; }
        [ -e "$HOME/offline" ] && { echo "adb: device offline" >&2; exit 1; }
        [ -e "$HOME/hung" ] && exec sleep 60
        case "$*" in *app_process*)
          [ -e "$HOME/helper-hangs" ] && exec sleep 60
          [ -e "$HOME/helper-breaks" ] && { cat "$HOME/helper-breaks" >&2; exit 1; } ;;
        esac
        case "$*" in
          *sys.boot_completed*) [ -e "$HOME/booting" ] || [ ! -e "$HOME/engine-pid" ] || echo 1 ;;
          *screencap*)
            [ -e "$HOME/slow-screen" ] && sleep 3
            dumpsys() { cat "$HOME/focus" 2>/dev/null; }; getprop() { cat "$HOME/shutdown" 2>/dev/null; }; screencap() { cat "$HOME/screen.png"; }
            for sent; do :; done; eval "$sent" ;;
          *"Helper wallpaper"*) cat "$HOME/wallpaper-id" 2>/dev/null || echo 0 ;;
          *"Helper set-wallpaper"*|*"Helper use-wallpaper"*) cat > "$HOME/wallpaper.png" ;;
          *"Helper apps"*) cat "$HOME/app-list" ;;
          *md5sum*) cat "$HOME/app-state" ;;
          *"packages -3"*) cat "$HOME/user-packages" ;;
          *"packages -d"*) cat "$HOME/off-packages" 2>/dev/null; true ;;
          *"packages -e"*) grep -vxF -f "$HOME/off-packages" "$HOME/all-packages" 2>/dev/null; true ;;
          *"list packages"*) cat "$HOME/all-packages" ;;
          *"pm disable-user"*|*"pm enable"*)
            touch "$HOME/off-packages"
            pm() {
              grep -vxF "package:$4" "$HOME/off-packages" > "$HOME/on-packages"; mv "$HOME/on-packages" "$HOME/off-packages"
              [ "$1" = enable ] || { grep -xF "package:$4" "$HOME/all-packages" >> "$HOME/off-packages"; }; true
            }
            for sent; do :; done; eval "$sent" ;;
          *"uninstall com.mmadwn.gawport.home") rm -f "$HOME/home-copy" "$HOME/home-chosen" ;;
          *"install "*gawport-home.apk)
            [ -e "$HOME/home-breaks" ] && { echo "Failure [INSTALL_FAILED_USER_RESTRICTED]"; exit 1; }
            for file; do :; done; shasum -a 256 "$file" | cut -d ' ' -f 1 > "$HOME/home-copy"; echo Success ;;
          *"pm path com.mmadwn.gawport.home"*)
            [ -e "$HOME/home-copy" ] && echo "$(cat "$HOME/home-copy")  /data/app/x/base.apk"
            [ -e "$HOME/home-chosen" ] && echo com.mmadwn.gawport.home/.Home || echo com.android.launcher/.Launcher ;;
          *add-role-holder*) [ -e "$HOME/slow-role" ] && sleep 4; [ -e "$HOME/role-refused" ] || touch "$HOME/home-chosen" ;;
          *"am start -W"*) [ ! -e "$HOME/busy" ] ;;
          *query-activities*)
            # Runs what was sent, with a guest whose every app can be opened but one, and those that are off.
            cmd() { for package; do :; done; grep -qxF "package:$package" "$HOME/off-packages" 2>/dev/null && package=missing; case "$package" in *missing*) echo "No activities found" ;; *) printf '1 activities found:\n  Activity #0:\n    priority=0 match=0x108000\n    %s/.Main\n' "$package" ;; esac; }
            am() { echo "did: am $*" >> "$HOME/adb-log"; }
            for sent; do :; done; eval "$sent" ;;
          *"cmd game"*notes*) echo "Package com.example.notes is not of game type"; exit 255 ;;
          *install*bad.apk*) echo "Failure [INSTALL_PARSE_FAILED_NOT_APK]"; exit 1 ;;
          *"settings "*global*)
            settings() { case "$1" in get) cat "$HOME/setting-$3" 2>/dev/null || echo null ;; put) echo "$4" > "$HOME/setting-$3" ;; delete) rm -f "$HOME/setting-$3" ;; esac; }
            for sent; do :; done; eval "$sent" ;;
          *"emu kill"*) [ -e "$HOME/stuck" ] && exec sleep 60; [ ! -e "$HOME/deaf" ] && kill "$(cat "$HOME/engine-pid")" && rm -f "$HOME/engine-pid" ;;
        esac
        """)
    }

    deinit { if isOwn { try? fm.removeItem(at: home) } }

    var support: URL { home.appendingPathComponent("Library/Application Support/Gawport") }
    var instances: URL { support.appendingPathComponent("instances.json") }
    var avdRoot: URL { home.appendingPathComponent(".android/avd") }
    /// How the engine was launched; waits for it to come up.
    var engineArguments: [String] {
        wait { exists("engine-args") }
        return (try? String(contentsOf: home.appendingPathComponent("engine-args"), encoding: .utf8))?.components(separatedBy: "\n") ?? []
    }

    func setEngineVersion(_ version: String) {
        try? "Pkg.Revision=\(version)\n".write(
            to: sdk.appendingPathComponent("emulator/source.properties"), atomically: true, encoding: .utf8)
    }

    /// Extra environment for the next commands.
    var env: [String: String] = [:]

    /// PID of the engine that was started last.
    var enginePid: Int32? {
        _ = engineArguments
        return (try? String(contentsOf: home.appendingPathComponent("engine-pid"), encoding: .utf8)).flatMap(Int32.init)
    }

    private func script(_ path: String, _ body: String) {
        let url = sdk.appendingPathComponent(path)
        try? "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        chmod(url.path, 0o755)
    }

    struct Output {
        var status: Int32 = -1
        var out = ""
        var combined = "gawport did not finish"
        var ok: Bool { status == 0 }
    }

    @discardableResult
    func ctl(_ args: String..., timeout: TimeInterval = 120) -> Output { run(args, timeout: timeout) }

    func run(_ args: [String], timeout: TimeInterval = 120) -> Output {
        let gawport = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("gawport")
        let env = ["HOME": home.path, "CFFIXED_USER_HOME": home.path, "ANDROID_SDK_ROOT": sdk.path, "ANDROID_HOME": sdk.path].merging(env) { $1 }
        guard let r = try? Shell.run(gawport, args, env: env, timeout: timeout) else { return Output() }
        return Output(status: r.status, out: r.out, combined: r.combined)
    }

    /// Puts an instance on disk without going through `create`.
    func addInstance(_ id: Int, name: String, lastPid: Int32 = 0, port: Int? = nil) {
        let avd = avdRoot.appendingPathComponent("gawport_\(id).avd")
        try? fm.createDirectory(at: avd, withIntermediateDirectories: true)
        try? "hw.cpu.ncore=4\nhw.ramSize=2048\n".write(
            to: avd.appendingPathComponent("config.ini"), atomically: true, encoding: .utf8)
        try? "path=\(avd.path)\n".write(
            to: avdRoot.appendingPathComponent("gawport_\(id).ini"), atomically: true, encoding: .utf8)
        var list = (try? JSONSerialization.jsonObject(with: Data(contentsOf: instances))) as? [[String: Any]] ?? []
        list.append(["id": String(id), "name": name, "avdName": "gawport_\(id)", "port": port ?? 5600 + id * 2,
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

    /// The engine's tool that packs a disk, without the packing.
    func packsDisks() { chmod(file("sdk/emulator/qemu-img", "#!/bin/sh\necho packed > \"$7\"\n").path, 0o755) }

    func exists(_ path: String) -> Bool { fm.fileExists(atPath: home.appendingPathComponent(path).path) }
}
