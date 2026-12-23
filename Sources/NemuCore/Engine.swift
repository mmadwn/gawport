import Foundation
import Darwin

public enum Engine {
    // MARK: - Ports

    static func portIsFree(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bound == 0
    }

    static func allocatePort(excluding: Set<Int>) -> Int {
        var port = 5572
        while port <= 5682 {  // the last console port adb looks at
            if !excluding.contains(port), portIsFree(port) { return port }
            port += 2
        }
        return 5572
    }

    // MARK: - Create

    public static let playImage = "system-images;android-36.1;google_apis_playstore;arm64-v8a"

    /// Creates an AVD. With a `device`, its screen replaces the one in `hardware`.
    public static func create(name: String, hardware: InstancePreferences = .standard, driver: GraphicsDriver = .automatic,
                              systemImage: String = playImage, device: String? = nil) throws -> Instance {
        let name = try validName(name)
        try hardware.validate()
        try NemuPaths.ensure()
        guard let avdmanager = Sdk.avdmanager, let javaHome = Sdk.javaHome else {
            throw NemuError.missingTool("Android SDK cmdline-tools or Java (Android Studio JBR)")
        }

        var imageComponents = systemImage.split(separator: ";").map(String.init)
        if imageComponents.first == "system-images" { imageComponents.removeFirst() }
        let imagePath = imageComponents.joined(separator: "/")
        guard let images = Sdk.systemImages,
              FileManager.default.fileExists(atPath: images.appendingPathComponent(imagePath).path) else {
            throw NemuError.failed("System image not installed: \(systemImage).\nInstall it with sdkmanager first.")
        }

        // A name that has files on disk is taken, listed or not: they may be
        // the only copy of someone's instance. Hence no --force either.
        let existing = InstanceStore.shared.all
        let taken = avdIDsOnDisk().union(existing.compactMap { Int($0.id) })
        let id = String((taken.max() ?? 0) + 1)
        let avdName = "nemu_\(id)"

        let result = try Shell.run(
            avdmanager,
            ["create", "avd", "-n", avdName, "-k", systemImage, "-d", device ?? "medium_phone"],
            env: ["JAVA_HOME": javaHome.path],
            input: "no\n"
        )
        let configURL = NemuPaths.avdRoot.appendingPathComponent("\(avdName).avd/config.ini")
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            throw NemuError.failed("avdmanager failed to create \(avdName):\n\(result.combined)")
        }

        // avdmanager (cmdline-tools vs SDK XML v4) writes `target=android-0`, which
        // makes the emulator think the ABI is unknown and silently falls back to TCG.
        // The target string is what enables HVF on Apple Silicon.
        let iniURL = NemuPaths.avdRoot.appendingPathComponent("\(avdName).ini")
        var ini = try ConfigFile(contents: String(contentsOf: iniURL, encoding: .utf8))
        let apiName = systemImage.split(separator: ";").dropFirst().first.map(String.init) ?? "android-36.1"
        ini["target"] = apiName.hasPrefix("android-") ? apiName : "android-" + apiName
        try ini.write(to: iniURL)

        var cfg = try ConfigFile(contents: String(contentsOf: configURL, encoding: .utf8))
        cfg["avd.id"] = avdName
        cfg["avd.name"] = avdName
        cfg["avd.ini.displayname"] = name
        var hardware = hardware
        if device != nil, let width = cfg["hw.lcd.width"].flatMap(Int.init), let height = cfg["hw.lcd.height"].flatMap(Int.init),
           let dpi = cfg["hw.lcd.density"].flatMap(Int.init) {
            (hardware.width, hardware.height, hardware.dpi) = (width, height, dpi)
        }
        hardware.write(to: &cfg)
        cfg["hw.gpu.enabled"] = "yes"
        cfg["hw.gpu.mode"] = "host"
        cfg["hw.keyboard"] = "yes"
        cfg["PlayStore.enabled"] = SystemImage(id: systemImage)?.hasPlayStore == false ? "no" : "true"
        cfg["disk.dataPartition.size"] = "8G"
        cfg["fastboot.forceColdBoot"] = "no"
        cfg["fastboot.forceFastBoot"] = "yes"
        cfg.remove { line in
            let key = line.split(separator: "=", maxSplits: 1).first.map(String.init) ?? line
            return key.hasPrefix("skin.") || key == "disk.dataPartition.path"
        }
        try cfg.write(to: configURL)

        let port = allocatePort(excluding: Set(existing.map(\.port)))
        let instance = Instance(
            id: id, name: name, avdName: avdName, port: port,
            cores: hardware.cores, memoryMB: hardware.memoryMB,
            width: hardware.width, height: hardware.height, dpi: hardware.dpi,
            systemImage: systemImage, device: device ?? "medium_phone",
            createdAt: Date(), lastPid: 0, graphicsDriver: driver
        )
        InstanceStore.shared.add(instance)
        return instance
    }

    /// Numbers of the `nemu_<n>` AVDs that have files, whether listed or not.
    static func avdIDsOnDisk() -> Set<Int> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: NemuPaths.avdRoot.path)) ?? []
        return Set(files.compactMap { file in
            let url = URL(fileURLWithPath: file)
            guard ["avd", "ini"].contains(url.pathExtension), file.hasPrefix("nemu_") else { return nil }
            return Int(url.deletingPathExtension().lastPathComponent.dropFirst("nemu_".count))
        })
    }

    /// Updates hardware settings for a stopped instance. Changes apply on the
    /// next boot. The quick boot state no longer fits and is dropped; named
    /// snapshots stay, and load again once the same hardware is set.
    @discardableResult
    public static func updateSettings(_ instance: Instance, to wanted: InstancePreferences,
                                      driver: GraphicsDriver? = nil) throws -> Instance {
        if EngineProcess.pid(of: instance) != nil {
            throw NemuError.failed("Stop \(instance.name) before changing hardware settings.")
        }
        try wanted.validate()
        if let driver, driver != instance.graphicsDriver ?? .automatic {
            InstanceStore.shared.update(instance.id) { $0.graphicsDriver = driver }
            // The saved state holds the other driver's objects.
            dropQuickBoot(instance)
        }
        guard try wanted != InstancePreferences.load(instance) else { return InstanceStore.shared.get(instance.id) ?? instance }
        var cfg = try ConfigFile(url: instance.configFile)
        wanted.write(to: &cfg)
        try cfg.write(to: instance.configFile)
        dropQuickBoot(instance)
        return InstanceStore.shared.update(instance.id) { $0 = wanted.applied(to: $0) } ?? instance
    }

    // MARK: - Boot / stop

    @discardableResult
    public static func boot(_ instance: Instance, headless: Bool = true,
                            cold: Bool = false,
                            snapshot: String? = nil) throws -> Int32 {
        let engine = try EngineBinary.usable()
        guard EngineProcess.pid(of: instance) == nil else { throw NemuError.alreadyRunning }

        // The emulator registers with the adb server at launch; without a live
        // server it comes up unreachable (no console port, no adb device).
        if let adb = Sdk.adb {
            _ = try? Shell.run(adb, ["start-server"])
        }

        // A killed engine can leave its AVD lock behind.
        removeLocks(instance)

        var args = [
            "-avd", instance.avdName,
            "-port", String(instance.port),
            "-gpu", "host",
            "-no-boot-anim",
            "-netdelay", "none",
            "-netspeed", "full",
            "-grpc", String(instance.grpcPort),
            // Without this the port answers anyone on the network.
            "-grpc-use-token",
        ]
        // Snapshots are enabled by default: the guest resumes from the last
        // clean shutdown and saves again on the next stop.
        if ProcessInfo.processInfo.environment["NEMU_NO_SNAPSHOT"] == "1" {
            args.append("-no-snapshot")
        } else if cold {
            // Boot without restoring, but still save a fresh snapshot on exit.
            args.append("-no-snapshot-load")
        } else if let snapshot, !snapshot.isEmpty {
            // The engine silently cold boots when it cannot load a snapshot.
            guard let info = snapshotInfos(instance).first(where: { $0.name == snapshot }) else {
                throw NemuError.failed("\(instance.name) has no snapshot named \(snapshot).")
            }
            guard info.fitsHardware else {
                throw NemuError.failed("Snapshot \(snapshot) was saved with other hardware settings. Restore them to use it.")
            }
            args.append(contentsOf: ["-snapshot", snapshot])
        }
        if headless { args.append("-no-window") }
        // Both go through the Mac's own permission prompt on first use.
        if instance.usesMacCamera == true { args += ["-camera-back", "webcam0", "-camera-front", "webcam0"] }
        if instance.usesMacMicrophone == true { args.append("-allow-host-audio") }
        // Audio shares the host device through QEMU's CoreAudio backend; the
        // guest goldfish audio device is enabled by hw.audioOutput/Input.
        if ProcessInfo.processInfo.environment["NEMU_NO_AUDIO"] == "1" { args.append("-no-audio") }

        var childEnv = ProcessInfo.processInfo.environment
        if let sdk = Sdk.root { childEnv["ANDROID_SDK_ROOT"] = sdk.path }
        childEnv.merge(engine.environment) { mine, _ in mine }
        childEnv.merge(instance.graphicsDriver?.environment ?? [:]) { $1 }

        try NemuPaths.ensure()
        if portIsOpen(instance.grpcPort) {
            let message = "gRPC port \(instance.grpcPort) is already in use"
            LifecycleStore.shared.fail(instance.avdName, .portInUse, message)
            throw NemuError.failed(message)
        }
        // One log per run, so a failure is explained by its own output.
        let log = instance.logFile
        let previous = log.deletingPathExtension().appendingPathExtension("previous.log")
        try? FileManager.default.removeItem(at: previous)
        try? FileManager.default.moveItem(at: log, to: previous)
        LifecycleStore.shared.begin(instance.avdName)
        let pid: Int32
        do {
            pid = try spawnDetached(executable: engine.url, arguments: args,
                                    environment: childEnv, log: log)
        } catch {
            LifecycleStore.shared.fail(instance.avdName, .spawn, "spawn failed: \(error.localizedDescription)")
            throw error
        }
        monitorBoot(instance)

        InstanceStore.shared.update(instance.id) { $0.lastPid = pid }
        return pid
    }

    /// Spawns the engine in its own session (`POSIX_SPAWN_SETSID`) so closing
    /// the launching terminal cannot deliver SIGHUP to an emulator that is
    /// still running.
    private static func spawnDetached(executable: URL,
                                      arguments: [String],
                                      environment: [String: String],
                                      log: URL) throws -> Int32 {
        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }

        let logPath = log.path
        let openPath: (UnsafePointer<CChar>) -> Void = { path in
            posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, path,
                                             O_WRONLY | O_CREAT | O_APPEND, 0o644)
            posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, path,
                                             O_WRONLY | O_CREAT | O_APPEND, 0o644)
        }
        logPath.withCString(openPath)

        var attributes: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))

        let argStrings: [String] = [executable.path] + arguments
        let argv = argStrings.map { strdup($0) }
        defer { argv.forEach { free($0) } }
        var argvPointers: [UnsafeMutablePointer<CChar>?] = argv.map { $0 }
        argvPointers.append(nil)

        let envStrings: [String] = environment.map { "\($0.key)=\($0.value)" }
        let envp = envStrings.map { strdup($0) }
        defer { envp.forEach { free($0) } }
        var envPointers: [UnsafeMutablePointer<CChar>?] = envp.map { $0 }
        envPointers.append(nil)

        var pid: pid_t = 0
        let result = argvPointers.withUnsafeMutableBufferPointer { argvBuffer in
            envPointers.withUnsafeMutableBufferPointer { envBuffer in
                posix_spawn(&pid, executable.path, &actions, &attributes,
                            argvBuffer.baseAddress, envBuffer.baseAddress)
            }
        }
        guard result == 0 else {
            throw NemuError.failed("posix_spawn failed: \(String(cString: strerror(result)))")
        }
        return pid
    }

    /// What a client needs to reach a running engine.
    public struct GrpcAccess: Sendable {
        public let port: Int
        /// Nil for an engine that was started without one.
        public let token: String?
    }

    /// Nil until the engine accepts connections. The token comes from the file
    /// it publishes for this user only.
    public static func grpcAccess(_ instance: Instance) -> GrpcAccess? {
        guard let pid = EngineProcess.pid(of: instance), portIsOpen(instance.grpcPort) else { return nil }
        let file = NemuPaths.engineHome
            .appendingPathComponent("Library/Caches/TemporaryItems/avd/running/pid_\(pid).ini")
        guard let published = try? ConfigFile(url: file) else { return nil }
        return GrpcAccess(port: instance.grpcPort, token: published["grpc.token"])
    }

    private static func removeLocks(_ instance: Instance) {
        for lock in ["multiinstance.lock", "hardware-qemu.ini.lock"] {
            try? FileManager.default.removeItem(at: instance.avdDir.appendingPathComponent(lock))
        }
    }

    /// Drops the state of the last shutdown. Snapshots the user named are theirs.
    private static func dropQuickBoot(_ instance: Instance) {
        try? FileManager.default.removeItem(
            at: instance.avdDir.appendingPathComponent("snapshots/default_boot"))
    }

    /// Stops the engine. Returns true when `shouldCancel` cut it short: before
    /// the kill with `discardState`, otherwise by killing without a save.
    @discardableResult
    public static func stop(_ instance: Instance, progress: ((String) -> Void)? = nil,
                            discardState: Bool = false,
                            shouldCancel: (() -> Bool)? = nil) -> Bool {
        var phase = "stopping"
        func report(_ next: String) {
            guard next != phase else { return }
            phase = next
            progress?(next)
        }
        func finish() {
            removeLocks(instance)
            InstanceStore.shared.update(instance.id) { $0.lastPid = 0 }
            LifecycleStore.shared.stopped(instance.avdName)
            report("stopped")
        }
        guard let pid = EngineProcess.pid(of: instance) else {
            finish()
            return false
        }

        LifecycleStore.shared.stopping(instance.avdName)
        var logOffset = (try? FileManager.default.attributesOfItem(
            atPath: instance.logFile.path)[.size] as? Int) ?? 0
        func scanLog() {
            guard let handle = try? FileHandle(forReadingFrom: instance.logFile) else { return }
            defer { try? handle.close() }
            guard (try? handle.seek(toOffset: UInt64(logOffset))) != nil,
                  let data = try? handle.readToEnd() else { return }
            logOffset += data.count
            let text = String(decoding: data, as: UTF8.self)
            if text.contains("Saving with gfxstream") {
                report("saving snapshot")
            } else if text.contains("Not saving state") || text.contains("Deleting snapshot") {
                report("snapshot skipped")
            }
        }
        func alive() -> Bool { EngineProcess.isEngine(pid, avd: instance.avdName) }
        /// True once the engine is gone; false on timeout or cancel.
        func waitForExit(_ seconds: Int, cancellable: Bool = true) -> Bool {
            for _ in 0..<(seconds * 4) {
                if !alive() { return true }
                if cancellable, shouldCancel?() == true { return false }
                scanLog()
                usleep(250_000)
            }
            return !alive()
        }
        func forceKill() {
            if alive() { kill(pid, SIGKILL) }
            _ = waitForExit(10, cancellable: false)
            // Its last state may be half written, and is older than the disk.
            dropQuickBoot(instance)
        }

        let adb = Adb(serial: instance.serial)
        // Flush the guest filesystem first, so installs survive a kill.
        _ = try? adb?.shell("sync", timeout: Adb.probeTimeout)
        var cancelled = false
        if discardState {
            report("discarding state")
            if shouldCancel?() == true {
                report("delete cancelled")
                LifecycleStore.shared.bootCompleted(instance.avdName)
                return true
            }
            forceKill()
        } else {
            report("flushing disk")
            adb?.kill()
            report("waiting for shutdown")
            // A graceful stop also writes the quick boot snapshot (RAM + disk
            // metadata), which can take well over 15 s for a 3-4 GB guest.
            var exited = waitForExit(60)
            if !exited, shouldCancel?() != true {
                kill(pid, SIGTERM)
                exited = waitForExit(30)
            }
            if !exited {
                cancelled = shouldCancel?() == true
                report(cancelled ? "cancelling" : "forcing shutdown")
                forceKill()
            }
        }
        finish()
        return cancelled
    }

    /// Non-blocking boot milestones: gRPC listening, then adb boot completed.
    private static func monitorBoot(_ instance: Instance) {
        DispatchQueue.global(qos: .utility).async { runBootMonitor(instance) }
    }

    /// Blocking form used by `nemuctl monitor` and `boot --wait`.
    public static func runBootMonitor(_ instance: Instance) {
            let avd = instance.avdName
            let deadline = Date().addingTimeInterval(240)
            var grpcSeen = false
            var adb: Adb?
            while Date() < deadline {
                if EngineProcess.find(avd) == nil {
                    LifecycleStore.shared.fail(avd, .engineExited, lastWords(instance))
                    return
                }
                if !grpcSeen, portIsOpen(instance.grpcPort) {
                    grpcSeen = true
                    LifecycleStore.shared.grpcReady(avd)
                    adb = Adb(serial: instance.serial)
                }
                if grpcSeen, let adb, adb.isBooted() {
                    prepareGuest(adb)
                    LifecycleStore.shared.bootCompleted(avd)
                    return
                }
                if grpcSeen, adb == nil {
                    LifecycleStore.shared.fail(avd, .adbUnavailable, "adb is unavailable")
                    return
                }
                Thread.sleep(forTimeInterval: 1)
            }
            LifecycleStore.shared.fail(avd, .bootTimeout, "boot timed out after 240s")
    }

    /// Settings that keep a fresh Android from getting in the way of a player:
    /// the screen stays on, games go full screen without a lesson, and the
    /// keyboard does not open a stylus tutorial over the text field.
    private static func prepareGuest(_ adb: Adb) {
        _ = try? adb.shell("""
        settings put global stay_on_while_plugged_in 7; \
        settings put secure immersive_mode_confirmations confirmed; \
        settings put secure stylus_handwriting_enabled 0
        """, timeout: Adb.probeTimeout)
    }

    /// Why the engine died, in its own words: the last errors in its log, or
    /// simply its last lines.
    static func lastWords(_ instance: Instance) -> String {
        let log = (try? Data(contentsOf: instance.logFile)).map { String(decoding: $0.suffix(16_384), as: UTF8.self) }
        let lines = (log ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let errors = lines.filter {
            $0.range(of: "FATAL|ERROR|PANIC|dyld|abort", options: [.regularExpression, .caseInsensitive]) != nil
        }
        let words = (errors.isEmpty ? lines : errors).suffix(2).map { String($0.prefix(300)) }
        return words.isEmpty ? "it left no output" : words.joined(separator: "\n")
    }

    /// True when the gRPC endpoint is accepting connections.
    public static func grpcReady(_ instance: Instance) -> Bool {
        portIsOpen(instance.grpcPort)
    }

    static func portIsOpen(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var tv = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    public struct TrashRecord: Sendable {
        public let instance: Instance
        public let avdTrash: URL
        public let iniTrash: URL?
    }

    /// Moves an instance to the Trash. Returns nil when there was nothing to keep
    /// or `shouldCancel` stopped it in time.
    @discardableResult
    public static func delete(_ instance: Instance, progress: ((String) -> Void)? = nil,
                              shouldCancel: (() -> Bool)? = nil) throws -> TrashRecord? {
        let cancelled = stop(instance, progress: progress, discardState: true,
                             shouldCancel: shouldCancel)
        if cancelled || shouldCancel?() == true {
            progress?("delete cancelled")
            return nil
        }
        progress?("moving to Trash")
        // Without files there is nothing to keep, only an entry to drop.
        let avdTrash = FileManager.default.fileExists(atPath: instance.avdDir.path)
            ? try moveToTrash(instance.avdDir) : nil
        let iniTrash = try? moveToTrash(instance.avdIni)
        try? FileManager.default.removeItem(at: instance.logFile)
        LifecycleStore.shared.forget(instance.avdName)
        InstanceStore.shared.remove(instance.id)
        progress?("deleted")
        return avdTrash.map { TrashRecord(instance: instance, avdTrash: $0, iniTrash: iniTrash) }
    }

    /// Restores an AVD that `delete` moved to the Trash. Fails without touching
    /// anything when an instance with the same id already exists again.
    @discardableResult
    public static func restore(_ record: TrashRecord, progress: ((String) -> Void)? = nil) throws -> Bool {
        let fm = FileManager.default
        let instance = record.instance
        guard InstanceStore.shared.get(instance.id) == nil,
              !fm.fileExists(atPath: instance.avdDir.path) else { return false }
        progress?("restoring files")
        try fm.moveItem(at: record.avdTrash, to: instance.avdDir)
        if let ini = record.iniTrash, fm.fileExists(atPath: ini.path),
           !fm.fileExists(atPath: instance.avdIni.path) {
            try? fm.moveItem(at: ini, to: instance.avdIni)
        }
        var restored = instance
        restored.lastPid = 0
        InstanceStore.shared.add(restored)
        progress?("restored")
        return true
    }

    /// Deletes only Nemu-owned entries from the Trash (`nemu_<id>.avd`,
    /// `nemu_<id>.ini`, and Finder's duplicate suffixes); anything else stays.
    @discardableResult
    public static func emptyTrash(progress: ((String) -> Void)? = nil) throws -> Int {
        let fm = FileManager.default
        let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        let items = try fm.contentsOfDirectory(atPath: trash.path)
        let pattern = try NSRegularExpression(pattern: "^nemu_[0-9]+\\.(avd|ini)( \\([0-9]+\\))?$")
        var removed = 0
        for item in items {
            let range = NSRange(item.startIndex..., in: item)
            guard pattern.firstMatch(in: item, range: range) != nil else { continue }
            progress?("removing \(item)")
            if (try? fm.removeItem(at: trash.appendingPathComponent(item))) != nil {
                removed += 1
            }
        }
        progress?("emptied \(removed) items")
        return removed
    }

    private static func moveToTrash(_ url: URL) throws -> URL {
        let fm = FileManager.default
        let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        var dest = trash.appendingPathComponent(url.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = trash.appendingPathComponent("\(url.lastPathComponent) (\(n))")
            n += 1
        }
        try fm.moveItem(at: url, to: dest)
        return dest
    }

    public static func validateSnapshotName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil else {
            throw NemuError.failed("Snapshot name may only contain letters, digits, dot, dash and underscore")
        }
        return name
    }

    /// Runs one command through the emulator console and returns its output.
    private static func consoleCommand(_ instance: Instance, _ command: String) throws -> String {
        let tokenURL = NemuPaths.engineHome.appendingPathComponent(".emulator_console_auth_token")
        guard let token = try? String(contentsOf: tokenURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            throw NemuError.failed("Emulator console auth token not found")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        process.arguments = ["-w", "300", "127.0.0.1", String(instance.port)]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        input.fileHandleForWriting.write(
            "auth \(token)\r\n\(command)\r\nquit\r\n".data(using: .utf8)!)
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// Saves the running guest to a named snapshot through the emulator console.
    public static func saveSnapshot(_ instance: Instance, name raw: String,
                                    progress: ((String) -> Void)? = nil) throws {
        let name = try validateSnapshotName(raw)
        progress?("saving snapshot")
        let text = try consoleCommand(instance, "avd snapshot save \(name)")
        guard text.contains("OK"), !text.contains("KO") else {
            throw NemuError.failed(text.isEmpty ? "No response from the emulator console" : text)
        }
        progress?("saved snapshot \(name)")
    }

    /// Deletes a stored snapshot through the emulator console.
    public static func deleteSnapshot(_ instance: Instance, name raw: String,
                                      progress: ((String) -> Void)? = nil) throws {
        let name = try validateSnapshotName(raw)
        guard Engine.refresh(instance).isRunning else {
            throw NemuError.failed("Boot the instance first: snapshots are deleted through the emulator console")
        }
        progress?("deleting snapshot")
        let text = try consoleCommand(instance, "avd snapshot del \(name)")
        guard text.contains("OK"), !text.contains("KO") else {
            throw NemuError.failed(text.isEmpty ? "No response from the emulator console" : text)
        }
        progress?("deleted snapshot \(name)")
    }

    public struct SnapshotInfo: Sendable, Equatable {
        public let name: String
        public let bytes: UInt64
        public let modified: Date?
        /// False when it was saved with other hardware settings: the engine
        /// refuses such a snapshot until they are set back.
        public let fitsHardware: Bool

        public init(name: String, bytes: UInt64, modified: Date?, fitsHardware: Bool = true) {
            self.name = name
            self.bytes = bytes
            self.modified = modified
            self.fitsHardware = fitsHardware
        }

        public var sizeLabel: String {
            let gb = Double(bytes) / 1_000_000_000
            if gb >= 1 { return String(format: "%.1f GB", gb) }
            return String(format: "%.0f MB", Double(bytes) / 1_000_000)
        }

        public var label: String {
            let sizeLabel = self.sizeLabel + (fitsHardware ? "" : " · other hardware")
            guard let modified else { return name + " — " + sizeLabel }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            return name + " — " + sizeLabel + " · " + formatter.string(from: modified)
        }
    }

    public static func snapshotInfos(_ instance: Instance) -> [SnapshotInfo] {
        let dir = instance.avdDir.appendingPathComponent("snapshots")
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        var infos: [SnapshotInfo] = []
        for name in names {
            let path = dir.appendingPathComponent(name).path
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            let attrs = try? fm.attributesOfItem(atPath: path)
            var bytes: UInt64 = 0
            var newest: Date?
            if let enumerator = fm.enumerator(atPath: path) {
                while let item = enumerator.nextObject() as? String {
                    let full = (path as NSString).appendingPathComponent(item)
                    guard let fileAttrs = try? fm.attributesOfItem(atPath: full) else { continue }
                    if let size = fileAttrs[.size] as? NSNumber {
                        bytes += size.uint64Value
                    }
                    if let date = fileAttrs[.modificationDate] as? Date,
                       newest == nil || date > newest! {
                        newest = date
                    }
                }
            }
            infos.append(SnapshotInfo(name: name, bytes: bytes,
                                      modified: newest ?? (attrs?[.modificationDate] as? Date),
                                      fitsHardware: fitsHardware(instance, snapshot: dir.appendingPathComponent(name))))
        }
        return infos.sorted { $0.name < $1.name }
    }

    /// Every snapshot carries the `hardware.ini` it was saved with.
    private static func fitsHardware(_ instance: Instance, snapshot: URL) -> Bool {
        guard let now = try? InstancePreferences.load(instance),
              let saved = try? String(contentsOf: snapshot.appendingPathComponent("hardware.ini"), encoding: .utf8)
        else { return true }
        let cfg = ConfigFile(contents: saved.replacingOccurrences(of: " = ", with: "="))
        return [("hw.cpu.ncore", now.cores), ("hw.ramSize", now.memoryMB), ("hw.lcd.width", now.width),
                ("hw.lcd.height", now.height), ("hw.lcd.density", now.dpi), ("hw.lcd.vsync", now.refreshRate)]
            .allSatisfy { key, value in cfg[key].flatMap(InstancePreferences.megabytes).map { $0 == value } ?? true }
    }

    private static func validName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw NemuError.failed("Name cannot be empty") }
        return name
    }

    @discardableResult
    public static func rename(_ instance: Instance, to raw: String) throws -> Instance {
        let name = try validName(raw)
        // Also in the AVD, so the name survives a lost instance list.
        if var cfg = try? ConfigFile(url: instance.configFile) {
            cfg["avd.ini.displayname"] = name
            try? cfg.write(to: instance.configFile)
        }
        return InstanceStore.shared.update(instance.id) { $0.name = name } ?? instance
    }

    // MARK: - Convenience

    public static func adb(_ instance: Instance) -> Adb? { Adb(serial: instance.serial) }

    public static func refresh(_ instance: Instance) -> Instance {
        var copy = instance
        copy.lastPid = EngineProcess.pid(of: instance) ?? 0
        return copy
    }
}
