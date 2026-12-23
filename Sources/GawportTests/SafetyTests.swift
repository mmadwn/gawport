import Darwin
import Foundation

// Findings E1–E4 of the 2026-12-23 audit, plus the boot monitor race. They go
// through `gawport`, so they can also run against an older build.

func testEngineRequiresToken() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    let booted = box.ctl("boot", "One", "--wait")
    expect(box.engineArguments.contains("-grpc-use-token"),
           "the control port asks for a token: \(box.engineArguments)")
    expect(booted.out.hasSuffix("ready"), "boot --wait follows the launcher to a booted guest: \(booted.out)")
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

/// On a busy Mac the engine killed itself in the middle of saving, and the
/// next boot went on from what it had left.
func testHalfSavedStateIsDropped() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    let snapshots = ".android/avd/gawport_1.avd/snapshots"
    let state = box.file("\(snapshots)/default_boot/ram.bin"), named = box.file("\(snapshots)/mine/ram.bin")
    func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }
    /// Boots and tells whether the engine may go on from a saved state.
    func resumes() -> Bool {
        try? FileManager.default.removeItem(at: box.home.appendingPathComponent("engine-args"))
        box.ctl("boot", "One", "--wait")
        return !box.engineArguments.contains("-no-snapshot-load")
    }
    expect(resumes(), "a first boot takes what is there")
    let patience = try? String(contentsOf: box.home.appendingPathComponent("engine-patience"), encoding: .utf8)
    expect(patience == "120", "the engine gets as long to save as Gawport waits: \(patience ?? "nil")")
    box.ctl("stop", "One")
    expect(exists(state), "a state that was saved is kept")

    box.env = ["GAWPORT_STUB_UNSAVED": "1"]
    expect(resumes(), "and used")
    box.ctl("stop", "One")
    expect(!exists(state) && exists(named), "a state that was not saved to the end goes, and only that")
    box.ctl("stop", "One")
    box.env = [:]
    expect(!resumes(), "the next boot is a cold one")
    let status = box.ctl("status", "One").out
    expect(status.contains("cold boot: the last state was not saved"), "and says why: \(status)")
    box.ctl("stop", "One")
    expect(resumes() && !box.ctl("status", "One").out.contains("cold boot"), "once")
    box.ctl("stop", "One")
}

/// The engine is not on adb yet in its first seconds, and a stop then waited
/// a minute for an answer to a question that had never arrived.
func testStopDuringTheFirstSeconds() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.file("deaf")
    box.ctl("boot", "One")
    let pid = box.enginePid ?? 0, start = Date()
    let stopped = box.ctl("stop", "One").ok, seconds = Int(Date().timeIntervalSince(start))
    expect(stopped && seconds < 20 && kill(pid, 0) != 0, "an engine that adb does not reach stops right away: \(seconds) s")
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
