import Foundation
import GawportCore

func testAppArchive() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    func pack(_ name: String, _ files: [String]) -> String {
        let folder = box.home.appendingPathComponent("pack-\(name)")
        for file in files { box.file("pack-\(name)/\(file)") }
        _ = try? Shell.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "cd '\(folder.path)' && zip -qr '\(folder.path).zip' ."])
        let target = box.home.appendingPathComponent(name).path
        try? FileManager.default.moveItem(atPath: folder.path + ".zip", toPath: target)
        return target
    }
    /// Names of the APKs handed to adb, in order.
    func installed(_ file: String) -> [String] {
        try? FileManager.default.removeItem(at: box.home.appendingPathComponent("adb-log"))
        _ = box.ctl("install", "One", file)
        let log = (try? String(contentsOf: box.home.appendingPathComponent("adb-log"), encoding: .utf8)) ?? ""
        return log.split(separator: "\n").filter { $0.contains(" install") }
            .flatMap { $0.split(separator: " ").filter { $0.hasSuffix(".apk") }.map { ($0 as NSString).lastPathComponent } }
    }
    expect(installed(pack("a.apks", ["base.apk", "split_config.arm64_v8a.apk", "split_config.x86_64.apk", "split_config.en.apk"]))
           == ["base.apk", "split_config.arm64_v8a.apk", "split_config.en.apk"], "parts for other processors are left out")
    expect(installed(pack("b.apks", ["toc.pb", "splits/base-master.apk", "standalones/standalone-arm64_v8a.apk"])) == ["base-master.apk"],
           "of a bundletool archive only the parts count")
    expect(installed(pack("c.apks", ["universal.apk", "splits/base-master.apk"])) == ["universal.apk"], "a universal APK is enough")
    let none = box.ctl("install", "One", pack("d.xapk", ["manifest.json"]))
    expect(!none.ok && none.combined.contains("no app"), "an archive without an app says so: \(none.combined)")
    let broken = box.file("e.xapk", "not a zip")
    expect(box.ctl("install", "One", broken.path).combined.contains("damaged"), "a broken archive says so")

    _ = box.ctl("install", "One", pack("f.xapk", ["base.apk", "Android/obb/com.ex.game/main.12.com.ex.game.obb"]))
    let log = (try? String(contentsOf: box.home.appendingPathComponent("adb-log"), encoding: .utf8)) ?? ""
    expect(log.contains("/sdcard/Android/obb/com.ex.game/main.12.com.ex.game.obb"), "game data goes to its package")
}

func testCopies() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    let avd = ".android/avd/gawport_1.avd"
    box.file("\(avd)/userdata-qemu.img.qcow2", "my saves")
    box.file("\(avd)/snapshots/mine/ram.bin")
    box.file("\(avd)/config.ini", "hw.cpu.ncore=4\nhw.ramSize=2048\ndisk.dataPartition.path=/etc/hosts\n")
    func read(_ path: String) -> String? { try? String(contentsOf: box.home.appendingPathComponent(path), encoding: .utf8) }

    expect(box.ctl("clone", "One", "Two").ok && read(".android/avd/gawport_2.avd/userdata-qemu.img.qcow2") == "my saves",
           "a clone has the same disk")
    expect(!box.exists(".android/avd/gawport_2.avd/snapshots") && box.exists("\(avd)/snapshots/mine/ram.bin"), "but no snapshots")
    expect(read(".android/avd/gawport_2.ini")?.contains("gawport_2.avd") == true && read(".android/avd/gawport_2.avd/config.ini")?.contains("avd.id=gawport_2") == true,
           "and its own name")

    let file = box.home.appendingPathComponent("one.gawportbackup")
    expect(box.ctl("backup", "One", file.path).ok, "a backup is written")
    expect(box.ctl("restore", file.path).ok && box.ctl("list").out.contains("\tOne 2\t"), "a second one gets a name of its own")
    box.ctl("delete", "One 2")
    box.ctl("delete", "One")
    expect(box.ctl("restore", file.path, "Back").ok && box.ctl("list").out.contains("\tBack\t"), "and comes back")
    expect(read(".android/avd/gawport_3.avd/userdata-qemu.img.qcow2") == "my saves", "with its disk")
    expect(read(".android/avd/gawport_3.avd/config.ini")?.contains("/etc/hosts") == false, "a backup cannot point at other files on the Mac")
    /// A backup whose disk continues in `backing`, or that holds a link.
    func forged(_ name: String, backing: String?) -> String {
        let folder = box.home.appendingPathComponent("forged-\(name)")
        _ = try? Shell.run(URL(fileURLWithPath: "/usr/bin/aa"), ["extract", "-d", folder.path, "-i", file.path])
        if let backing {
            var disk = Data([0x51, 0x46, 0x49, 0xFB, 0, 0, 0, 3]) + Data(repeating: 0, count: 7) + [104, 0, 0, 0, UInt8(backing.utf8.count)]
            disk += Data(repeating: 0, count: 104 - disk.count) + Data(backing.utf8)
            try? disk.write(to: folder.appendingPathComponent("avd/userdata-qemu.img.qcow2"))
        } else {
            try? FileManager.default.createSymbolicLink(atPath: folder.path + "/avd/cache.img", withDestinationPath: "/etc/hosts")
        }
        let out = box.home.appendingPathComponent("\(name).gawportbackup").path
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try? Shell.run(URL(fileURLWithPath: "/usr/bin/aa"), ["archive", "-d", folder.path, "-o", out])
        return out
    }
    expect(box.ctl("restore", forged("honest", backing: "userdata-qemu.img"), "Honest").ok, "a disk may continue next to itself")
    box.ctl("delete", "Honest")
    for (name, backing) in [("disk", "/etc/hosts"), ("up", "../../secret"), ("remote", "nbd://host/x"), ("link", nil)] {
        expect(box.ctl("restore", forged(name, backing: backing)).combined.contains("outside"), "a backup cannot reach out: \(name)")
    }

    // Its disk has ours already, or what somebody chose instead.
    let list = "Library/Application Support/Gawport/instances.json"
    func homes(_ value: Bool) -> Int { (read(list) ?? "").components(separatedBy: "\"hasHome\" : \(value)").count - 1 }
    box.ctl("clone", "Two", "Old copy")
    expect(homes(true) + homes(false) == 0, "a copy of a device from before there was our home screen does not get it")
    box.ctl("delete", "Old copy")
    box.file(list, (read(list) ?? "").replacingOccurrences(of: "\"name\" : \"Two\"", with: "\"hasHome\" : true, \"name\" : \"Two\""))
    box.ctl("clone", "Two", "New copy")
    expect(homes(true) == 2 && homes(false) == 0, "and a copy of one that has it is not set up again: \(read(list) ?? "")")
    box.ctl("delete", "New copy")

    let bad = box.file("bad.gawportbackup", "no")
    let before = box.ctl("list").out
    expect(!box.ctl("restore", bad.path).ok && box.ctl("list").out == before && !box.exists(".android/avd/gawport_5.avd"),
           "a broken backup leaves nothing behind")

    box.ctl("boot", "Two")
    _ = box.engineArguments
    expect(box.ctl("clone", "Two", "Three").combined.contains("Stop Two"), "a running instance is not copied")
    box.ctl("stop", "Two")
}

func testNotificationDump() {
    let dump = """
    NotificationRecord(0x033fba8a: pkg=android user=UserHandle{-1} id=19 tag=null importance=2 key=-1|android|19|null|1000: Notification(
          android.title=String (Keyboard)
    NotificationRecord(0x0af510e2: pkg=com.chat user=UserHandle{0} id=2020 tag=t importance=4 key=0|com.chat|2020|t|10100: Notification(channel=x
          android.title=String (Ana (work))
          android.text=SpannableString (See you at 7 :))
    NotificationRecord(0x1: pkg=com.music user=UserHandle{0} id=1 tag=null importance=3 key=0|com.music|1|null|1: Notification(
    """
    expect(GuestNotification.parse(dump) == [.init(key: "0|com.chat|2020|t|10100", package: "com.chat", title: "Ana (work)", text: "See you at 7 :)")],
           "only notifications that would sound and say something pass: \(GuestNotification.parse(dump))")
}

/// Seen on macOS 26: outside of the Applications folder the request is turned
/// down without a question, and System Settings does not list Gawport yet.
func testNotificationRefusal() {
    expect(NotificationRefusal(isUndecided: true).localizedDescription.contains("Applications folder"),
           "a refusal nobody was asked about does not send people to System Settings")
    expect(NotificationRefusal(isUndecided: false).localizedDescription.contains("System Settings"),
           "a no can be taken back there")
}

/// `gawport delete` took the first of two instances with the same name.
func testSameNames() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.addInstance(2, name: "One")
    box.addInstance(3, name: "2")
    let result = box.ctl("delete", "One")
    expect(!result.ok && result.combined.contains("1, 2") && box.exists(".android/avd/gawport_1.avd"), "nothing is guessed: \(result.combined)")
    expect(box.ctl("rename", "2", "Two").ok && box.ctl("list").out.contains("2\tTwo\t"), "the number says which, whatever the names are")
    expect(box.ctl("delete", "One").ok && !box.exists(".android/avd/gawport_1.avd"), "a name that is left alone is enough")
}
