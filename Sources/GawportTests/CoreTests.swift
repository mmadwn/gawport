import Foundation
import GawportCore
import GawportInput

func testConfigFile() {
    var cfg = ConfigFile(contents: "a=1\nb=2\n")
    cfg["b"] = "20"
    expect(cfg.text() == "a=1\nb=20\n", "set existing key keeps position")

    cfg["c"] = "3"
    expect(cfg.text() == "a=1\nb=20\nc=3\n", "new key inserts before trailing newline")

    var noTail = ConfigFile(contents: "a=1")
    noTail["b"] = "2"
    expect(noTail.text() == "a=1\nb=2", "new key appends without trailing newline")

    expect(ConfigFile(contents: "a=1\na=2\n")["a"] == "1", "first duplicate wins")

    var removed = ConfigFile(contents: "a=1\nb=2\nc=3\n")
    removed.remove { $0.hasPrefix("b=") }
    expect(removed.text() == "a=1\nc=3\n", "remove drops matching lines")

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("gawport-test-\(UUID().uuidString).ini")
    defer { try? FileManager.default.removeItem(at: url) }
    var round = ConfigFile(contents: "hw.lcd.width=720\n")
    round["hw.lcd.height"] = "1600"
    try? round.write(to: url)
    let loaded = (try? ConfigFile(url: url)) ?? ConfigFile(contents: "")
    expect(loaded["hw.lcd.width"] == "720" && loaded["hw.lcd.height"] == "1600",
           "write/read round trip")
}

func testPreferences() {
    let ok = try? InstancePreferences(cores: 16, memoryMB: 16384, width: 4096, height: 4096, dpi: 640)
    expect(ok != nil, "bounds are inclusive")

    expect((try? InstancePreferences(cores: 0, memoryMB: 4096, width: 720, height: 1600, dpi: 320)) == nil,
           "zero cores rejected")
    expect((try? InstancePreferences(cores: 3, memoryMB: 512, width: 720, height: 1600, dpi: 320)) == nil,
           "low memory rejected")
    expect((try? InstancePreferences(cores: 3, memoryMB: 4096, width: 200, height: 1600, dpi: 320)) == nil,
           "narrow width rejected")
    expect((try? InstancePreferences(cores: 3, memoryMB: 4096, width: 720, height: 5000, dpi: 320)) == nil,
           "tall height rejected")
    expect((try? InstancePreferences(cores: 3, memoryMB: 4096, width: 720, height: 1600, dpi: 100)) == nil,
           "low dpi rejected")

    var cfg = ConfigFile(contents: "hw.gpu.enabled=yes\n")
    if let prefs = try? InstancePreferences(cores: 6, memoryMB: 8192,
                                            width: 1080, height: 1920, dpi: 440) {
        prefs.write(to: &cfg)
    } else {
        expect(false, "valid preferences construct")
    }
    expect(cfg["hw.cpu.ncore"] == "6" && cfg["hw.ramSize"] == "8192", "prefs write cpu and memory")
    expect(cfg["hw.lcd.width"] == "1080" && cfg["hw.lcd.height"] == "1920"
           && cfg["hw.lcd.density"] == "440", "prefs write display")
    expect(cfg["hw.gpu.enabled"] == "yes", "prefs write keeps other keys")
}

/// Finding M8: a field that was not a number kept its old value without a word.
func testHardwareDraft() {
    func refusal(_ change: (inout HardwareDraft) -> Void) -> String {
        var draft = HardwareDraft(.standard)
        change(&draft)
        do { _ = try draft.parsed(); return "" } catch { return error.localizedDescription }
    }
    expect((try? HardwareDraft(.standard).parsed()) == .standard, "a draft reads back as it was")
    expect(refusal { $0.cores = "four" }.contains("CPU cores"), "a word is refused by field")
    expect(refusal { $0.memoryMB = "" }.contains("Memory"), "an empty field is refused")
    expect(refusal { $0.cores = "99" }.contains("between 1 and 16"), "an out of range value says the range")
    var draft = HardwareDraft(.standard)
    draft.preset = ResolutionPreset.named("1080p-land")
    let filled = try? draft.parsed()
    expect(filled?.width == 1920 && filled?.height == 1080 && filled?.dpi == 440, "a preset fills the display")
    draft.apply(.economy)
    expect(draft.has(.economy) && draft.width == "1920", "a profile leaves the screen alone")
    draft.show(DeviceModel.all[0])
    expect(draft.shows(DeviceModel.all[0]) && draft.has(.economy), "and a screen leaves the profile alone")
    draft.width = "1921"
    expect(draft.preset == nil, "other numbers are custom")
}

func testRefreshRate() {
    var cfg = ConfigFile(contents: "")
    let fast = try? InstancePreferences(cores: 4, memoryMB: 4096, width: 720, height: 1600, dpi: 320, refreshRate: 120)
    fast?.write(to: &cfg)
    expect(cfg["hw.lcd.vsync"] == "120", "the refresh rate reaches the engine")
    expect((try? InstancePreferences(cores: 4, memoryMB: 4096, width: 720, height: 1600, dpi: 320, refreshRate: 75)) == nil,
           "an unsupported rate is rejected")
    expect(Adb.displayState(from: "Physical size: 720x1600\nOverride size: 1600x720\n  Display{#0 state=ON size=1600x720 ROTATION_90}")
        .map { $0.size == PixelSize(1600, 720) && $0.rotation == 1 } == true, "size override and rotation are read")
}

func testSettingsRequest() {
    guard let base = try? InstancePreferences(cores: 4, memoryMB: 4096,
                                              width: 720, height: 1600, dpi: 320) else {
        expect(false, "base preferences construct")
        return
    }

    let preset = ResolutionPreset.named("1080p")
    let plain = SettingsRequest(preset: preset)
    if let (prefs, conflicts) = try? plain.resolve(over: base) {
        expect(prefs.width == 1080 && prefs.height == 1920 && prefs.dpi == 440,
               "preset fills display fields")
        expect(prefs.cores == 4 && prefs.memoryMB == 4096, "preset keeps other fields")
        expect(conflicts.isEmpty, "preset alone has no conflicts")
    } else {
        expect(false, "preset request resolves")
    }

    let override = SettingsRequest(explicit: PreferencesPatch(width: 1280), preset: preset)
    if let (prefs, conflicts) = try? override.resolve(over: base) {
        expect(prefs.width == 1280, "explicit width beats the preset")
        expect(prefs.height == 1920 && prefs.dpi == 440, "other preset fields still apply")
        expect(conflicts == [SettingsConflict(field: .width, explicit: 1280, preset: 1080)],
               "width conflict is reported")
    } else {
        expect(false, "override request resolves")
    }

    let cores = SettingsRequest(explicit: PreferencesPatch(cores: 8, memoryMB: 8192), preset: preset)
    if let (prefs, conflicts) = try? cores.resolve(over: base) {
        expect(prefs.cores == 8 && prefs.memoryMB == 8192, "explicit hardware applies")
        expect(conflicts.isEmpty, "disjoint fields do not conflict")
    } else {
        expect(false, "mixed request resolves")
    }

    let bad = SettingsRequest(explicit: PreferencesPatch(width: 10))
    expect((try? bad.resolve(over: base)) == nil, "invalid explicit value is rejected")
}

func testInstanceListModel() {
    func inst(_ id: String, _ name: String, created: TimeInterval = 0) -> Instance {
        Instance(id: id, name: name, avdName: "avd_\(id)", port: 5554,
                 cores: 4, memoryMB: 4096, width: 720, height: 1600, dpi: 320,
                 systemImage: "img", device: "phone",
                 createdAt: Date(timeIntervalSince1970: created), lastPid: 0)
    }
    var list = [inst("1", "One"), inst("2", "Two")]
    let model = InstanceListModel(provider: { list })
    var changes = 0
    model.onChange = { changes += 1 }

    model.reload()
    expect(model.selectedID == "1" && changes == 1, "reload selects the first instance")
    expect(model.rows.map(\.name) == ["One", "Two"], "rows mirror the list order")
    expect(model.rows[0].meta == "720×1600 · 4c · 4096 MB", "row meta comes from the instance")

    model.select("2")
    expect(model.selectedID == "2" && changes == 2, "select moves the shared selection")
    model.select("2")
    expect(changes == 2, "selecting the same id does not notify")
    expect(model.isSelected("2") && !model.isSelected("1"),
           "a result for the previous selection is not current")

    model.reload()
    expect(model.selectedID == "2", "reload keeps a valid selection")

    list = [inst("1", "One")]
    model.reload()
    expect(model.selectedID == "1", "reload falls back when the selection disappears")

    list = []
    model.reload()
    expect(model.selectedID == nil && model.selected == nil, "reload clears selection when empty")
    expect(!model.isSelected("1"), "a result for a removed instance is not current")

    model.select("missing")
    expect(model.selectedID == "missing" && model.selected == nil, "missing selection resolves to nil")
}

func testPresets() {
    expect(ResolutionPreset.named("720p")?.name == "720p", "exact preset name")
    expect(ResolutionPreset.named("720P")?.name == "720p", "case-insensitive name")
    expect(ResolutionPreset.named("1080p-land")?.name == "1080p-land", "landscape name")
    expect(ResolutionPreset.named("1080p (1080x1920 @ 440)")?.name == "1080p", "label match")
    expect(ResolutionPreset.named("nope") == nil, "unknown preset is nil")

    let names = ResolutionPreset.all.map(\.name)
    expect(Set(names).count == names.count, "preset names unique")
    for preset in ResolutionPreset.all {
        expect(preset.width > 0 && preset.height > 0 && preset.dpi > 0,
               "positive dimensions: \(preset.name)")
        if preset.name.contains("-land") {
            expect(preset.width > preset.height, "landscape orientation: \(preset.name)")
        } else {
            expect(preset.width < preset.height, "portrait orientation: \(preset.name)")
        }
    }
}

func testSnapshotInfo() {
    expect(Engine.SnapshotInfo(name: "a", bytes: 0, modified: nil).sizeLabel == "0 MB",
           "zero size")
    expect(Engine.SnapshotInfo(name: "a", bytes: 500_000_000, modified: nil).sizeLabel == "500 MB",
           "MB formatting")
    expect(Engine.SnapshotInfo(name: "a", bytes: 1_500_000_000, modified: nil).sizeLabel == "1.5 GB",
           "GB formatting")
    expect(Engine.SnapshotInfo(name: "default", bytes: 2_000_000, modified: nil).label
           == "default — 2 MB", "label without date")
}

func testAdbParsing() {
    let out = "package:com.z\r\npackage:com.a\n\n package:com.b \n"
    expect(Adb.packageNames(from: out) == ["com.a", "com.b", "com.z"],
           "pm output: CRLF, blanks, whitespace, sorted")
    expect(Adb.packageNames(from: "\n\n").isEmpty, "empty pm output")
}

func testShell() {
    let sh = URL(fileURLWithPath: "/bin/sh")
    func run(_ script: String, timeout: TimeInterval? = nil) throws -> CommandResult {
        try Shell.run(sh, ["-c", script], timeout: timeout)
    }
    func timesOut(_ script: String) -> Bool {
        do {
            _ = try run(script, timeout: 0.3)
            return false
        } catch GawportError.timedOut {
            return true
        } catch {
            return false
        }
    }

    let failed = try? run("echo out; echo no >&2; exit 3")
    expect(failed?.status == 3 && failed?.ok == false, "exit status is reported")
    expect(failed?.out == "out" && failed?.err == "no", "streams stay separate")
    let echoed = try? Shell.run(URL(fileURLWithPath: "/bin/cat"), [], input: "no\n")
    expect(echoed?.out == "no", "input reaches the command")
    expect((try? run("sleep 1; echo done"))?.out == "done", "no limit unless one is given")

    let fill = "head -c 300000 /dev/zero | tr '\\0' a"
    let big = try? run("\(fill); \(fill) >&2", timeout: 20)
    expect(big?.out.count == 300_000 && big?.err.count == 300_000,
           "output larger than the pipe buffer is complete")
    expect((try? Shell.data(sh, ["-c", "\(fill) >&2; printf png"], timeout: 20)) == Data("png".utf8),
           "data survives a large error stream")

    let started = Date()
    expect(timesOut("exec sleep 5"), "a silent command stops at the limit")
    expect(timesOut("exec yes"), "endless output stops at the limit")
    expect(timesOut("sleep 5 & exit 0"), "a child holding the pipe does not outlast the limit")
    expect(Date().timeIntervalSince(started) < 4, "the limit is enforced promptly")

    let pidFile = FileManager.default.temporaryDirectory
        .appendingPathComponent("gawport-pid-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: pidFile) }
    expect(timesOut("echo $$ > '\(pidFile.path)'; exec sleep 5"), "the pid probe times out")
    let pid = (try? String(contentsOf: pidFile, encoding: .utf8))
        .flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
    Thread.sleep(forTimeInterval: 0.2)
    expect(pid > 0 && kill(pid, 0) != 0, "a timed-out command is killed")
}

func testEngineProcess() {
    let box = Sandbox()
    let name = "gawport_\(UUID().uuidString)"
    let engine = Process()
    engine.executableURL = box.sdk.appendingPathComponent("emulator/emulator")
    engine.arguments = ["-avd", "\(name)2", "-port", "5600"]
    engine.environment = ["HOME": box.home.path, "ANDROID_AVD_HOME": GawportPaths.avdRoot.path]
    guard (try? engine.run()) != nil else { return expect(false, "the stand-in engine starts") }
    defer {
        engine.terminate()
        engine.waitUntilExit()
    }
    expect(EngineProcess.find("\(name)2") == engine.processIdentifier, "a running engine is found")
    expect(EngineProcess.find(name) == nil, "an instance does not match a longer name")
}

func testDelete() {
    let fm = FileManager.default, store = InstanceStore.shared
    func instance(_ id: String, withFiles: Bool = true) -> Instance {
        let avd = "gawport_test-\(UUID().uuidString)"
        let inst = Instance(id: id, name: avd, avdName: avd, port: 5690,
                            cores: 4, memoryMB: 4096, width: 720, height: 1600, dpi: 320,
                            systemImage: "img", device: "phone",
                            createdAt: Date(timeIntervalSince1970: 0), lastPid: 0)
        if withFiles {
            try? fm.createDirectory(at: inst.avdDir, withIntermediateDirectories: true)
            try? Data().write(to: inst.avdIni)
        }
        store.add(inst)
        return inst
    }
    func fails(_ body: () throws -> Void) -> Bool {
        do { try body(); return false } catch { return true }
    }

    let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
    let stuck = instance("1")
    try? Data().write(to: trash)  // a file where the folder has to be
    expect(fails { try Engine.delete(stuck) } && store.get("1") != nil && fm.fileExists(atPath: stuck.avdDir.path),
           "a failed delete throws and keeps the instance")
    let gawport = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("gawport")
    func cli(_ args: String...) -> CommandResult? { try? Shell.run(gawport, args, timeout: 30) }
    let refused = cli("delete", stuck.name)
    expect(refused?.status == 1 && refused?.out == "" && refused?.err.isEmpty == false,
           "gawport reports a failed delete and exits 1")
    try? fm.removeItem(at: trash)

    let kept = instance("2")
    var record: Engine.TrashRecord?
    expect(!fails { record = try Engine.delete(kept, shouldCancel: { true }) } && record == nil,
           "a cancelled delete returns no record")
    expect(store.get("2") != nil && fm.fileExists(atPath: kept.avdDir.path),
           "a cancelled delete keeps the instance and its files")

    record = try? Engine.delete(kept)
    expect(store.get("2") == nil && !fm.fileExists(atPath: kept.avdDir.path)
           && record.map { fm.fileExists(atPath: $0.avdTrash.path) } == true,
           "delete moves the AVD to the Trash")
    if let record {
        expect((try? Engine.restore(record)) == true && store.get("2") != nil
               && fm.fileExists(atPath: kept.avdDir.path) && fm.fileExists(atPath: kept.avdIni.path),
               "undo brings the instance and its files back")
        expect((try? Engine.restore(record)) == false, "undo refuses to replace an existing instance")
    }
    // Left open by #3: the engine knows an AVD by its .ini, and undo came back
    // without one when it was no longer in the Trash.
    if let record = try? Engine.delete(kept) {
        record.iniTrash.map { try? fm.removeItem(at: $0) }
        expect((try? Engine.restore(record)) == true, "undo works without the .ini")
        let ini = (try? String(contentsOf: kept.avdIni, encoding: .utf8)) ?? ""
        expect(ini.contains("path=\(kept.avdDir.path)\n") && ini.contains("target=android-"), "and writes a new one: \(ini)")
    }
    if let again = try? Engine.delete(kept) {
        try? fm.removeItem(at: again.avdTrash)
        expect(fails { try Engine.restore(again) }, "undo without the Trash entry throws")
    }

    let fine = instance("3")
    let deleted = cli("delete", fine.name)
    expect(deleted?.status == 0 && deleted?.out == "deleted \(fine.name)"
           && !fm.fileExists(atPath: fine.avdDir.path), "gawport deletes and exits 0")
    // The other tests start without a device.
    for left in store.all { expect(!fails { try Engine.delete(left) }, "\(left.name) goes") }
}

func testKeymap() {
    func read(_ json: String) -> Keymap? { try? JSONDecoder().decode(Keymap.self, from: Data(json.utf8)) }

    // Files from before controls had kinds.
    let old = read("""
    {"stick":{"x":0.3,"up":"i"},"buttons":[{"label":"Fire"},{"label":"Jump","key":"space","x":0.7}],"mouse":{"right":"fire"}}
    """)
    expect(old?.isOn == true && old?.controls.map(\.kind) == [.stick, .button, .button], "an old file is read")
    expect(old?.controls[0].keys == ["i", "a", "s", "d"] && old?.controls[0].x == 0.3 && old?.controls[0].radius == 0.075,
           "its stick keeps what was set and fills in the rest")
    expect(old?.controls[1].keys == ["fire", "mouse.right"], "its mouse button joins the button it stood for")
    expect(old?.controls[2].x == 0.7 && old?.controls[2].y == 0.5, "its buttons keep their place")
    expect(read("{}")?.controls == Array(Keymap.standardControls.dropFirst()), "an old file without a stick has none")

    var map = Keymap()
    map.controls.append(.init(.skill, label: "Ult", keys: ["r", "pad.y"], x: 0.8, y: 0.8, radius: 0.1))
    map.controls[1].tapsPerSecond = 8
    let data = (try? JSONEncoder().encode(map)) ?? Data()
    expect(try! JSONDecoder().decode(Keymap.self, from: data) == map, "a map survives a round trip")

    let wild = read("""
    {"controls":[{"kind":"stick","keys":["w"],"x":7,"radius":-3},{"kind":"button","tapsPerSecond":9999}]}
    """)
    expect(wild?.controls[0].keys.count == 4 && wild?.controls[0].x == 1 && wild?.controls[0].radius == 0.01
           && wild?.controls[1].tapsPerSecond == 50, "an imported file cannot break the player")
    expect(read(#"{"controls":[{"kind":"teleport"}]}"#) == nil, "an unknown kind is refused")
}

func testLifecycle() {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("gawport-life-\(UUID().uuidString)")
    let store = LifecycleStore(root: dir)
    defer { try? FileManager.default.removeItem(at: dir) }

    store.begin("avd")
    var snap = store.snapshot("avd")
    expect(snap.phase == .spawning && snap.milestones.spawnedAt != nil, "begin → spawning")
    Thread.sleep(forTimeInterval: 0.02)
    store.grpcReady("avd")
    snap = store.snapshot("avd")
    expect(snap.phase == .booting && snap.milestones.grpcReadyAt != nil, "grpcReady → booting")
    store.bootCompleted("avd")
    snap = store.snapshot("avd")
    expect(snap.phase == .ready && snap.milestones.bootCompletedAt != nil, "bootCompleted → ready")
    store.grpcReady("avd")
    expect(store.snapshot("avd").phase == .ready, "a second look at the engine does not undo that")

    store.firstFrame("avd")
    let first = store.snapshot("avd").milestones.firstFrameAt
    store.firstFrame("avd")
    let second = store.snapshot("avd").milestones.firstFrameAt
    expect(first != nil && first == second, "first frame recorded once")

    let reloaded = LifecycleStore(root: dir).snapshot("avd")
    expect(reloaded.phase == .ready && reloaded.milestones.firstFrameAt != nil,
           "state persists across store instances")
    expect(reloaded.statusLine().contains("ready"), "ready status line")

    // The app looks while a watcher of `gawport` notes what it saw: two programs, one file.
    let other = LifecycleStore(root: dir)
    let lost = (0..<100).filter { _ in
        store.begin("avd")
        DispatchQueue.concurrentPerform(iterations: 2) { $0 == 0 ? store.adbReady("avd") : other.fail("avd", .unknown, "boom") }
        let now = store.snapshot("avd")
        return now.failure == nil || now.milestones.adbReadyAt == nil
    }
    expect(lost.isEmpty, "two writers keep what the other wrote, lost in rounds \(lost)")

    store.fail("avd", .bootTimeout, "boom")
    expect(store.snapshot("avd").phase == .failed, "fail → failed")
    let failure = store.snapshot("avd").failure
    expect(failure?.message == "boom", "failure keeps its reason")
    expect(failure?.kind == .bootTimeout, "failure keeps its kind")
    expect(failure?.recovery.contains(.coldBoot) == true, "timeouts offer a cold boot")

    let busy = LaunchFailure(kind: .portInUse, message: "port 6574 busy")
    expect(busy.recovery == [.retry, .openLog], "port conflicts retry or open the log")
    expect(busy.title == "The connection is in use", "port conflicts have their own title")
    store.grpcReady("avd")
    expect(store.snapshot("avd").phase == .booting, "an engine that answers has not failed")
    store.stopped("avd")
    expect(store.snapshot("avd").phase == .stopped && store.snapshot("avd").failure == nil,
           "stop clears the failure")

    store.begin("new")
    store.grpcReady("new")
    expect(store.snapshot("new").milestones.adbReadyAt == nil && store.snapshot("new").usualStart == nil, "a first start has nothing to compare with")
    store.adbReady("new")
    expect(store.snapshot("new").phase == .booting && store.snapshot("new").milestones.adbReadyAt != nil, "Android answers before it is up")
    store.bootCompleted("new")
    store.begin("new")
    expect(store.snapshot("new").starts?.count == 1 && store.snapshot("new").milestones.adbReadyAt == nil, "the next start knows how long the last one took")
    let starts = LifecycleSnapshot(avd: "a", phase: .stopped, milestones: BootMilestones(), starts: [70, 4, 5, 6])
    expect(starts.usualStart == 5, "one slow start does not make them all slow: \(starts.usualStart ?? -1)")
}
