import Darwin
import Foundation
@testable import GawportCore

// Findings E1–E4 of the 2026-12-23 audit, plus the boot monitor race. They go
// through `gawport`, so they can also run against an older build.

func testEngineRequiresToken() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    let booted = box.ctl("boot", "One", "--wait")
    expect(box.engineArguments.contains("-grpc-use-token"),
           "the control port asks for a token: \(box.engineArguments)")
    expect(box.engineArguments.contains("-no-metrics"), "and the engine has no question about usage data")
    expect(booted.out.hasSuffix("ready"), "boot --wait follows the launcher to a booted guest: \(booted.combined)")
    box.ctl("stop", "One")
}

func testBrokenStoreKeepsDisks() {
    for damage in ["{not json", nil] {
        let box = Sandbox()
        box.addInstance(1, name: "One")
        let disk = box.file(".android/avd/gawport_1.avd/userdata-qemu.img.qcow2", "my saves")
        if let damage {
            try? damage.write(to: box.instances, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: box.instances)
        }
        let state = damage == nil ? "missing" : "damaged"

        let created = box.ctl("create", "Fresh")
        expect(created.ok && created.out.contains("gawport_2"),
               "\(state) list: a new instance takes an unused name: \(created.combined)")
        expect((try? String(contentsOf: disk, encoding: .utf8)) == "my saves",
               "\(state) list: the old disk is untouched")
        expect(box.ctl("list").out.contains("gawport_1\t"), "\(state) list: the old instance is listed again")
        if damage != nil {
            let kept = (try? FileManager.default.contentsOfDirectory(atPath: box.support.path)) ?? []
            expect(kept.contains { $0.hasPrefix("instances.damaged") }, "the damaged list is kept: \(kept)")
        }
    }
}

func testStoredPidIsVerified() {
    let stranger = Process()
    stranger.executableURL = URL(fileURLWithPath: "/bin/sleep")
    stranger.arguments = ["110"]
    guard (try? stranger.run()) != nil else { return expect(false, "sleep starts") }
    defer { stranger.terminate() }
    let box = Sandbox()
    box.addInstance(1, name: "One", lastPid: stranger.processIdentifier)
    expect(box.ctl("list").out.contains("\tstopped\t"), "a recycled PID is not a running instance")
    box.ctl("stop", "One")
    expect(stranger.isRunning, "stop leaves an unrelated process alone")
}

func testNamedSnapshotsSurvive() {
    let box = Sandbox()
    let snapshots = ".android/avd/gawport_1.avd/snapshots"
    func seed() {
        box.file("\(snapshots)/default_boot/ram.bin")
        box.file("\(snapshots)/before-boss/ram.bin")
        box.file("\(snapshots)/before-boss/hardware.ini", "hw.cpu.ncore = 4\nhw.ramSize = 2048\n")
    }
    box.addInstance(1, name: "One")
    seed()
    expect(!box.ctl("snapshots", "One").out.contains("other hardware"), "a snapshot fits its own hardware")
    expect(box.ctl("config", "One", "--ram", "3072").ok, "hardware change applies")
    expect(box.exists("\(snapshots)/before-boss/ram.bin"), "a hardware change keeps named snapshots")
    expect(!box.exists("\(snapshots)/default_boot"), "a hardware change drops the quick boot state")
    expect(box.ctl("snapshots", "One").out.contains("before-boss — 0 MB · other hardware"),
           "the kept snapshot is marked as not fitting")
    expect(!box.ctl("boot", "One", "--snapshot", "before-boss").ok, "it cannot be booted by accident")
    expect(!box.ctl("boot", "One", "--snapshot", "typo").ok, "an unknown snapshot is refused")

    seed()
    box.ctl("boot", "One")
    box.ctl("delete", "One")
    let trash = (try? FileManager.default.contentsOfDirectory(
        atPath: box.home.appendingPathComponent(".Trash").path)) ?? []
    expect(trash.contains("gawport_1.avd")
           && box.exists(".Trash/gawport_1.avd/snapshots/before-boss/ram.bin"),
           "deleting a running instance keeps its named snapshots restorable: \(trash)")
}

/// An instance with a saved state and a named snapshot, for the tests below.
private struct Saved {
    let box = Sandbox()
    let snapshots = ".android/avd/gawport_1.avd/snapshots"

    init() {
        box.addInstance(1, name: "One")
        save()
        box.file("\(snapshots)/mine/ram.bin")
    }

    func save() { box.file("\(snapshots)/default_boot/ram.bin") }
    var hasState: Bool { box.exists("\(snapshots)/default_boot/ram.bin") }
    var hasNamed: Bool { box.exists("\(snapshots)/mine/ram.bin") }
    var saysWhy: Bool { box.ctl("status", "One").out.contains("started fresh: the last state was not saved") }

    /// Boots and tells whether the engine may go on from a saved state.
    func resumes() -> Bool {
        try? FileManager.default.removeItem(at: box.home.appendingPathComponent("engine-args"))
        box.ctl("boot", "One", "--wait")
        return !box.engineArguments.contains("-no-snapshot-load")
    }

    /// The engine ends without Gawport: as at a logout, or in a crash.
    func end(_ signal: Int32) {
        guard let pid = box.enginePid else { return }
        kill(pid, signal)
        for _ in 0..<100 where kill(pid, 0) == 0 { usleep(50_000) }
    }

    /// As if it had been started this long ago, or only as if the Mac's clock had been set.
    func age(_ seconds: TimeInterval, onlyByTheClock: Bool = false) {
        let file = box.support.appendingPathComponent("lifecycle/gawport_1.json")
        guard let was = try? String(contentsOf: file, encoding: .utf8) else { return }
        let start = ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -seconds))
        var now = was.replacingOccurrences(of: #""spawnedAt" : "[^"]*""#, with: #""spawnedAt" : "\#(start)""#, options: .regularExpression)
        if !onlyByTheClock { now = now.replacingOccurrences(of: #""launchedAt" : [0-9.]+"#, with: #""launchedAt" : \#(ProcessInfo.processInfo.systemUptime - seconds)"#, options: .regularExpression) }
        try? now.write(to: file, atomically: true, encoding: .utf8)
    }

    func log(_ text: String) {
        guard let file = try? FileHandle(forWritingTo: box.home.appendingPathComponent("Library/Logs/Gawport/gawport_1.log")) else { return }
        _ = try? file.seekToEnd()
        file.write(Data((text + "\n").utf8))
    }
}

/// On a busy Mac the engine killed itself in the middle of saving, and the
/// next boot went on from what it had left.
func testHalfSavedStateIsDropped() {
    let one = Saved(), box = one.box
    expect(one.resumes(), "a first boot takes what is there")
    let patience = try? String(contentsOf: box.home.appendingPathComponent("engine-patience"), encoding: .utf8)
    expect(patience == "120", "the engine gets as long to save as Gawport waits: \(patience ?? "nil")")
    box.ctl("stop", "One")
    expect(one.hasState, "a state that was saved is kept")

    box.env = ["GAWPORT_STUB_UNSAVED": "1"]
    expect(one.resumes(), "and used")
    box.ctl("stop", "One")
    expect(!one.hasState && one.hasNamed, "a state that was not saved to the end goes, and only that")
    box.ctl("stop", "One")
    box.env = [:]
    expect(!one.resumes(), "the next boot is a cold one")
    expect(one.saysWhy, "and says why: \(box.ctl("status", "One").out)")

    // This one saves, but nobody waits for it: the app has quit.
    one.save()
    one.end(SIGTERM)
    expect(one.resumes() && one.hasState && !one.saysWhy, "a state that was saved unseen is used again")
    box.ctl("stop", "One")
}

/// A stop followed by a start within a second: the watcher of the first engine found it gone, and the
/// new start stood there as failed until Android was up.
func testAWatcherBelongsToItsStart() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.file("booting")
    box.ctl("boot", "One")
    _ = box.engineArguments
    box.ctl("stop", "One")
    // Time for its watcher to look again.
    sleep(2)
    let status = box.ctl("status", "One").out
    expect(status.contains("phase:   stopped"), "a start that somebody stopped has not failed: \(status)")

    let store = LifecycleStore.shared, avd = "gawport_watched"
    let device = Instance(id: "watched", name: "Watched", avdName: avd, port: 5690, cores: 2, memoryMB: 2048, width: 720, height: 1600, dpi: 320,
                          systemImage: "", device: "", createdAt: Date(), lastPid: 0)
    let gone = Process()
    gone.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    try? gone.run()
    gone.waitUntilExit()
    let old = gone.processIdentifier
    store.begin(avd)
    Engine.runBootMonitor(device, engine: old)
    expect(store.snapshot(avd).phase == .spawning, "the old watcher leaves a start alone that has no engine yet")
    store.launched(avd, getpid())
    Engine.runBootMonitor(device, engine: old)
    store.grpcReady(avd, by: old)
    expect(store.snapshot(avd).phase == .spawning && store.snapshot(avd).milestones.grpcReadyAt == nil, "and one that has")
    store.begin(avd)
    store.launched(avd, old)
    store.observe(avd, running: false, grpcOpen: false, booted: false)
    expect(store.snapshot(avd).phase == .failed && store.snapshot(avd).failure?.kind == .engineExited, "an engine that is gone before Android is up has failed, for whoever looks first")
    store.fail(avd, .engineExited, "dyld: Library not loaded", by: old)
    expect(store.snapshot(avd).failure?.message == "dyld: Library not loaded", "and its watcher still says why")
    store.begin(avd)
    store.launched(avd, getpid())
    store.observe(avd, running: false, grpcOpen: false, booted: false)
    expect(store.snapshot(avd).phase == .spawning, "one that runs, and is not in the list yet, has not")
    store.begin(avd)
    store.launched(avd, getpid())
    store.stopping(avd)
    store.observe(avd, running: false, grpcOpen: false, booted: false)
    store.fail(avd, .engineExited, "", by: getpid())
    expect(store.snapshot(avd).phase == .stopped, "one that somebody stops has not, whether or not they wait for it")
    store.begin(avd)
    store.launched(avd, getpid())
    store.bootCompleted(avd, by: getpid())
    store.observe(avd, running: false, grpcOpen: false, booted: false)
    expect(store.snapshot(avd).phase == .stopped, "nor has one that was up, and said goodbye")
    store.begin(avd)
    store.launched(avd, old)
    store.bootCompleted(avd, by: old)
    store.observe(avd, running: false, grpcOpen: false, booted: false) { false }
    expect(store.snapshot(avd).failure?.kind == .died, "one that did not has ended unexpectedly: \(store.snapshot(avd).phase)")
    store.begin(avd)
    store.observe(avd, running: false, grpcOpen: false, booted: false)
    expect(store.snapshot(avd).phase == .spawning, "but not before it was there")
    store.launched(avd, old)
    Engine.runBootMonitor(device, engine: old)
    expect(store.snapshot(avd).failure?.kind == .engineExited, "its own engine that quits is a failure")
    store.stopping(avd)
    store.bootCompleted(avd, by: old)
    expect(store.snapshot(avd).phase == .stopping, "an Android that comes up while it is stopped is not ready")
    store.observe(avd, running: true, grpcOpen: true, booted: true)
    expect(store.snapshot(avd).phase == .stopping, "nor is one that still answers until its engine is gone")
    store.forget(avd)
}

/// Such a snapshot, saved in the middle of a game, looked like the state of a complete stop.
func testGawportsOwnSnapshotNameIsRefused() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    for name in ["default_boot", " Default_Boot "] {
        let refused = box.ctl("snapshot-save", "One", name)
        expect(!refused.ok && refused.combined.contains("Choose another name"), "“\(name)” is refused: \(refused.combined)")
        expect((try? Engine.validateSnapshotName(name)) == nil, "in the app's form too")
    }
    expect((try? Engine.validateSnapshotName(" before-boss ")) == "before-boss", "any other name will do")
}

/// The engine had saved by itself, and a stop came just after that.
func testStopAfterTheSave() {
    let one = Saved()
    one.box.env = ["GAWPORT_STUB_UNSAVED": "1"]
    _ = one.resumes()
    one.log("INFO         | Saving snapshot 'default_boot' took 1829 ms")
    one.box.ctl("stop", "One")
    expect(one.hasState, "a complete state is kept, whoever asked for it")
}

/// With a Vulkan app open the engine saves nothing, and still says how long the save took. Nobody was told why the next
/// start was slow, and only the engine saw to it that an older state was not loaded. Here it does not.
func testAnOlderStateIsNotLoaded() {
    let one = Saved()
    expect(one.resumes(), "a state that was saved is used")
    one.box.ctl("stop", "One")
    one.box.env = ["GAWPORT_STUB_REFUSES": "1"]
    _ = one.resumes()
    one.box.ctl("stop", "One")
    expect(!one.hasState && one.hasNamed, "an older one goes when the engine refuses to save, and only that")
    one.box.env = [:]
    expect(!one.resumes() && one.saysWhy, "the next start is fresh, and says why")
    one.box.ctl("stop", "One")
}

/// The engine can also end without a stop: a logout, a crash, a power cut. What
/// counts then is its log, here in lines of Android Emulator 37.3.10.
func testStateOfADeadRun() {
    let started = """
    INFO         | Android emulator version 37.3.10.0 (build_id 16970787) (CL:N/A)
    INFO         | Monitoring duration of emulator setup.
    INFO         | Started GRPC server at 127.0.0.1:6602, security: Local, auth: +token

    """
    let loaded = started + """
    INFO         | Loading snapshot 'default_boot'...
    INFO         | Successfully loaded snapshot 'default_boot' using 889 ms

    """
    let cold = started + "WARNING      | Failed to load snapshot 'default_boot'\n"
    let saving = loaded + "INFO         | Wait for emulator (pid 1) 120 seconds to shutdown gracefully before kill\nINFO         | Saving with gfxstream=1\n"
    let runs: [(String, String?, Bool)] = [
        ("died after loading", loaded, false), ("died after a cold boot", cold + "INFO         | Boot completed in 29414 ms", false),
        ("died while saving", saving, false), ("saved to the end", saving + "INFO         | Saving snapshot 'default_boot' took 1829 ms", true),
        ("refused to save with a Vulkan app open", loaded + refused, false), ("refused after a cold boot", cold + "INFO         | Boot completed in 29414 ms\n" + refused, false),
        ("found no room for it", loaded + "ERROR        | Unable to save snapshot: Not enough disk space. Please free up some space and try again.\nINFO         | Saving snapshot 'default_boot' took 3 ms", false),
        ("refused before Android was up", cold + "WARNING      | Not saving state: emulator hasn't finished booting.\nINFO         | Saving snapshot 'default_boot' took 1 ms", true),
        ("failed before the guest ran", "INFO         | Android emulator version 37.3.10.0\ndyld: Library not loaded: @rpath/libfoo.dylib", true),
        ("was stopped while starting", cold + "WARNING      | Not saving state: emulator hasn't finished booting.", true),
        ("was stopped after a moment", loaded + "WARNING      | Not saving state: emulator ran for just 700 ms (<1500 ms)", true),
        ("left no log", nil, true)]
    for (run, log, isKept) in runs {
        let one = Saved()
        if let log { one.box.file("Library/Logs/Gawport/gawport_1.log", log) }
        one.box.ctl("boot", "One")
        expect(one.box.engineArguments.contains("-no-snapshot-load") != isKept && one.hasState == isKept,
               "\(run): the saved state is \(isKept ? "used" : "dropped")")
        expect(one.saysWhy != isKept && one.hasNamed, "\(run): the status says \(isKept ? "nothing" : "why"), and a named snapshot stays")
        one.box.ctl("stop", "One")
    }
}

/// Lines of Android Emulator 37.3.10 on its way out.
private let refused = "WARNING      | Not saving state: current state does not support snapshotting. Reason: UNSUPPORTED_VK_APP\n"
    + "INFO         | Deleting snapshot default_boot\nINFO         | Saving snapshot 'default_boot' took 1710 ms\n"
private let asked = "INFO         | Wait for emulator (pid 48066) 120 seconds to shutdown gracefully before kill;you can set environment variable "
    + "ANDROID_EMULATOR_WAIT_TIME_BEFORE_KILL(in seconds) to change the default value (20 seconds)\n\n"
private let saved = "INFO         | Saving with gfxstream=1\nINFO         | Saving snapshot 'default_boot' took 9907 ms\n"

/// Switched off from its own menu, Android was saved as well, and the next start waited four minutes for it.
func testWhatIsOffIsNotWoken() {
    let ran = "INFO         | Successfully loaded snapshot 'default_boot' using 1697 ms\n", gone = "INFO         | removeAll\n"
    expect(Engine.stateLeft(by: ran + saved + asked + gone) == .off, "an engine that saves before anybody asks it to quit saves an Android that is off")
    expect(Engine.stateLeft(by: ran + asked + saved + gone) == .saved, "one that is asked first saves a state to go on from")
    expect(Engine.stateLeft(by: ran + saved + gone) == .saved, "and so does one that does not say")
    for (log, isKept) in [(ran + saved + asked + gone, false), (ran + asked + saved + gone, true)] {
        let one = Saved()
        one.box.file("Library/Logs/Gawport/gawport_1.log", log)
        expect(one.resumes() == isKept && one.hasState == isKept && one.hasNamed, "before a start, the state of an Android that is \(isKept ? "on stays" : "off goes"), and only that")
        expect(!one.saysWhy, "nothing was lost, so nothing is said")
        one.box.ctl("stop", "One")
    }
    // Stop, clicked while Android was on its way.
    let one = Saved()
    one.box.env = ["GAWPORT_STUB_UNSAVED": "1"]
    _ = one.resumes()
    one.log(saved + asked)
    one.box.ctl("stop", "One")
    expect(!one.hasState && one.hasNamed, "nor does a stop keep it")
}

/// Whatever else is wrong with a saved state: Stop saved it again, and the next start hung again.
func testAStateThatHangsIsNotSavedAgain() {
    let loaded = "INFO         | Successfully loaded snapshot 'default_boot' using 1697 ms"
    /// Starts from the saved state, and stops after this long.
    func isKept(after seconds: TimeInterval, _ silence: String?, isReady: Bool = false, onlyByTheClock: Bool = false, _ words: String = "") -> Bool {
        let one = Saved()
        let booting = isReady ? nil : one.box.file("booting")
        one.box.ctl("boot", "One")
        _ = one.box.engineArguments
        if isReady { wait { one.box.ctl("status", "One").out.contains("phase:   ready") } }
        silence.map { _ = one.box.file($0) }
        one.log(loaded + words)
        one.age(seconds, onlyByTheClock: onlyByTheClock)
        one.box.ctl("stop", "One")
        expect(one.hasNamed, "a snapshot with a name stays")
        for file in [booting, silence.map { one.box.home.appendingPathComponent($0) }] { file.map { try? FileManager.default.removeItem(at: $0) } }
        let isKept = one.hasState
        expect(one.resumes() == isKept && one.saysWhy != isKept, "the next start is \(isKept ? "from it" : "fresh, and says why")")
        one.box.ctl("stop", "One")
        return isKept
    }
    expect(!isKept(after: 60, "offline"), "a state that Android did not answer from is not saved again")
    expect(isKept(after: 3, "offline"), "but a start that has only begun may still be fine")
    expect(isKept(after: 8, "hung"), "also when adb takes long to say nothing")
    expect(isKept(after: 60, "offline", onlyByTheClock: true), "or somebody set the clock")
    expect(isKept(after: 60, "offline", "\n" + saved), "nobody wrote down that Android was up, but the engine has just saved it")
    expect(isKept(after: 60, "unapproved"), "so is one that waits for a yes on its screen")
    expect(isKept(after: 60, "offline", isReady: true), "and one that was up, whatever became of adb")
}

/// What Gawport adds to a log may quote the guest, and a hostile one could claim a complete save.
func testTheGuestCannotFakeASave() {
    let ran = "INFO         | Boot completed in 29414 ms\n", claim = "Saving snapshot 'default_boot' took 5 ms"
    expect(Engine.stateLeft(by: ran + "INFO         | \(claim)") == .saved, "the engine's own word counts")
    expect(Engine.stateLeft(by: ran + "Gawport      | the wallpaper was not set: \(claim)") == .lost, "a quoted one does not")
    expect(Engine.stateLeft(by: ran + "Gawport      | Gawport stopped this run before Android ran") == .untouched, "what Gawport knows itself does")
}

/// Boot, clicked by mistake, then Stop: the engine is not on adb yet. The state
/// of the stop before went, and a device that starts for the first time could
/// be left with half a disk.
func testStopDuringTheFirstSeconds() {
    let one = Saved(), box = one.box, deaf = box.file("deaf")
    box.env = ["GAWPORT_STUB_STARTING": "1"]
    box.ctl("boot", "One")
    let pid = box.enginePid ?? 0, start = Date()
    let stopped = box.ctl("stop", "One").ok, seconds = Int(Date().timeIntervalSince(start))
    expect(stopped && seconds < 20 && kill(pid, 0) != 0, "an engine that adb does not reach stops right away: \(seconds) s")
    expect(box.exists("engine-disks"), "but not in the middle of making its disks")
    expect(one.hasState, "a state that nobody touched stays")
    box.env = [:]
    try? FileManager.default.removeItem(at: deaf)
    expect(one.resumes(), "and is used")
    box.ctl("stop", "One")
}

/// The answer of `adb emu kill` decides what comes next, so it has a limit.
func testStuckAdbDoesNotHoldUpAStop() {
    let one = Saved()
    _ = one.resumes()
    one.box.file("stuck")
    let start = Date(), stopped = one.box.ctl("stop", "One").ok, seconds = Int(Date().timeIntervalSince(start))
    expect(stopped && seconds < 40 && one.hasState, "the engine is asked directly after a while: \(seconds) s")
}

func testStoreKeepsOtherWriters() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    // A slow stop holds its copy of the list while another process adds to it.
    box.ctl("boot", "One")
    let stop = Thread { box.ctl("stop", "One") }
    stop.start()
    box.ctl("create", "Two")
    while !stop.isFinished { usleep(50_000) }
    let list = box.ctl("list").out
    expect(list.contains("One") && list.contains("Two"), "both writers' instances survive: \(list)")
}

/// Two homes can both have a `gawport_1`: the owner's, and a test's.
func testOtherHomesAreLeftAlone() {
    let mine = Sandbox(), other = Sandbox()
    other.addInstance(1, name: "Theirs", port: 5650)
    mine.addInstance(1, name: "Mine")
    other.ctl("boot", "Theirs")
    guard let pid = other.enginePid else { return expect(false, "the other engine starts") }
    expect(mine.ctl("list").out.contains("\tstopped\t"), "someone else's gawport_1 is not mine")
    mine.ctl("stop", "Mine")
    mine.ctl("delete", "Mine")
    expect(kill(pid, 0) == 0, "stopping and deleting mine leaves theirs running")
    expect(other.ctl("list").out.contains("\trunning\t"), "and they still see it")
    other.ctl("stop", "Theirs")
}

/// Lists written by 0.2.0 drafts could hold the first instance twice.
func testRepeatedEntriesAreDropped() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.addInstance(1, name: "One")
    expect(box.ctl("list").out.split(separator: "\n").count == 1, "an entry counts once")
}
