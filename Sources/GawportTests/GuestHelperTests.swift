import CoreGraphics
import Foundation
@testable import GawportCore

/// What the helper in the guest sends for these apps.
private func appList(_ apps: [(package: String, name: String, version: String, icon: String)], kind: String = "user") -> Data {
    func field(_ text: String) -> Data { withUnsafeBytes(of: UInt32(text.utf8.count).bigEndian) { Data($0) } + Data(text.utf8) }
    return apps.reduce(Data("gawport-apps".utf8)) { list, app in
        list + field(app.package) + field(app.name) + field(app.version) + field(kind) + field(app.icon)
    } + field("")
}

private extension Sandbox {
    /// An instance whose stand-in adb has the helper to run.
    static func withHelper() -> Sandbox {
        let box = Sandbox()
        box.addInstance(1, name: "One")
        box.env = ["GAWPORT_GUEST_HELPER": box.file("guest-helper.dex").path, "GAWPORT_GUEST_HOME": box.file("gawport-home.apk").path]
        return box
    }

    func read(_ path: String) -> String { (try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)) ?? "" }
    var log: String { read("Library/Logs/Gawport/gawport_1.log") }
    /// How often the helper was asked for this.
    func asked(_ job: String) -> Int { read("adb-log").components(separatedBy: "Helper \(job);").count - 1 }
    func setApps(_ list: Data, state: String) {
        try? list.write(to: home.appendingPathComponent("app-list"))
        file("app-state", state)
    }
}

func testGuestApps() {
    let box = Sandbox.withHelper(), folder = "Library/Application Support/Gawport/apps/gawport_1"
    let clock = (package: "com.android.clock", name: "Jam", version: "7-100", icon: "clock 7")
    box.setApps(appList([("com.ex.game", "Perang\t Bintang 🚀\n", "3-200", "game 3"), clock]), state: "first")
    expect(box.ctl("apps", "One").out == "Jam\tcom.android.clock\nPerang Bintang 🚀\tcom.ex.game", "apps have names: \(box.ctl("apps", "One").combined)")
    expect(box.read("\(folder)/com.ex.game-3-200.png") == "game 3" && box.read("\(folder)/com.android.clock-7-100.png") == "clock 7", "and icons")
    expect(box.asked("apps") == 1, "nothing is asked again while nothing changed: \(box.asked("apps"))")

    box.setApps(appList([("com.ex.game", "Perang Bintang 2", "4-300", "game 4"), clock]), state: "second")
    expect(box.ctl("apps", "One").out.contains("Perang Bintang 2\t"), "a changed app shows at once")
    expect(box.read("\(folder)/com.ex.game-4-300.png") == "game 4" && !box.exists("\(folder)/com.ex.game-3-200.png"), "a new version replaces the old icon")
    expect(box.read("\(folder)/com.android.clock-7-100.png") == "clock 7", "the others stay")
    /// What is kept about an app that the helper describes with these words.
    func kept(_ kind: String) -> String {
        box.setApps(appList([clock], kind: kind), state: kind)
        box.ctl("apps", "One")
        return box.read("\(folder)/apps.json")
    }
    let game = kept("system game"), other = kept("user other"), unknown = kept("user")
    expect(game.contains(#""isSystem":true"#) && game.contains(#""isGame":true"#), "it is known what came with Android and what is a game: \(game)")
    expect(other.contains(#""isSystem":false"#) && other.contains(#""isGame":false"#), "and what is neither: \(other)")
    expect(unknown.contains(clock.package) && !unknown.contains("isGame"), "a helper that does not say is not taken for a no: \(unknown)")
    box.setApps(appList([clock]), state: "third")
    expect(box.ctl("apps", "One").out == "Jam\tcom.android.clock" && !box.exists("\(folder)/com.ex.game-4-300.png"), "an uninstalled one goes")

    box.ctl("delete", "One")
    expect(!box.exists(folder), "the next gawport_1 starts without them")
}

func testGuestAppsWithoutHelper() {
    let good = appList([("com.ex.game", "Game", "3-200", "game 3")])
    let bad: [(String, Data)] = [
        ("cut short", good.dropLast(9)), ("empty", Data()), ("no apps", appList([])), ("something else", Data("Killed\n".utf8)),
        ("a path as a package", appList([("../../../../../escaped", "Game", "3-200", "x")])),
        ("a path as a version", appList([("com.ex.game", "Game", "/../../../../../escaped", "x")])),
        ("a wrong length", Data("gawport-apps".utf8) + Data(repeating: 0xFF, count: 40)),
    ]
    for (what, list) in bad {
        let box = Sandbox.withHelper()
        box.file("user-packages", "package:com.ex.game\n")
        box.file("all-packages", "package:com.ex.game\npackage:com.android.clock\n")
        box.setApps(list, state: "first")
        let result = box.ctl("apps", "One")
        expect(result.ok && result.out == "com.ex.game\tcom.ex.game", "\(what): the packages are listed: \(result.combined)")
        expect(!box.exists("escaped-3-200.png"), "\(what): nothing is written elsewhere")
        box.setApps(good, state: "second")
        expect(box.ctl("apps", "One").out == "Game\tcom.ex.game", "\(what): the next try counts")
    }

    let box = Sandbox.withHelper()
    box.file("user-packages", "package:com.ex.game\n")
    box.file("all-packages", "package:com.ex.game\n")
    box.file("app-state", "first")
    box.file("helper-breaks", "java.lang.NoSuchMethodException: systemMain\nINFO         | Saving snapshot 'default_boot' took 5 ms")
    let booted = box.ctl("boot", "One", "--wait")
    expect(booted.out.hasSuffix("ready"), "a helper that fails does not hold up a boot: \(booted.combined)")
    box.ctl("apps", "One")
    expect(box.ctl("apps", "One").out == "com.ex.game\tcom.ex.game", "nor the list")
    let reasons = box.log.components(separatedBy: "\n").filter { $0.contains("NoSuchMethodException") }
    expect(reasons.count == 1 && reasons[0].contains("names"), "the log says why, once: \(reasons)")
    expect(Engine.stateLeft(by: box.log.replacingOccurrences(of: "\nINFO         | Saving snapshot", with: "")) == .lost && !box.log.contains("\nINFO         | Saving snapshot"),
           "and Android cannot write lines of the engine that way: \(box.log)")
    box.ctl("stop", "One")
}

/// One run that failed took the names and icons of all apps, and was repeated every 15 seconds.
func testAFailedListKeepsWhatWasKnown() {
    let box = Sandbox.withHelper(), folder = "Library/Application Support/Gawport/apps/gawport_1"
    let clock = (package: "com.android.clock", name: "Jam", version: "7-100", icon: "clock 7")
    box.setApps(appList([("com.ex.game", "Game", "3-200", "game 3"), ("com.ex.old", "Old", "1-1", "old 1"), clock]), state: "first")
    box.ctl("apps", "One")
    // One app goes, another comes, and the helper breaks.
    box.file("helper-breaks", "java.lang.OutOfMemoryError")
    box.file("app-state", "second")
    box.file("user-packages", "package:com.ex.game\npackage:com.ex.new\n")
    box.file("all-packages", "package:com.ex.game\npackage:com.ex.new\npackage:com.android.clock\n")
    let before = box.asked("apps"), apps = box.ctl("apps", "One").out
    expect(apps == "Game\tcom.ex.game\nJam\tcom.android.clock\ncom.ex.new\tcom.ex.new", "what is still installed keeps its name: \(apps)")
    expect(box.read("\(folder)/com.ex.game-3-200.png") == "game 3", "and its icon")
    box.ctl("apps", "One")
    expect(box.asked("apps") == before + 1, "it is not tried again for the same apps: \(box.asked("apps") - before)")
    try? FileManager.default.removeItem(at: box.home.appendingPathComponent("helper-breaks"))
    box.ctl("boot", "One")
    _ = box.engineArguments
    box.ctl("apps", "One")
    expect(box.asked("apps") == before + 2, "but once more after a start: \(box.asked("apps") - before)")
    box.ctl("stop", "One")
}

/// Only a new device gets the wallpaper by itself.
func testWallpaperIsGivenOnce() {
    let box = Sandbox.withHelper(), list = "Library/Application Support/Gawport/instances.json"
    expect(box.ctl("create", "New").ok, "a device is made")
    /// Starts it, and waits for what happens after Android is up. Where nothing should, a while has to do.
    func boot(_ name: String, for seconds: Double = 60, until isDone: () -> Bool) {
        box.ctl("boot", name, "--wait")
        wait(seconds, until: isDone)
        box.ctl("stop", name)
    }
    func log() -> String { box.read("Library/Logs/Gawport/gawport_2.log") }
    boot("One", for: 10) { false }
    expect(box.asked("wallpaper") == 0 && !box.exists("wallpaper.png"), "a device from before there was one is left alone")
    box.file("helper-breaks", "broken")
    boot("New") { log().contains("wallpaper") }
    expect(!box.exists("wallpaper.png"), "nothing is set by a helper that fails")
    try? FileManager.default.removeItem(at: box.home.appendingPathComponent("helper-breaks"))
    boot("New") { box.read(list).contains("\"hasWallpaper\" : true") }
    let picture = CGDataProvider(url: box.home.appendingPathComponent("wallpaper.png") as CFURL)
        .flatMap { CGImage(pngDataProviderSource: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent) }
    expect(picture?.width == 720 && picture?.height == 1600, "the next boot sets a picture as large as the screen")
    // Back to Android's own picture is a choice too.
    box.file("wallpaper-id", "0\n")
    let asked = box.asked("wallpaper")
    boot("New", for: 10) { box.asked("wallpaper") > asked }
    expect(box.asked("set-wallpaper") == 1 && box.asked("wallpaper") == asked, "and later boots leave the wallpaper alone: \(box.asked("set-wallpaper"))")

    let chosen = Sandbox.withHelper()
    chosen.ctl("create", "New")
    chosen.file("wallpaper-id", "3\n")
    chosen.ctl("boot", "New")
    wait { chosen.read(list).contains("\"hasWallpaper\" : true") }
    expect(chosen.asked("wallpaper") == 1 && chosen.asked("set-wallpaper") == 0, "a picture that somebody chose stays: \(chosen.read("adb-log"))")
    let used = chosen.ctl("wallpaper", "New")
    expect(used.ok && chosen.asked("use-wallpaper") == 1 && chosen.exists("wallpaper.png"), "until they ask for ours: \(used.combined)")
    chosen.ctl("stop", "New")
    expect(chosen.ctl("wallpaper", "New").combined.contains("not running"), "which takes a device that runs")
}

/// A new device comes with our home screen and few apps. What somebody changes afterwards stays.
func testHomeIsGivenOnce() {
    let box = Sandbox.withHelper(), list = "Library/Application Support/Gawport/instances.json"
    box.ctl("create", "New")
    box.file("all-packages", ["com.google.android.gm", "com.google.android.youtube", "com.google.android.apps.docs", "com.android.camera2", "com.android.chrome"].map { "package:\($0)\n" }.joined())
    func boot(_ name: String, until isDone: () -> Bool = { true }) {
        let life = "Library/Application Support/Gawport/lifecycle/gawport_\(name == "New" ? 2 : 1).json"
        box.ctl("boot", name, "--wait")
        wait(20) { box.read(life).contains("settledAt") }
        expect(isDone(), "\(name) is set up: \(box.read("Library/Logs/Gawport/gawport_2.log").suffix(400))")
        box.ctl("stop", name)
    }
    func count(_ words: String) -> Int { box.read("adb-log").components(separatedBy: words).count - 1 }
    func off() -> [String] { box.read("off-packages").split(separator: "\n").map(String.init).sorted() }
    var installs: Int { count("install \(box.home.path)/gawport-home.apk") }

    boot("One")
    expect(installs == 0 && off().isEmpty, "a device from before there was one is left alone")

    box.file("home-breaks")
    boot("New")
    expect(!box.exists("home-chosen") && box.read("Library/Logs/Gawport/gawport_2.log").contains("the home screen was not set: Failure [INSTALL_FAILED_USER_RESTRICTED]"), "the log says why it has none")
    expect(off() == ["package:com.google.android.gm", "package:com.google.android.youtube"], "only what no other app needs is switched off: \(off())")
    box.file("off-packages", "package:com.google.android.gm\n")
    try? FileManager.default.removeItem(at: box.home.appendingPathComponent("home-breaks"))
    boot("New") { box.exists("home-chosen") && box.read(list).contains("\"hasHome\" : true") }
    expect(off() == ["package:com.google.android.gm"], "an app that somebody has switched on stays on: \(off())")

    let before = installs
    boot("New")
    expect(installs == before, "a home screen that is there is not installed again")
    box.file("gawport-home.apk", "newer")
    boot("New") { box.exists("home-chosen") }
    expect(installs == before + 1, "but a new Gawport brings its own along")
    try? FileManager.default.removeItem(at: box.home.appendingPathComponent("home-chosen"))
    box.file("gawport-home.apk", "newest")
    boot("New")
    expect(installs == before + 2 && !box.exists("home-chosen"), "whoever chose another home screen keeps it")
    try? FileManager.default.removeItem(at: box.home.appendingPathComponent("home-copy"))
    box.file("gawport-home.apk", "last")
    boot("New")
    expect(installs == before + 2 && !box.exists("home-copy"), "and whoever uninstalled ours does not get it back")
}

/// Ours is taken off before the new one goes on. When that broke in between, it was gone for good: the next
/// start took it for a choice.
func testABrokenUpdateOfTheHomeIsRepaired() {
    for (obstacle, when) in [("home-breaks", "Android refuses the new one"), ("role-refused", "only the step after the install fails")] {
        let home = NewHome()
        home.boot()
        expect(home.isSet, "it has ours")
        // The person has switched every app on again, in Android itself.
        home.box.file("off-packages", "")
        home.box.file("gawport-home.apk", "newer")
        home.box.file(obstacle)
        home.boot()
        expect(!home.box.exists("home-chosen"), "\(when): \(home.log)")
        home.remove(obstacle)
        home.boot()
        expect(home.isSet && home.box.exists("home-copy"), "the next start repairs it when \(when): \(home.log)")
    }
    let home = NewHome()
    home.boot()
    home.box.file("gawport-home.apk", "newer")
    home.box.file("home-breaks")
    home.box.ctl("boot", "New", "--wait")
    expect(!home.box.ctl("home", "New").ok, "somebody asks for it, and Android refuses")
    home.box.ctl("stop", "New")
    home.remove("home-breaks")
    home.boot()
    expect(home.isSet, "that does not lose it either: \(home.log)")
}

/// Android was too busy to show it in time. The next start then put it over what the person had chosen.
func testABusyFirstStartIsNotRepeated() {
    let home = NewHome()
    home.box.file("busy")
    home.boot()
    expect(home.isSet, "it is chosen, so it is set: \(home.log)")
    home.remove("busy")
    home.remove("home-chosen")
    home.boot()
    expect(!home.box.exists("home-chosen"), "another one that somebody chose meanwhile stays")
}

func testADeviceThatRefusesTheHomeIsLeftAlone() {
    let home = NewHome()
    home.box.file("role-refused")
    func tries() -> Int { home.box.read("adb-log").components(separatedBy: "add-role-holder").count - 1 }
    home.box.file("slow-role")
    home.box.ctl("boot", "New", "--wait")
    wait { tries() == 1 }
    home.box.ctl("stop", "New")
    wait(20) { home.log.contains("the home screen was not set") }
    home.remove("slow-role")
    home.box.file("adb-log", "")
    // Stopped in the middle, it has refused nothing.
    for start in 1...3 {
        home.boot()
        expect(tries() == start && !home.isSet, "it is tried at start \(start), and Android has to say yes: \(home.log)")
    }
    expect(home.log.contains("the home screen was not set: Android kept its own home screen") && home.log.contains("the home screen is not tried again: it failed at 3 starts"), "the log says that this was the last one: \(home.log)")
    home.remove("role-refused")
    home.boot()
    expect(tries() == 3 && !home.isSet, "then it is left alone")
    home.box.ctl("boot", "New", "--wait")
    expect(home.box.ctl("home", "New").ok && home.isSet, "until somebody asks")
    home.box.ctl("stop", "New")
}

/// A new device in a home of its own.
private struct NewHome {
    let box = Sandbox.withHelper()
    init() {
        box.file("all-packages", "package:com.google.android.gm\n")
        box.ctl("create", "New")
    }
    var isSet: Bool { box.exists("home-chosen") && box.read("Library/Application Support/Gawport/instances.json").contains("\"hasHome\" : true") }
    var log: String { String(box.read("Library/Logs/Gawport/gawport_2.log").suffix(600)) }
    func remove(_ file: String) { try? FileManager.default.removeItem(at: box.home.appendingPathComponent(file)) }
    /// A whole start, with what comes after Android is up.
    func boot() {
        box.ctl("boot", "New", "--wait")
        wait(30) { box.read("Library/Application Support/Gawport/lifecycle/gawport_2.json").contains("settledAt") }
        box.ctl("stop", "New")
    }
}

/// It may only take the place of Android's own, and only when ours is the chosen one.
func testTheHomeComesBackOnlyWhenItIsChosen() {
    func opens(front: String, chosen: String) -> Bool {
        let guest = "dumpsys() { echo '  topResumedActivity=ActivityRecord{1 u0 \(front) t2}'; }; cmd() { printf 'priority=0\\n\(chosen)\\n'; }; am() { echo opened >&2; }\n"
        return (try? Shell.run(URL(fileURLWithPath: "/bin/sh"), ["-c", guest + GuestHome.comeBack]))?.err.contains("opened") == true
    }
    let google = "com.google.android.apps.nexuslauncher/.NexusLauncherActivity", ours = "\(GuestHome.package)/.Home"
    expect(opens(front: google, chosen: ours), "ours takes the place of Android's own")
    expect(!opens(front: google, chosen: google), "not when somebody chose that one")
    expect(!opens(front: "com.ex.game/.Main", chosen: ours) && !opens(front: ours, chosen: ours), "nor over an app, or itself")
}

/// The home screen shows one of these as soon as it is on, wherever that was done.
func testBothListsOfUnneededAppsAreTheSame() {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let source = (try? String(contentsOf: root.appendingPathComponent("tools/gawport-home/AppList.java"), encoding: .utf8)) ?? ""
    let list = source.components(separatedBy: "UNNEEDED = Arrays.asList(").dropFirst().first?.components(separatedBy: ");").first ?? ""
    expect(Set(list.split(separator: "\"").map(String.init).filter { $0.hasPrefix("com.") }) == GuestHome.unneeded, "the home screen knows the apps that are off: \(list)")
}

/// The question named "Personal Safety" on a device that says "Keselamatan", and apps that were off already.
func testTheQuestionNamesTheAppsAsTheDeviceDoes() {
    let device = Instance(id: "77", name: "Asked", avdName: "gawport_77", port: 5690, cores: 4, memoryMB: 2048, width: 720, height: 1600, dpi: 320,
                          systemImage: "", device: "", createdAt: Date(), lastPid: 0)
    InstanceStore.shared.add(device)
    defer { InstanceStore.shared.remove(device.id) }
    func keep(_ apps: [GuestApp]) {
        let file = GawportPaths.support.appendingPathComponent("apps/\(device.avdName)/apps.json")
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (Data(#"{"state":"","apps":"#.utf8) + JSONEncoder().encode(apps) + Data("}".utf8)).write(to: file)
    }
    func app(_ package: String, _ name: String, isOff: Bool? = nil, isSystem: Bool = true) -> GuestApp { GuestApp(package: package, name: name, version: "1-1", isSystem: isSystem, isOff: isOff) }
    var text: String { GuestHome.whatGoesOff(on: device) }

    expect(["Gmail", "YT Music", "Safety"].allSatisfy(text.contains), "a device that never said its names gets the usual ones: \(text)")
    keep([app("com.ex.game", "Game", isSystem: false)])
    expect(text.contains("Safety"), "so does one whose helper failed: \(text)")
    let safety = app("com.google.android.apps.safetyhub", "Keselamatan"), maps = app("com.google.android.apps.maps", "Peta"), clock = app("com.google.android.deskclock", "Jam")
    keep([safety, maps, clock, app("com.google.android.gm", "Surat", isOff: true)])
    expect(text.contains("switches off Keselamatan and Peta."), "it names what is on as the device does, and nothing else: \(text)")
    InstanceStore.shared.update(device.id) { $0.keptOn = [maps.package] }
    expect(text.contains("switches off Keselamatan."), "nor what stays on: \(text)")
    keep([clock])
    expect(text == "All apps stay as they are.", "or says that nothing changes: \(text)")
}

func testHomeForAnOlderDevice() {
    let box = Sandbox.withHelper(), list = "Library/Application Support/Gawport/instances.json"
    box.file("all-packages", "package:com.google.android.gm\npackage:com.android.camera2\n")
    expect(box.ctl("home", "One").combined.contains("not running"), "it takes a device that runs")
    box.ctl("boot", "One", "--wait")
    let used = box.ctl("home", "One")
    expect(used.ok && box.exists("home-chosen") && box.read(list).contains("\"hasHome\" : true"), "somebody asks for it: \(used.combined)")
    expect(used.out.contains("Gmail") && used.out.contains("Nothing is deleted"), "and is told which apps are off now: \(used.out)")
    expect(box.read("off-packages") == "package:com.google.android.gm\n" && box.asked("set-wallpaper") == 1 && box.asked("use-wallpaper") == 0, "with the short list, and our wallpaper only where nobody chose one")

    let refused = box.ctl("app", "One", "com.android.camera2", "off")
    expect(!refused.ok && refused.combined.contains("com.android.camera2") && !box.read("off-packages").contains("camera"), "an app that others need stays on: \(refused.combined)")
    let opened = box.ctl("launch", "One", "com.google.android.gm")
    expect(opened.ok && box.read("off-packages").isEmpty, "opening an app that is off switches it on: \(opened.combined)")
    expect(box.ctl("home", "One").ok && box.read("off-packages").isEmpty, "and it stays on when somebody asks for the home screen again")
    box.ctl("app", "One", "com.google.android.gm", "off")
    expect(box.read("off-packages") == "package:com.google.android.gm\n", "and it can be switched off again")
    box.ctl("launch", "One", "com.ex.missing")
    expect(box.read("off-packages") == "package:com.google.android.gm\n", "an app that is not there changes nothing")

    box.setApps(appList([("com.google.android.gm", "Gmail", "1-1", "gm")], kind: "system other off"), state: "off")
    expect(box.ctl("apps", "One").out == "Gmail\tcom.google.android.gm\toff", "the list says which are off: \(box.ctl("apps", "One").out)")
    box.file("home-breaks")
    box.file("gawport-home.apk", "newer")
    expect(box.ctl("home", "One").combined.contains("did not take the home screen"), "and people are told when Android refuses")
    box.ctl("stop", "One")
}

/// `boot --wait` came back minutes after Android was ready when the helper hung.
func testReadyDoesNotWaitForTheWallpaper() {
    let box = Sandbox.withHelper()
    box.ctl("create", "New")
    box.file("helper-hangs")
    let start = Date(), booted = box.ctl("boot", "New", "--wait"), seconds = Date().timeIntervalSince(start)
    expect(booted.out.hasSuffix("ready") && seconds < 40, "Android is ready without it: \(Int(seconds)) s, \(booted.combined)")
    let life = "Library/Application Support/Gawport/lifecycle/gawport_2.json"
    expect(box.read(life).contains("bootCompletedAt") && !box.read(life).contains("settledAt"), "and not done yet: \(box.read(life))")
    box.ctl("stop", "New")
    // Whether it gets one or not.
    for isBroken in [true, false] {
        try? FileManager.default.removeItem(at: box.home.appendingPathComponent("helper-hangs"))
        if isBroken { box.file("helper-breaks", "no") } else { try? FileManager.default.removeItem(at: box.home.appendingPathComponent("helper-breaks")) }
        box.ctl("boot", "New", "--wait")
        expect(wait { box.read(life).contains("settledAt") }, "the watcher says when it is done with a new device: \(box.read(life))")
        box.ctl("stop", "New")
    }
}

func testWallpaperPicture() {
    for (width, height, length) in [(720, 1600, 0.44), (1600, 720, 0.28)] {
        let image = Wallpaper.image(width: width, height: height)
        guard image.width == width, image.height == height, let data = image.dataProvider?.data as Data? else { return expect(false, "it has the screen's size") }
        expect(data == Wallpaper.image(width: width, height: height).dataProvider?.data as Data?, "it is the same every time")
        /// The contrast of white text on what the home screen shows at this
        /// place. It shows the picture a tenth larger.
        func contrast(_ x: Double, _ y: Double) -> Double {
            func pixel(_ part: Double, of side: Int) -> Int { min(Int((0.5 + (part - 0.5) / 1.1) * Double(side)), side - 1) }
            let i = (pixel(y, of: height) * width + pixel(x, of: width)) * 4
            let c = (0..<3).map { pow(Double(data[i + $0]) / 255, 2.2) }
            return 1.05 / (0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2] + 0.05)
        }
        func lowest(_ rows: ClosedRange<Double>) -> Double {
            stride(from: rows.lowerBound, through: rows.upperBound, by: 0.002).flatMap { y in stride(from: 0.0, through: 1, by: 0.01).map { contrast($0, y) } }.min()!
        }
        let size = "\(width)x\(height)"
        expect(lowest(0...0.14) > 10 && lowest(0.31...1) > 10, "the date, the clock and the names of apps are readable on \(size): \(lowest(0...0.14)) \(lowest(0.31...1))")
        expect(lowest(0.14...0.21) > 4.5, "also in the light of the port: \(lowest(0.14...0.21))")
        expect(contrast(0.5, 0.24) < 2 && contrast(0.5 - length * 0.48, 0.24) < 2 && contrast(0.5 + length * 0.48, 0.24) < 2, "the port is lit")
        expect(contrast(0.5 - length * 0.6, 0.24) > 7 && contrast(0.5 + length * 0.6, 0.24) > 7, "and whole")
    }
}

/// PUBG Mobile ends at its start with the image's own OpenGL, so it has to find the other one there.
func testAGameGetsTheGraphicsThatItNeeds() {
    let box = Sandbox(), packages = "setting-angle_gl_driver_selection_pkgs", values = "setting-angle_gl_driver_selection_values"
    func list(_ file: String) -> String { box.read(file).trimmingCharacters(in: .whitespacesAndNewlines) }
    box.addInstance(1, name: "One")
    box.file("controls/com.ex.needs.json", #"{"usesAngle": true, "controls": []}"#)
    box.file("controls/com.ex.chosen.json", #"{"usesAngle": true, "controls": []}"#)
    box.file("controls/com.ex.plain.json", #"{"aspect": 2, "controls": []}"#)
    box.env = ["GAWPORT_CONTROLS": box.home.appendingPathComponent("controls").path]
    box.file(packages, "com.ex.chosen,com.ex.mine")
    box.file(values, "native,angle")
    func start() {
        try? FileManager.default.removeItem(at: box.home.appendingPathComponent("engine-args"))
        box.ctl("boot", "One")
        wait { box.ctl("status", "One").out.contains("phase:   ready") }
        wait(5) { list(packages).contains("needs") }
        box.ctl("stop", "One")
    }
    start()
    expect(list(packages) == "com.ex.chosen,com.ex.mine,com.ex.needs" && list(values) == "native,angle,angle",
           "it is there before the game is, and what somebody chose stays: \(list(packages)) \(list(values))")
    box.ctl("boot", "One", "--wait")
    box.ctl("graphics", "One", "com.ex.needs", "off")
    box.ctl("stop", "One")
    box.ctl("boot", "One", "--wait")
    usleep(1_500_000)
    expect(list(packages) == "com.ex.chosen,com.ex.mine" && list(values) == "native,angle", "switched off, it is not given again: \(list(packages))")
    box.ctl("graphics", "One", "com.ex.chosen", "on")
    expect(list(packages) == "com.ex.mine,com.ex.chosen" && list(values) == "angle,angle", "an app is in the lists once")
    box.ctl("graphics", "One", "com.ex.chosen", "off")
    box.ctl("graphics", "One", "com.ex.mine", "off")
    expect(!box.exists(packages) && !box.exists(values), "nothing is left behind")
    expect(!box.ctl("graphics", "One", "a'; reboot", "on").ok, "only a package is one")
    box.ctl("stop", "One")
    expect(OtherGraphics.pair(["a", "b"], ["angle"]).isEmpty, "Android ignores lists of unequal length")
}
