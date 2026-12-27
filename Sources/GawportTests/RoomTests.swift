import AppKit
@testable import GawportApp
@testable import GawportCore

/// With 34 GB free, a device with 32 GB was made, and its first start ended in the engine's own FATAL line.
func testADeviceThatCannotStartIsNotMade() {
    let box = Sandbox()
    /// To the byte, as the engine counts: a fifth more than the storage.
    func free(_ bytes: Double) { box.env["GAWPORT_FREE_SPACE"] = String(Int64(bytes)) }
    let first = Double(32 << 30) * 1.2
    free(33944.68 * 1_048_576)
    let refused = box.ctl("create", "Uji Game", "--storage", "32")
    expect(!refused.ok && refused.combined.contains("needs 42 GB of free space, and this Mac has 35 GB. Free up 6 GB, or create a device with less storage."),
           "it is refused, with both numbers and a way on: \(refused.combined)")
    expect(!box.exists("Library/Application Support/Gawport/instances.json") && ((try? FileManager.default.contentsOfDirectory(atPath: box.avdRoot.path)) ?? ["?"]).isEmpty,
           "before anything is written")
    free(first - 1)
    expect(!box.ctl("create", "Big", "--storage", "32").ok, "one byte less is not enough")
    free(first.rounded(.up))
    expect(box.ctl("create", "Big", "--storage", "32").ok, "what the engine wants is enough")

    // The first one has not started yet, and will take its part.
    expect(!box.ctl("create", "Second", "--storage", "32").ok, "a second new device cannot count on the same room")
    free(first + Double(2 << 30) + 1)
    expect(box.ctl("create", "Second", "--storage", "32").ok, "it can once there is room for both")

    free(8e9)
    let none = box.ctl("create", "Small", "--storage", "8")
    expect(none.combined.contains("Android needs 15 GB of free space to start, and this Mac has 8 GB. Free up at least 7 GB first."),
           "without room for the smallest it does not advise a smaller one: \(none.combined)")
}

func testACopyThatCannotStartIsNotMade() {
    let box = Sandbox()
    box.ctl("create", "New", "--storage", "32")
    let file = box.home.appendingPathComponent("new.gawportbackup").path
    expect(box.ctl("backup", "New", file).ok, "a new device can be backed up")
    let before = box.ctl("list").out
    box.env["GAWPORT_FREE_SPACE"] = "35000000000"
    for copy in [box.ctl("clone", "New", "Copy"), box.ctl("restore", file, "Copy")] {
        expect(!copy.ok && copy.combined.contains("32 GB of storage"), "a copy of a device that never started needs the same room: \(copy.combined)")
    }
    expect(box.ctl("list").out == before && !box.exists(".android/avd/gawport_2.avd"), "and nothing is left of it")
    // The engine has made its disk, and only asks for 2 GB from then on.
    box.file(".android/avd/gawport_1.avd/userdata-qemu.img")
    box.env["GAWPORT_FREE_SPACE"] = String(2 << 30)
    expect(box.ctl("clone", "New", "Copy").ok, "one that has its disk needs no more than any start")
}

/// With 20 GB free the engine did not make a disk for 16 GB of storage, which then took 1 GB.
func testGawportMakesTheDisk() {
    let box = Sandbox(), tool = "sdk/emulator/bin64/mkfs.ext4", keepsEmpty = "sdk/system-images/android-36.1/google_apis_playstore/arm64-v8a/data/empty_data_disk"
    func hasDisk(_ id: Int) -> Bool { box.exists(".android/avd/gawport_\(id).avd/userdata-qemu.img") }
    func program(_ body: String) { chmod(box.file(tool, "#!/bin/sh\n\(body)\n").path, 0o755) }
    program(#"echo "$*" >> "$HOME/mkfs-log"; for f; do :; done; stat -f "%z bytes, %b blocks" "$f" >> "$HOME/mkfs-log""#)
    box.packsDisks()
    box.file(keepsEmpty)
    box.env["GAWPORT_FREE_SPACE"] = "4000000000"
    let refused = box.ctl("create", "Small", "--storage", "8")
    expect(!refused.ok && refused.combined.contains("Android needs 5 GB of free space to start, and this Mac has 4 GB. Free up at least 1 GB first."),
           "it needs what a first start writes: \(refused.combined)")
    box.env["GAWPORT_FREE_SPACE"] = "6400000000"
    expect(box.ctl("create", "Big", "--storage", "128").combined.contains("128 GB of storage needs 7 GB of free space"), "which is a little more for a big disk")
    box.env["GAWPORT_FREE_SPACE"] = "6500000000"
    expect(box.ctl("create", "Big", "--storage", "128").ok && !hasDisk(1), "with that it is made")
    let start = box.ctl("boot", "Big")
    expect(start.ok && hasDisk(1), "and has its disk before the engine looks: \(start.combined)")
    let asked = (try? String(contentsOf: box.home.appendingPathComponent("mkfs-log"), encoding: .utf8)) ?? ""
    expect(asked.contains("uninit_bg") && asked.contains("137438953472 bytes, 0 blocks"), "of the whole size, with a file system, and without taking that space: \(asked)")
    expect(!["plain", "packed"].contains { box.exists(".android/avd/gawport_1.avd/userdata-qemu.img.\($0)") }, "nothing else is left of it")
    box.ctl("stop", "Big")
    box.ctl("boot", "Big")
    box.ctl("stop", "Big")
    expect((try? String(contentsOf: box.home.appendingPathComponent("mkfs-log"), encoding: .utf8)) == asked, "only once")

    // Whatever is not as we know it goes the old way.
    program("exit 1")
    box.ctl("create", "Broken", "--storage", "8")
    expect(box.ctl("boot", "Broken").ok && !hasDisk(2), "without our disk the engine still makes its own")
    box.ctl("stop", "Broken")
    box.env["GAWPORT_STUB_FULL"] = "1"
    let full = box.ctl("boot", "Broken", "--wait")
    expect(full.combined.contains("needs 11 GB of free space"), "and if it refuses, what is said is what it wants: \(full.combined)")
    box.env["GAWPORT_STUB_FULL"] = nil
    box.setEngineVersion("37.4.1")
    expect(!box.ctl("create", "Later").ok, "a later engine makes its own")
    box.setEngineVersion("37.3.10")
    try? FileManager.default.removeItem(at: box.home.appendingPathComponent(keepsEmpty))
    expect(!box.ctl("create", "Older").ok, "and so it is with an image that brings a disk along")
}

/// An engine that quits before it has laid its own file over our disk did not take it.
func testTheEngineGetsToMakeItsOwnDisk() {
    let box = Sandbox(), disk = ".android/avd/gawport_1.avd/userdata-qemu.img"
    chmod(box.file("sdk/emulator/bin64/mkfs.ext4", "#!/bin/sh\n").path, 0o755)
    box.packsDisks()
    box.file("sdk/system-images/android-36.1/google_apis_playstore/arm64-v8a/data/empty_data_disk")
    box.ctl("create", "One")
    box.env["GAWPORT_STUB_CRASH"] = "1"
    expect(!box.ctl("boot", "One", "--wait").ok && box.exists(disk), "the first start fails, with our disk")
    box.env["GAWPORT_STUB_CRASH"] = nil
    expect(box.ctl("boot", "One", "--wait").ok && !box.exists(disk), "the next one leaves the disk to the engine")
    box.ctl("stop", "One")

    box.env["GAWPORT_STUB_CRASH"] = "1"
    box.ctl("boot", "One", "--wait")
    box.file(disk + ".qcow2")
    box.ctl("boot", "One", "--wait")
    expect(box.exists(disk), "one that the engine has laid its file over is never touched")
}

/// The CLI said "failed" and then "started".
func testAFailedStartSaysOnlyThat() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.env = ["GAWPORT_STUB_CRASH": "1"]
    let crash = box.ctl("boot", "One", "--wait")
    expect(crash.status == 1 && crash.combined.contains("failed") && !crash.combined.contains("started One"), "a start that failed has not started: \(crash.combined)")

    // There was room when Gawport looked, and none when the engine did.
    box.env = ["GAWPORT_STUB_FULL": "1"]
    let full = box.ctl("boot", "One", "--wait")
    expect(full.status == 1 && full.combined.contains("Not enough free space · Android needs") && !full.combined.contains("FATAL"), "a full disk is told in plain words: \(full.combined)")

    box.file(".android/avd/gawport_1.avd/userdata-qemu.img")
    box.env = ["GAWPORT_FREE_SPACE": String(2 << 30 - 1)]
    let later = box.ctl("boot", "One")
    expect(later.status == 1 && later.combined.contains("needs 3 GB of free space to start, and this Mac has 2 GB"),
           "later starts need a little too: \(later.combined)")
    expect(!later.combined.contains("started") && box.ctl("status", "One").out.contains("failure: noRoom"), "and it is written down as that")
    box.env = [:]
    let good = box.ctl("boot", "One", "--wait")
    expect(good.ok && good.out.hasPrefix("started One: pid") && good.out.contains("ready"), "with room it starts: \(good.combined)")
    box.ctl("stop", "One")
}

@MainActor
func testTheFormOffersWhatStarts() {
    defer { setenv("GAWPORT_FREE_SPACE", String(1 << 40), 1) }
    func form(_ gigabytes: Int) -> String {
        setenv("GAWPORT_FREE_SPACE", String(gigabytes * 1_000_000_000), 1)
        return spoken(InstanceForm(instance: nil).environmentObject(AppModel(showing: [])), CGSize(width: 460, height: 900)).joined(separator: "; ")
    }
    setenv("GAWPORT_FREE_SPACE", "35000000000", 1)
    // SwiftUI fills the menu only when it opens on a screen.
    let sizes = Engine.storageSizes.map { InstanceForm.title(ofStorage: $0, .toCreate(storageGB: $0)) }
    expect(sizes == ["8 GB", "16 GB", "32 GB (needs 42 GB free, you have 35 GB)", "64 GB (needs 83 GB free, you have 35 GB)", "128 GB (needs 165 GB free, you have 35 GB)"],
           "what does not start is shown with the reason: \(sizes)")
    let usual = form(35), little = form(15), none = form(7)
    expect(usual.contains("16 GB") && !usual.contains("this Mac has"), "with room for the usual size there is nothing to explain: \(usual)")
    expect(little.contains("8 GB") && little.contains("needs 21 GB of free space, and this Mac has 15 GB"), "with little room it begins with less, and says why: \(little)")
    expect(none.contains("needs 11 GB of free space to start, and this Mac has 7 GB. Free up at least 4 GB first."), "without any it says how much to free: \(none)")
    setenv("GAWPORT_FREE_SPACE", "15000000000", 1)
    expect(Room.usualStorage == 8, "the first device of a new Mac gets what starts too")

    // Where Gawport makes the disk, every size starts. What this Mac cannot keep is said.
    let box = Sandbox()
    for tool in ["bin64/mkfs.ext4", "qemu-img"] { chmod(box.file("sdk/emulator/\(tool)").path, 0o755) }
    box.file("sdk/system-images/android-36.1/google_apis_playstore/arm64-v8a/data/empty_data_disk")
    setenv("ANDROID_SDK_ROOT", box.sdk.path, 1)
    defer { unsetenv("ANDROID_SDK_ROOT") }
    let ours = form(15), roomy = form(18)
    expect(ours.contains("16 GB") && ours.contains("This Mac has 15 GB free, so it cannot fill its 16 GB"), "15 GB are enough for a device with 16: \(ours)")
    expect(!roomy.contains("cannot fill"), "with room for all of it there is nothing to say: \(roomy)")
}

/// The download left no room for the device that starts after it.
@MainActor
func testTheDownloadLeavesRoomForTheFirstDevice() {
    defer { setenv("GAWPORT_FREE_SPACE", String(1 << 40), 1) }
    let image = SdkPackage(id: Engine.playImage, title: "", version: "1", bytes: 2_400_000_000, url: URL(fileURLWithPath: "/"), sha1: "", licenseID: "")
    let setup = Setup(showing: .ready, packages: [image])
    setenv("GAWPORT_FREE_SPACE", "12000000000", 1)
    setup.install()
    guard case .failed(.full(let needed, let free)) = setup.phase else { setup.cancel(); return expect(false, "it is said before the download: \(setup.phase)") }
    expect(needed == 4_800_000_000 + Room.toCreate(storageGB: 8).needed && free == 12_000_000_000, "with room for both: \(needed)")

    // With the engine that Gawport makes the disks for, nothing has to be free that is never used.
    let whole = Setup(showing: .ready, packages: [image, SdkPackage(id: "emulator", title: "", version: "1", bytes: 0, url: URL(fileURLWithPath: "/"), sha1: "", licenseID: "")])
    whole.install()
    guard case .failed(.full(let less, _)) = whole.phase else { whole.cancel(); return expect(false, "it is said here too: \(whole.phase)") }
    expect(less == 4_800_000_000 + 8_000_000_000, "the first start, its saved state and the next start: \(less)")
}

func testLowSpaceIsToldOnce() {
    let first = Date(timeIntervalSince1970: 1), second = Date(timeIntervalSince1970: 2)
    var space = LowSpace()
    func words(_ free: Int64, _ run: Date?) -> String? { space.look(run: run, free: free); return space.words }
    expect(words(5_000_000_000, nil) == nil, "nothing is said while the device is off")
    expect(words(10_000_000_000, first) == nil, "10 GB are enough")
    let told = words(9_999_999_999, first) ?? "-"
    expect(told.hasPrefix("This Mac has 9 GB of free space") && told.hasSuffix("Free up at least 3 GB."), "one byte less is not: \(told)")
    expect(words(3_000_000_000, first)?.contains("at least 9 GB") == true, "the numbers follow the disk")
    expect(words(11_999_999_999, first)?.contains("at least 1 GB") == true, "it stays until there is clearly more")
    expect(words(12_000_000_000, first) == nil, "and goes once the space is back")
    expect(words(5_000_000_000, first) == nil, "it does not come again during the same run")
    expect(words(5_000_000_000, second) != nil, "but with the next start")
    expect(words(5_000_000_000, nil) == nil && words(5_000_000_000, second) == nil, "and it goes when the device stops")
}

func testLowSpaceHoldsNothingUp() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.file(".android/avd/gawport_1.avd/userdata-qemu.img")
    box.env["GAWPORT_FREE_SPACE"] = "8000000000"
    let low = box.ctl("boot", "One")
    expect(low.ok && low.out.hasPrefix("started One") && low.combined.contains("This Mac has 8 GB of free space"), "it starts, and says what may happen: \(low.combined)")
    box.ctl("stop", "One")
    box.env["GAWPORT_FREE_SPACE"] = "10000000000"
    let enough = box.ctl("boot", "One")
    expect(enough.ok && !enough.combined.contains("free space"), "with enough there is nothing to say: \(enough.combined)")
    box.ctl("stop", "One")
}

/// The main window keeps the words while they are true, and the window of the device says them once.
@MainActor
func testLowSpaceInTheWindows() async {
    defer { setenv("GAWPORT_FREE_SPACE", String(1 << 40), 1) }
    let desk = Desk()
    desk.box.addInstance(1, name: "One")
    desk.box.file(".android/avd/gawport_1.avd/userdata-qemu.img")
    setenv("GAWPORT_FREE_SPACE", "8000000000", 1)
    let model = desk.open()
    guard let device = model.instances.first else { return expect(false, "the device is listed") }
    func notes() -> Int {
        func texts(_ view: NSView) -> [String] { ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts) }
        return model.players[device.id].map { texts($0.view).filter { $0.contains("of free space") }.count } ?? 0
    }
    func isOnStage() -> Bool {
        spoken(InstanceDetail(instance: device, state: model.state(of: device)).environmentObject(model)).contains { $0.contains("This Mac has 8 GB of free space") }
    }
    expect(model.state(of: device).space.words == nil, "a device that is off needs no room")
    model.start(device)
    let isTold = await desk.wait(60) { notes() == 1 }
    expect(isTold && isOnStage(), "both windows say it")
    model.players[device.id]?.view.say(nil)
    _ = await desk.wait(2.5) { false }
    expect(notes() == 0 && isOnStage(), "the window of the device does not say it again")
    setenv("GAWPORT_FREE_SPACE", "20000000000", 1)
    let isGone = await desk.wait(60) { model.state(of: device).space.words == nil }
    expect(isGone && !isOnStage(), "with the space back, the words go")
    await desk.leave(model)
}
