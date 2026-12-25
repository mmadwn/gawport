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
}
