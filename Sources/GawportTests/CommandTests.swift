import Foundation
import GawportCore

/// Findings M7 and M8: a missing argument crashed, a bad one was ignored.
func testBadArguments() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    for command in ["prefs", "config", "boot", "stop", "delete", "status", "apps", "launch", "shot", "install"] {
        let result = box.ctl(command)
        expect(result.status == 1 && result.combined.contains("device name"),
               "\(command) without a name explains itself: \(result.status) \(result.combined.prefix(80))")
    }
    let word = box.ctl("config", "One", "--ram", "lots")
    expect(word.status == 1 && word.combined.contains("--ram"), "a word where a number belongs is refused: \(word.combined)")
    expect(box.ctl("create", "Two", "--ram", "1").status == 1, "create refuses a size the engine cannot use")
    expect(box.ctl("create", "Two", "--image", "system-images;android-99;default;arm64-v8a").combined.contains("not installed"),
           "and an image that is not there")
    let typo = box.ctl("config", "One", "--memory", "3072")
    expect(typo.status == 1 && typo.combined.contains("--memory"), "an unknown option is refused: \(typo.combined)")
    expect(box.ctl("version").ok && box.ctl("version", "now").status == 1, "version takes no words")
    expect(box.ctl("list").out.contains("2048MB"), "nothing changed along the way")
    expect(box.ctl("config", "One", "--ram", "3072").ok && box.ctl("list").out.contains("3072MB"), "a good value applies")
}

/// Finding E11: entries without files could not be deleted, and a delete left
/// its boot record behind.
func testLeftoversCanBeDeleted() {
    let box = Sandbox()
    box.addInstance(1, name: "Ghost")
    try? FileManager.default.removeItem(at: box.avdRoot.appendingPathComponent("gawport_1.avd"))
    try? FileManager.default.removeItem(at: box.avdRoot.appendingPathComponent("gawport_1.ini"))
    expect(box.ctl("delete", "Ghost").ok && box.ctl("list").out == "no devices", "an entry without files can go")

    box.addInstance(2, name: "Two")
    box.ctl("status", "Two")
    expect(box.ctl("delete", "Two").ok, "an instance is deleted")
    let left = (try? FileManager.default.contentsOfDirectory(
        atPath: box.support.appendingPathComponent("lifecycle").path)) ?? []
    expect(!left.contains("gawport_2.json"), "its boot record goes with it: \(left)")
}

func testFailuresReachTheShell() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    let launch = box.ctl("launch", "One", "com.example.missing")
    expect(launch.status == 1 && launch.combined.contains("com.example.missing"), "a failed launch exits 1: \(launch)")
    let install = box.ctl("install", "One", "bad.apk")
    expect(install.status == 1 && install.combined.contains("NOT_APK"), "a failed install exits 1 and says why")
    box.env = ["GAWPORT_STUB_CRASH": "1"]
    expect(box.ctl("boot", "One", "--wait").status == 1, "a failed boot exits 1")
}

func testPerformanceSettings() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.file("Library/Application Support/Gawport/settings.json", #"{"enginePath":"/opt/emulator"}"#)
    _ = box.ctl("fps", "One", "com.example.game", "30")
    let settings = (try? String(contentsOf: box.support.appendingPathComponent("settings.json"), encoding: .utf8)) ?? ""
    expect(settings.contains("opt") && settings.contains(#""com.example.game" : 30"#),
           "a new setting keeps the ones an older version wrote: \(settings)")
    box.ctl("engine", "auto")

    expect(!box.ctl("fps", "One", "com.example.game", "75").ok, "an unsupported frame rate is refused")
    let notes = box.ctl("fps", "One", "com.example.notes", "30")
    let kept = (try? String(contentsOf: box.support.appendingPathComponent("settings.json"), encoding: .utf8)) ?? ""
    expect(!notes.ok && notes.combined.contains("games") && !kept.contains("notes"),
           "an app that is no game is refused, not remembered: \(notes.combined)")
    expect(!box.ctl("config", "One", "--driver", "metal").ok, "an unknown driver is refused")
    let high = box.ctl("config", "One", "--profile", "high", "--cores", "3", "--driver", "moltenvk")
    expect(high.out.contains("3c/") && high.out.contains("120Hz") && high.out.contains("720x1600"),
           "a profile fills in the rest and leaves the display's size: \(high.combined)")
    box.ctl("boot", "One")
    _ = box.engineArguments
    let icd = try? String(contentsOf: box.home.appendingPathComponent("engine-icd"), encoding: .utf8)
    expect(icd == "moltenvk", "the chosen driver reaches the engine: \(icd ?? "nil")")
    box.ctl("stop", "One")

    expect(Engine.frameRates(at: 120) == [120, 60, 40, 30] && Engine.frameRates(at: 90) == [90, 45, 30],
           "only rates that divide the display's are offered")
    let big = PerformanceProfile.high.applied(to: .standard, cores: 24, memoryMB: 65_536)
    let small = PerformanceProfile.high.applied(to: .standard, cores: 8, memoryMB: 8_192)
    expect(big.cores == 8 && big.memoryMB == 8192 && small.cores == 4 && small.memoryMB == 4096,
           "the high profile fits the Mac")
}

/// An instance with this driver did not start before macOS 26, and nothing
/// kept anyone from choosing it.
func testDriverFitsTheMac() {
    for version in [13, 15, 26, 27] {
        expect(GraphicsDriver.kosmickrisp.isAvailable(onMacOS: version) == (version >= 26), "KosmicKrisp on macOS \(version)")
        expect(GraphicsDriver.automatic.isAvailable(onMacOS: version) && GraphicsDriver.moltenvk.isAvailable(onMacOS: version),
               "the others run everywhere: \(version)")
    }
    expect(GraphicsDriver.kosmickrisp.environment(onMacOS: 15).isEmpty, "an instance that has it already boots with the engine's own choice")
    expect(GraphicsDriver.kosmickrisp.environment(onMacOS: 26) == ["ANDROID_EMU_VK_SELECT_ICD": "kosmickrisp"]
           && GraphicsDriver.moltenvk.environment(onMacOS: 15) == ["ANDROID_EMU_VK_SELECT_ICD": "moltenvk"], "and gets what it can have")
}

/// Runs after `testDelete`, in the throwaway home that it leaves the process with.
func testDriverIsRefused() {
    guard GawportPaths.support.path.contains("/gawport-home-") else { return expect(false, "instances go to a throwaway home") }
    func refusal(_ body: () throws -> Void) -> String {
        do { try body(); return "nothing" } catch { return error.localizedDescription }
    }
    let created = refusal { _ = try Engine.create(name: "Old", driver: .kosmickrisp, macOS: 15) }
    expect(created.contains("needs macOS 26"), "a new instance cannot have it: \(created)")
    expect(!refusal { _ = try Engine.create(name: "Old", driver: .kosmickrisp, macOS: 26) }.contains("needs macOS"), "on macOS 26 it can")
    let one = Instance(id: "1", name: "One", avdName: "gawport_test-driver", port: 5690, cores: 4, memoryMB: 4096, width: 720, height: 1600, dpi: 320,
                       systemImage: "", device: "", createdAt: Date(), lastPid: 0)
    let changed = refusal { _ = try Engine.updateSettings(one, to: .standard, driver: .kosmickrisp, macOS: 15) }
    expect(changed.contains("needs macOS 26"), "nor can one be switched to it: \(changed)")
}

func testCreatedFiles() {
    let box = Sandbox()
    expect(box.ctl("create", "Tab", "--device", "pixel_tablet", "--storage", "32", "--hz", "120").ok, "an instance is created")
    let list = box.ctl("list").out
    expect(list.split(separator: "\n").count == 1 && list.contains("\tTab\t"), "the very first one is listed once: \(list)")
    let config = (try? String(contentsOf: box.avdRoot.appendingPathComponent("gawport_1.avd/config.ini"), encoding: .utf8)) ?? ""
    for line in ["hw.lcd.width=2560", "hw.lcd.height=1600", "hw.lcd.vsync=120", "disk.dataPartition.size=32G", "avd.ini.displayname=Tab",
                 "image.sysdir.1=system-images/android-36.1/google_apis_playstore/arm64-v8a/", "hw.cpu.arch=arm64"] {
        expect(config.contains(line + "\n"), "its settings have \(line)")
    }
    let ini = (try? String(contentsOf: box.avdRoot.appendingPathComponent("gawport_1.ini"), encoding: .utf8)) ?? ""
    expect(ini.contains("target=android-36.1\n") && ini.contains("gawport_1.avd\n"),
           "the engine is told the release, or it would emulate the processor: \(ini)")
}

/// Left open by #3: a command that never reached Android counted as done, so
/// `apps` listed nothing and airplane mode was reported as switched.
func testUnreachableGuest() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.file("offline")
    for command in [["apps", "One"], ["airplane", "One", "on"], ["proxy", "One", "off"], ["notifications", "One"]] {
        let result = box.run(command)
        expect(result.status == 1 && result.combined.contains("offline"),
               "\(command[0]) says that Android was not reached: \(result.status) \(result.combined)")
    }
}

/// Left open by #3: an adb server that hangs held up every boot for good.
func testHungAdbServer() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.file("hung")
    let boot = box.ctl("boot", "One", timeout: 40)
    expect(!boot.ok && boot.combined.contains("adb"), "a boot that gets no answer from adb says so: \(boot.combined)")
}
