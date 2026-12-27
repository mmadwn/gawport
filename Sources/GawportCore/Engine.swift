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
            if !excluding.contains(port), portIsFree(port), portIsFree(port + 1000) { return port }
            port += 2
        }
        return 5572
    }

    // MARK: - Create

    public static let playImage = "system-images;android-36.1;google_apis_playstore;arm64-v8a"

    public static let storageSizes = [8, 16, 32, 64, 128]

    /// Creates an AVD: a text file that names it and one that describes it. The
    /// first boot makes the disks, and they only grow as they fill.
    public static func create(name: String, hardware: InstancePreferences = .standard, driver: GraphicsDriver = .automatic,
                              systemImage: String = playImage, storageGB: Int = 16,
                              macOS: Int = GraphicsDriver.thisMacOS) throws -> Instance {
        let name = try validName(name)
        try hardware.validate()
        try driver.validate(onMacOS: macOS)
        guard storageSizes.contains(storageGB) else {
            throw GawportError.failed("Storage is \(storageSizes.map(String.init).joined(separator: ", ")) GB.")
        }
        guard let image = SystemImage(id: systemImage), Sdk.root(with: image) != nil else {
            throw GawportError.failed(tr("The Android image \(systemImage) is not installed."))
        }
        try Room.toCreate(storageGB: storageGB, image: systemImage).check()
        try GawportPaths.ensure()

        // A name that has files on disk is taken, listed or not: they may be
        // the only copy of someone's instance.
        let existing = InstanceStore.shared.all
        let id = String((avdIDsOnDisk().union(existing.compactMap { Int($0.id) }).max() ?? 0) + 1)
        let instance = Instance(
            id: id, name: name, avdName: "gawport_\(id)", port: allocatePort(excluding: Set(existing.map(\.port))),
            cores: hardware.cores, memoryMB: hardware.memoryMB,
            width: hardware.width, height: hardware.height, dpi: hardware.dpi,
            systemImage: systemImage, device: "medium_phone",
            createdAt: Date(), lastPid: 0, graphicsDriver: driver, hasWallpaper: false, hasHome: false
        )
        var config = ConfigFile(contents: """
        avd.ini.encoding=UTF-8
        avd.id=\(instance.avdName)
        avd.name=\(instance.avdName)
        avd.ini.displayname=\(name)
        abi.type=arm64-v8a
        hw.cpu.arch=arm64
        image.sysdir.1=\(image.path)/
        tag.id=\(image.kind)
        PlayStore.enabled=\(image.hasPlayStore ? "yes" : "no")
        disk.dataPartition.size=\(storageGB)G
        vm.heapSize=228M
        hw.device.name=medium_phone
        hw.gpu.enabled=yes
        hw.gpu.mode=host
        hw.keyboard=yes
        hw.dPad=no
        hw.mainKeys=no
        hw.trackBall=no
        hw.lcd.depth=16
        fastboot.forceColdBoot=no
        fastboot.forceFastBoot=yes

        """)
        hardware.write(to: &config)
        try FileManager.default.createDirectory(at: instance.avdDir, withIntermediateDirectories: true)
        try config.write(to: instance.configFile)
        try writeIni(of: instance)
        InstanceStore.shared.add(instance)
        return instance
    }

    /// The file that says where an AVD is. Its `target` has to name the release:
    /// without it the engine runs the guest without the Mac's virtualization.
    static func writeIni(of instance: Instance) throws {
        let release = SystemImage(id: instance.systemImage)?.release ?? "36.1"
        try """
        avd.ini.encoding=UTF-8
        path=\(instance.avdDir.path)
        path.rel=avd/\(instance.avdName).avd
        target=android-\(release)

        """.write(to: instance.avdIni, atomically: true, encoding: .utf8)
    }

    /// Numbers of the `gawport_<n>` AVDs that have files, whether listed or not.
    static func avdIDsOnDisk() -> Set<Int> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: GawportPaths.avdRoot.path)) ?? []
        return Set(files.compactMap { file in
            let url = URL(fileURLWithPath: file)
            guard ["avd", "ini"].contains(url.pathExtension), file.hasPrefix("gawport_") else { return nil }
            return Int(url.deletingPathExtension().lastPathComponent.dropFirst("gawport_".count))
        })
    }

    /// Updates hardware settings for a stopped instance. Changes apply on the
    /// next boot. The quick boot state no longer fits and is dropped; named
    /// snapshots stay, and load again once the same hardware is set.
    @discardableResult
    public static func updateSettings(_ instance: Instance, to wanted: InstancePreferences,
                                      driver: GraphicsDriver? = nil, macOS: Int = GraphicsDriver.thisMacOS) throws -> Instance {
        if EngineProcess.pid(of: instance) != nil {
            throw GawportError.failed(tr("Stop \(instance.name) before changing hardware settings."))
        }
        try wanted.validate()
        try driver?.validate(onMacOS: macOS)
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
        // It has the shape of the old screen.
        if (wanted.width, wanted.height) != (instance.width, instance.height) { LastPicture.forget(instance) }
        return InstanceStore.shared.update(instance.id) { $0 = wanted.applied(to: $0) } ?? instance
    }

    // MARK: - Boot / stop

    /// Without `monitored` the caller has to see to `runBootMonitor`.
    @discardableResult
    public static func boot(_ instance: Instance, headless: Bool = true,
                            cold: Bool = false,
                            snapshot: String? = nil, monitored: Bool = true) throws -> Int32 {
        let engine = try EngineBinary.usable()
        guard EngineProcess.pid(of: instance) == nil else { throw GawportError.alreadyRunning }
        let room = Room.toStart(instance)
        guard room.isEnough else {
            LifecycleStore.shared.fail(instance.avdName, LaunchFailure(room))
            throw GawportError.failed(room.words)
        }

        // The emulator registers with the adb server at launch; without a live
        // server it comes up unreachable (no console port, no adb device).
        if let adb = Sdk.adb { try Shell.run(adb, ["start-server"], timeout: Adb.probeTimeout) }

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
            // Google announced that an engine will ask about usage data before
            // it starts, and nobody would see the question.
            "-no-metrics",
        ]
        let left = stateLeft(by: log(of: instance)), isFresh = left == .lost || left == .off
        if isFresh { dropQuickBoot(instance) }
        // Snapshots are enabled by default: the guest resumes from the last
        // clean shutdown and saves again on the next stop.
        if ProcessInfo.processInfo.environment["GAWPORT_NO_SNAPSHOT"] == "1" {
            args.append("-no-snapshot")
        } else if cold {
            // Boot without restoring, but still save a fresh snapshot on exit.
            args.append("-no-snapshot-load")
        } else if let snapshot, !snapshot.isEmpty {
            // The engine silently cold boots when it cannot load a snapshot.
            guard let info = snapshotInfos(instance).first(where: { $0.name == snapshot }) else {
                throw GawportError.failed(tr("\(instance.name) has no snapshot named \(snapshot)."))
            }
            guard info.fitsHardware else {
                throw GawportError.failed(tr("Snapshot \(snapshot) was saved with other hardware settings. Restore them to use it."))
            }
            args.append(contentsOf: ["-snapshot", snapshot])
        } else if isFresh {
            args.append("-no-snapshot-load")
        }
        if headless { args.append("-no-window") }
        // Both go through the Mac's own permission prompt on first use.
        if instance.usesMacCamera == true { args += ["-camera-back", "webcam0", "-camera-front", "webcam0"] }
        if instance.usesMacMicrophone == true { args.append("-allow-host-audio") }
        // Audio shares the host device through QEMU's CoreAudio backend; the
        // guest goldfish audio device is enabled by hw.audioOutput/Input.
        if ProcessInfo.processInfo.environment["GAWPORT_NO_AUDIO"] == "1" { args.append("-no-audio") }

        var childEnv = ProcessInfo.processInfo.environment
        // The engine looks for the image in the one SDK it is told about.
        let image = SystemImage(id: instance.systemImage)
        guard let sdk = image.flatMap(Sdk.root) else {
            throw SystemImage.isMissing(instance.systemImage)
        }
        childEnv["ANDROID_SDK_ROOT"] = sdk.path
        childEnv["ANDROID_HOME"] = sdk.path
        childEnv["ANDROID_AVD_HOME"] = GawportPaths.avdRoot.path
        // The player shares its frames through this folder, and the engine only
        // takes them from its own, wherever `gawport` was started.
        childEnv["TMPDIR"] = NSTemporaryDirectory()
        // Asked to stop, the engine kills itself after 20 s, saved or not.
        childEnv["ANDROID_EMULATOR_WAIT_TIME_BEFORE_KILL"] = String(stopTimeout)
        childEnv.merge(engine.environment) { mine, _ in mine }
        childEnv.merge(instance.graphicsDriver?.environment() ?? [:]) { $1 }

        try GawportPaths.ensure()
        if portIsOpen(instance.grpcPort) {
            let message = tr("Port \(String(instance.grpcPort)) of this Mac is used by another program")
            LifecycleStore.shared.fail(instance.avdName, .portInUse, message)
            // Or the log would only show the run before, which went well.
            note(message, in: instance)
            throw GawportError.failed(LaunchFailure.portInUse)
        }
        let hasMadeDisk = DataDisk.make(for: instance, by: engine, lastLog: Self.log(of: instance))
        // One log per run, so a failure is explained by its own output.
        let log = instance.logFile
        let previous = log.deletingPathExtension().appendingPathExtension("previous.log")
        try? FileManager.default.removeItem(at: previous)
        try? FileManager.default.moveItem(at: log, to: previous)
        LifecycleStore.shared.begin(instance.avdName, lostState: left == .lost && args.contains("-no-snapshot-load"))
        if hasMadeDisk { DataDisk.note(in: instance) }
        let pid: Int32
        do {
            pid = try spawnDetached(executable: engine.url, arguments: args,
                                    environment: childEnv, log: log)
        } catch {
            LifecycleStore.shared.fail(instance.avdName, .spawn, error.localizedDescription)
            note(error.localizedDescription, in: instance)
            throw error
        }
        LifecycleStore.shared.launched(instance.avdName, pid)
        if monitored { DispatchQueue.global(qos: .utility).async { followBoot(instance, engine: pid) } }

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
        // The threads that the app does this on block every signal, and the engine would inherit that:
        // it did not hear a request to quit, neither from `stop` nor from macOS at logout.
        var none = sigset_t()
        sigemptyset(&none)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGMASK))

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
            throw GawportError.failed(tr("macOS could not start Android Emulator: \(String(cString: strerror(result)))"))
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
        let file = GawportPaths.engineHome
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
            at: instance.avdDir.appendingPathComponent("snapshots/\(quickBoot)"))
    }

    /// What a run did to the state that the next boot goes on from.
    public enum StateLeft {
        case saved, lost, untouched
        /// Android was switched off from inside. The engine saves that too, and nothing wakes what is off.
        case off
    }

    /// Only the log of the run can tell, however it ended. If Android ran, half
    /// a new state or the one from the stop before does not fit the disk any
    /// more. A run that ended before that, or after a moment, changed nothing.
    public static func stateLeft(by log: String) -> StateLeft {
        // What Gawport adds may quote the guest, which could claim anything.
        let own = [stoppedEarly, neverAnswered].map { GuestHelper.mark + $0 }
        let log = log.split(separator: "\n").filter { !$0.hasPrefix(GuestHelper.mark) || own.contains(String($0)) }.joined(separator: "\n")
        if log.contains(neverAnswered) { return .lost }
        // The engine says how long a save took once it is complete, and also after it has refused to save.
        if !refusals.contains(where: log.contains), let saved = log.range(of: "Saving snapshot 'default_boot' took") {
            // Whoever asks an engine to quit, it first says how long it waits for itself, and then it saves. When
            // Android goes off, it saves first. An engine that says nothing of the kind was asked.
            let asked = log.range(of: "Wait for emulator (pid")
            return asked.map { $0.lowerBound > saved.lowerBound } == true ? .off : .saved
        }
        let isBrief = log.contains("Not saving state: emulator ran for just") || log.contains(stoppedEarly)
        return androidRan(log) && !isBrief ? .lost : .untouched
    }

    /// How the engine says that it has saved nothing. An open Vulkan app is the usual reason, a full disk another.
    /// It deletes the state of an earlier stop then, but nothing promises that. A named snapshot that found no room
    /// costs a quick start too, which is better than to go back in time.
    private static let refusals = ["Not saving state", "Failed to save snapshot 'default_boot'", "Unable to save snapshot"]

    /// An engine that is closed says what becomes of its state. One that crashed or was killed says nothing.
    static func endedInOrder(_ log: String) -> Bool {
        ["Saving with gfxstream", "Not saving state", "Saving snapshot 'default_boot' took"].contains { log.contains($0) }
    }

    /// Writes down what can be seen of an instance right now.
    public static func observe(_ instance: Instance, booted: Bool) {
        LifecycleStore.shared.observe(instance.avdName, running: instance.isRunning, grpcOpen: instance.isRunning && grpcReady(instance), booted: booted) {
            endedInOrder(log(of: instance))
        }
    }

    private static func androidRan(_ log: String) -> Bool {
        log.contains("Successfully loaded snapshot") || log.contains("Boot completed in")
    }

    /// Asked to stop in its first second, the engine still loads the state,
    /// quits, and says nothing about it. So Gawport adds this to the log.
    private static let stoppedEarly = "Gawport stopped this run before Android ran"

    /// Loaded again, such a state would hang again. Only Gawport knows that nothing came of it.
    private static let neverAnswered = "Android never answered after its state was loaded, so that state is not used again"

    /// Seconds after which an Android that goes on from a saved state has answered, also on a busy Mac: it
    /// usually takes five.
    private static let resumeTime = 20.0

    private static func log(of instance: Instance) -> String {
        (try? Data(contentsOf: instance.logFile)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Adds something to the log of an instance that is worth knowing when somebody looks for a reason.
    public static func note(_ text: String, in instance: Instance) { GuestHelper.note(text, in: instance.logFile, isFirst: true) }

    /// Seconds an engine gets to stop. Saving gigabytes of the guest's memory
    /// takes a second or two, but far longer on a busy Mac.
    static let stopTimeout = 120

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
            report(tr("stopped"))
        }
        guard let pid = EngineProcess.pid(of: instance) else {
            finish()
            return false
        }

        let life = LifecycleStore.shared.snapshot(instance.avdName), words = log(of: instance)
        LifecycleStore.shared.stopping(instance.avdName)
        let hadRun = androidRan(words)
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
                report(tr("saving snapshot"))
            } else if text.contains("Not saving state") || text.contains("Deleting snapshot") {
                report(tr("snapshot skipped"))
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
        }

        let adb = Adb(serial: instance.serial)
        // Flush the guest filesystem first, so installs survive a kill.
        // A silent adb takes a while to give up, and that is not time that Android had.
        let age = life.launchedAt.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
        let isFlushed = (try? adb?.shell("sync", timeout: Adb.probeTimeout)) != nil
        if !isFlushed, words.contains("Successfully loaded snapshot"), life.engine == pid, life.milestones.bootCompletedAt == nil,
           // Whoever writes down that Android is up may be gone, and the engine has saved it as it ran.
           age > resumeTime, stateLeft(by: log(of: instance)) == .lost, adb?.needsApproval == false {
            GuestHelper.note(neverAnswered, in: instance.logFile)
        }
        var cancelled = false
        if discardState {
            report(tr("discarding state"))
            if shouldCancel?() == true {
                report(tr("delete cancelled"))
                LifecycleStore.shared.bootCompleted(instance.avdName)
                return true
            }
            forceKill()
            dropQuickBoot(instance)
        } else {
            report(tr("flushing disk"))
            if adb?.kill() != true {
                // Until its port opens, the engine may still be making the
                // disks, and it trusts half a disk from then on.
                var tries = 80
                while tries > 0, alive(), !portIsOpen(instance.grpcPort), shouldCancel?() != true {
                    tries -= 1
                    usleep(250_000)
                }
                if alive() { kill(pid, SIGTERM) }
            }
            report(tr("waiting for shutdown"))
            // A graceful stop also writes the quick boot snapshot (RAM + disk
            // metadata), which can take well over 15 s for a 3-4 GB guest.
            var exited = waitForExit(stopTimeout)
            if !exited, shouldCancel?() != true {
                kill(pid, SIGTERM)
                exited = waitForExit(30)
            }
            if !exited {
                cancelled = shouldCancel?() == true
                report(cancelled ? tr("cancelling") : tr("forcing shutdown"))
                forceKill()
            }
            let words = log(of: instance), left = stateLeft(by: words)
            if left == .off || left == .lost && (hadRun || words.contains("Saving with gfxstream")) {
                dropQuickBoot(instance)
            } else if left == .lost {
                GuestHelper.note(stoppedEarly, in: instance.logFile)
            }
        }
        finish()
        return cancelled
    }

    /// Everything that a start needs somebody for until Android is up and looks like it should.
    public static func followBoot(_ instance: Instance, engine: Int32) {
        runBootMonitor(instance, engine: engine)
        let now = LifecycleStore.shared.snapshot(instance.avdName)
        guard now.phase == .ready, now.engine == engine else { return }
        // First of all: somebody may open a game as soon as the device shows.
        OtherGraphics.giveOnce(to: instance)
        let isNew = InstanceStore.shared.get(instance.id)?.isNew == true
        // Before the wallpaper: on a busy Mac people may see the device before both are there.
        if InstanceStore.shared.get(instance.id)?.hasHome == true { GuestHome.keepCurrent(on: instance.id) } else { GuestHome.giveOnce(to: instance.id) }
        Wallpaper.giveOnce(to: instance.id)
        // Android takes the picture, and draws it a moment later. The home screen reads its apps meanwhile.
        if isNew { Thread.sleep(forTimeInterval: 2) }
        LifecycleStore.shared.settled(instance.avdName, by: engine)
    }

    /// Follows one engine until Android is up: gRPC listens, adb answers, the
    /// boot is complete. Blocks. `gawport monitor` and `boot --wait` do it too.
    /// The caller gives the wallpaper afterwards: Android is ready without it.
    public static func runBootMonitor(_ instance: Instance, engine: Int32) {
        let avd = instance.avdName
        var deadline = Date().addingTimeInterval(240)
        var grpcSeen = false, adbSeen = false, asked = false
        while Date() < deadline {
            // Asked by its PID, which was ours a moment ago, and not looked for among all programs.
            guard pidAlive(engine) else {
                // Another watcher saw it up already, so its start has not failed.
                if LifecycleStore.shared.snapshot(avd).milestones.bootCompletedAt != nil { return }
                return LifecycleStore.shared.fail(avd, whyItQuit(instance), by: engine)
            }
            if !grpcSeen, portIsOpen(instance.grpcPort) {
                grpcSeen = true
                LifecycleStore.shared.grpcReady(avd, by: engine)
            }
            if grpcSeen {
                guard let adb = Adb(serial: instance.serial) else {
                    LifecycleStore.shared.fail(avd, .adbUnavailable, tr("adb is not installed."), by: engine)
                    return
                }
                let state = adb.bootState()
                if !adbSeen, state != .silent {
                    adbSeen = true
                    LifecycleStore.shared.adbReady(avd, by: engine)
                }
                if state == .ready {
                    prepareGuest(adb, hasHome: InstanceStore.shared.get(instance.id)?.hasHome == true)
                    LifecycleStore.shared.bootCompleted(avd, by: engine)
                    return
                }
                if !asked, adb.needsApproval {
                    // Up to the user now, so wait longer than for a boot.
                    asked = true
                    deadline = Date().addingTimeInterval(1800)
                    LifecycleStore.shared.fail(avd, .adbUnavailable,
                                               tr("Android asks whether this Mac may control it. Open the device in Gawport and choose Allow."), by: engine)
                }
            }
            Thread.sleep(forTimeInterval: 1)
        }
        if !asked { LifecycleStore.shared.fail(avd, .bootTimeout, tr("Android was not ready after 4 minutes"), by: engine) }
    }

    /// Settings that keep a fresh Android from getting in the way of a player:
    /// the screen stays on, games go full screen without a lesson, and the
    /// keyboard does not open a stylus tutorial over the text field.
    private static func prepareGuest(_ adb: Adb, hasHome: Bool) {
        _ = try? adb.shell("""
        settings put global stay_on_while_plugged_in 7; \
        settings put secure immersive_mode_confirmations confirmed; \
        settings put secure stylus_handwriting_enabled 0
        """, timeout: Adb.probeTimeout)
        if hasHome { _ = try? adb.shell(GuestHome.comeBack, timeout: Adb.probeTimeout) }
    }

    /// Room can go between our look and the engine's, as when several devices start at once.
    private static func whyItQuit(_ instance: Instance) -> LaunchFailure {
        let log = log(of: instance)
        let isFull = ["Not enough space to create userdata partition", "does not have enough disk space to run avd"].contains { log.contains($0) }
        return isFull ? LaunchFailure(Room.toStart(instance, isRefused: true)) : LaunchFailure(kind: .engineExited, message: lastWords(instance))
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
        return words.isEmpty ? tr("it left no output") : words.joined(separator: "\n")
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
            progress?(tr("delete cancelled"))
            return nil
        }
        progress?(tr("moving to Trash"))
        // Without files there is nothing to keep, only an entry to drop.
        let avdTrash = FileManager.default.fileExists(atPath: instance.avdDir.path)
            ? try moveToTrash(instance.avdDir) : nil
        let iniTrash = try? moveToTrash(instance.avdIni)
        try? FileManager.default.removeItem(at: instance.logFile)
        // First, so that nothing is kept for it any more.
        InstanceStore.shared.remove(instance.id)
        LifecycleStore.shared.forget(instance.avdName)
        GuestApps.forget(instance)
        LastPicture.forget(instance)
        progress?(tr("deleted"))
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
        progress?(tr("restoring files"))
        try fm.moveItem(at: record.avdTrash, to: instance.avdDir)
        var restored = instance
        restored.lastPid = 0
        InstanceStore.shared.add(restored)
        if !fm.fileExists(atPath: instance.avdIni.path) {
            if let ini = record.iniTrash { try? fm.moveItem(at: ini, to: instance.avdIni) }
            // The engine knows an AVD by this file, wherever the old one went.
            if !fm.fileExists(atPath: instance.avdIni.path) { try writeIni(of: instance) }
        }
        progress?(tr("restored"))
        return true
    }

    /// Deletes only Gawport-owned entries from the Trash (`gawport_<id>.avd`,
    /// `gawport_<id>.ini`, and Finder's duplicate suffixes); anything else stays.
    @discardableResult
    public static func emptyTrash(progress: ((String) -> Void)? = nil) throws -> Int {
        let fm = FileManager.default
        let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        let items = try fm.contentsOfDirectory(atPath: trash.path)
        let pattern = try NSRegularExpression(pattern: "^gawport_[0-9]+\\.(avd|ini)( \\([0-9]+\\))?$")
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

    /// The state that a device goes on from, and the only snapshot that is Gawport's.
    public static let quickBoot = "default_boot"

    /// The name for a new snapshot.
    public static func validateSnapshotName(_ raw: String) throws -> String {
        let name = try snapshotName(raw)
        // The engine saves its state here at every stop, and a Mac's disk does not tell capitals apart.
        guard name.lowercased() != quickBoot else {
            throw GawportError.failed(tr("Gawport keeps the state of the last stop under the name \(quickBoot). Choose another name."))
        }
        return name
    }

    private static func snapshotName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil else {
            throw GawportError.failed(tr("Snapshot name may only contain letters, digits, dot, dash and underscore"))
        }
        return name
    }

    /// Its console writes the file with the token when it starts.
    private static var noAnswer: String { tr("Android Emulator did not answer. Stop the device, start it again, then try once more.") }

    /// Runs one command through the emulator console and returns its output.
    private static func consoleCommand(_ instance: Instance, _ command: String) throws -> String {
        let tokenURL = GawportPaths.engineHome.appendingPathComponent(".emulator_console_auth_token")
        guard let token = try? String(contentsOf: tokenURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            throw GawportError.failed(noAnswer)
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
        progress?(tr("saving snapshot"))
        let text = try consoleCommand(instance, "avd snapshot save \(name)")
        guard text.contains("OK"), !text.contains("KO") else {
            throw GawportError.failed(text.isEmpty ? noAnswer : text)
        }
        progress?(tr("saved snapshot \(name)"))
    }

    /// Deletes a stored snapshot through the emulator console.
    public static func deleteSnapshot(_ instance: Instance, name raw: String,
                                      progress: ((String) -> Void)? = nil) throws {
        let name = try snapshotName(raw)
        guard Engine.refresh(instance).isRunning else {
            throw GawportError.failed(tr("Start the device first. Its snapshots can only be deleted while it is running."))
        }
        progress?(tr("deleting snapshot"))
        let text = try consoleCommand(instance, "avd snapshot del \(name)")
        guard text.contains("OK"), !text.contains("KO") else {
            throw GawportError.failed(text.isEmpty ? noAnswer : text)
        }
        progress?(tr("deleted snapshot \(name)"))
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
            let sizeLabel = self.sizeLabel + (fitsHardware ? "" : " · " + tr("other hardware"))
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

    static func validName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw GawportError.failed(tr("Name cannot be empty")) }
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
