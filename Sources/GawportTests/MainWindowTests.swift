import AppKit
import SwiftUI
@testable import GawportApp
@testable import GawportCore

func testAndroidNames() {
    func image(_ release: String, _ kind: String = "google_apis_playstore") -> SystemImage { SystemImage(id: "system-images;android-\(release);\(kind);arm64-v8a")! }
    let names = ["36.1", "36", "35", "33", "32", "30", "28", "Baklava"].map { image($0).android }
    expect(names == ["16", "16", "15", "13", "12", "11", "9", "Baklava"], "releases have the number that people know: \(names)")
    let both = [image("37.2"), image("37.0"), image("36.1")]
    expect(both.map { $0.title(among: both) } == ["Android 17 (37.2) with the Play Store", "Android 17 (37.0) with the Play Store", "Android 16 with the Play Store"],
           "two that would read the same are told apart")
    expect(ResolutionPreset.all.allSatisfy { $0.title != $0.label && !$0.title.contains("720x") }, "every screen has a name for people")
}

private func app(_ name: String, _ package: String, isSystem: Bool = false, isGame: Bool? = false, isOff: Bool? = nil) -> GuestApp {
    var fields: [String: Any] = ["package": package, "name": name, "version": "1", "isSystem": isSystem]
    fields["isGame"] = isGame
    fields["isOff"] = isOff
    return try! JSONDecoder().decode(GuestApp.self, from: JSONSerialization.data(withJSONObject: fields))
}

@MainActor
func testAppGroups() {
    func system(_ packages: String...) -> [GuestApp] { packages.map { app($0, $0, isSystem: true) } }
    func names(_ apps: [GuestApp]) -> [String] { apps.map(\.package) }
    let google = system("com.android.chrome", "com.android.settings", "com.android.vending", "com.google.android.documentsui", "com.google.android.gm", "com.google.android.youtube")
    let all = AppGrid.groups([app("Balap", "com.ex.racing")] + google, matching: "")
    expect(names(all.own) == ["com.ex.racing"], "what somebody installed comes first: \(names(all.own))")
    expect(names(all.needed) == ["com.android.vending", "com.android.chrome", "com.google.android.documentsui", "com.android.settings"], "then the store, the browser, the files and the settings: \(names(all.needed))")
    expect(names(all.rest) == ["com.google.android.gm", "com.google.android.youtube"], "and the rest of Android's own is apart: \(names(all.rest))")

    let plain = AppGrid.groups(system("com.android.documentsui", "com.android.gallery3d", "com.android.settings"), matching: "")
    expect(names(plain.needed) == ["com.android.documentsui", "com.android.settings"] && names(plain.rest) == ["com.android.gallery3d"], "an image without the Play Store has fewer: \(names(plain.needed))")
    let two = AppGrid.groups(system("com.google.android.apps.nbu.files", "com.google.android.documentsui"), matching: "")
    expect(names(two.needed) == ["com.google.android.documentsui"] && names(two.rest) == ["com.google.android.apps.nbu.files"], "of two for files, one is enough: \(names(two.needed))")
    let quiet = AppGrid.groups([app("Gmail", "com.google.android.gm", isSystem: true, isOff: true), app("Kamera", "com.android.camera2", isSystem: true)], matching: "")
    expect(quiet.rest.map(\.name) == ["Kamera", "Gmail"], "the ones that are switched off are at the end")
    let own = AppGrid.groups([app("Chrome", "com.android.chrome")], matching: "")
    expect(own.needed.isEmpty && names(own.own) == ["com.android.chrome"], "a browser that somebody installed is theirs")
}

@MainActor
func testAppFilter() {
    let apps = [app("Balap", "com.ex.racing"), app("Kamera", "com.ex.camera", isSystem: true), app("Café", "com.ex.food"), app("Setelan", "com.android.settings", isSystem: true)]
    let all = AppGrid.groups(apps, matching: " ")
    expect(all.own.map(\.name) == ["Balap", "Café"] && all.needed.map(\.name) == ["Setelan"] && all.rest.map(\.name) == ["Kamera"], "without words, everything is there")
    expect(AppGrid.groups(apps, matching: "CAFE").own.map(\.name) == ["Café"], "capitals and accents do not matter")
    let camera = AppGrid.groups(apps, matching: "camera")
    expect(camera.own.isEmpty && camera.needed.isEmpty && camera.rest.map(\.name) == ["Kamera"], "the package counts too, for a name in another language")
    expect(AppGrid.groups(apps, matching: "setel").needed.map(\.name) == ["Setelan"], "and every group is searched")
    expect(AppGrid.groups(apps, matching: "chess").isEmpty, "and nothing is found when nothing fits")
}

@MainActor
func testAppActions() {
    let game = app("Game", "com.ex.game", isGame: true), notes = app("Notes", "com.ex.notes"), clock = app("Clock", "com.android.clock", isSystem: true)
    expect(AppGrid.actions(for: game, isReady: true) == [.open, .close, .frameRate, .graphics, .copyPackage, .uninstall], "a game has them all")
    expect(!AppGrid.actions(for: notes, isReady: true).contains(.frameRate), "Android sets the frame rate of games only")
    expect(AppGrid.actions(for: notes, isReady: true) == [.open, .close, .noFrameRate, .graphics, .copyPackage, .uninstall], "and the menu says so")
    expect(!AppGrid.actions(for: clock, isReady: true).contains(.noFrameRate), "but not on each of Android's own apps")
    let unknown = app("Unknown", "com.ex.unknown", isGame: nil)
    expect(AppGrid.actions(for: unknown, isReady: true).contains(.frameRate), "but it is offered for all while nobody knows which are games")
    expect(!AppGrid.actions(for: clock, isReady: true).contains(.uninstall), "what came with Android cannot be uninstalled")
    let mail = "com.google.android.gm"
    expect(AppGrid.actions(for: app("Gmail", mail, isSystem: true), isReady: true).last == .switchOff && !AppGrid.actions(for: clock, isReady: true).contains(.switchOff), "but switched off, unless other apps rely on it")
    expect(AppGrid.actions(for: app("Gmail", mail, isSystem: true, isOff: true), isReady: true) == [.open, .copyPackage], "one that is off can be opened, which switches it on")
    expect(AppGrid.actions(for: game, isReady: false) == [.open, .copyPackage], "a stopped device can only be opened with it")
}

func testArrowKeysInTheGrid() {
    // Five apps, and three behind a row that is open, in rows of four:  0 1 2 3 / 4 / 5 / 6 7 8
    func open(_ step: GridStep, _ from: Int) -> Int { step.from(from, groups: [5, 1, 3], columns: 4) }
    expect(open(.down, 4) == 5 && open(.down, 5) == 6 && open(.up, 8) == 5, "the row that opens the rest is a stop on the way")
    let closed = GridStep.down.from(4, groups: [5, 1, 0], columns: 4), edge = GridStep.down.from(5, groups: [5, 1, 0], columns: 4)
    expect(closed == 5 && edge == 5, "and the last one while it is closed")
    // Without the row, as in a filtered list:  0 1 2 3 / 4 / 5 6 7
    func go(_ step: GridStep, _ from: Int) -> Int { step.from(from, groups: [5, 3], columns: 4) }
    expect(go(.down, 2) == 4 && go(.down, 4) == 5 && go(.up, 7) == 4 && go(.up, 4) == 0, "up and down go through both groups")
    expect(go(.right, 3) == 4 && go(.left, 5) == 4, "left and right go on in the next row")
    expect(go(.left, 0) == 0 && go(.right, 7) == 7 && go(.up, 1) == 1 && go(.down, 6) == 6, "and nothing goes over an edge")
}

/// The device keeps its proportions, and leaves room for its apps in every window that is allowed.
func testStagePlan() {
    for area in stageAreas {
        for panel in [CGSize(width: 720, height: 1600), CGSize(width: 1600, height: 720), CGSize(width: 2560, height: 1600), CGSize(width: 1080, height: 1080)] {
            let plan = StagePlan(panel, in: area), screen = plan.device.screen, size = plan.device.sizeOnPort
            expect(abs(screen.width / panel.width - screen.height / panel.height) * max(panel.width, panel.height) <= 1.5, "\(panel) keeps its shape in \(area): \(screen)")
            expect(plan.isBeside == (panel.height > panel.width) && size.width <= area.width && size.height <= area.height, "\(panel) fits into \(area): \(size)")
            expect(plan.isBeside ? area.width - size.width > 220 : area.height - size.height > 220, "and leaves room in \(area): \(size)")
        }
    }
}

/// The main window with these devices, laid out and never shown.
@MainActor
private func window(_ model: AppModel) -> NSWindow {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let host = NSHostingController(rootView: MainView().environmentObject(model)), window = NSWindow(contentViewController: host)
    window.isReleasedWhenClosed = false
    window.setContentSize(CGSize(width: 760, height: 480))
    window.layoutIfNeeded()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
    return window
}

@MainActor
private func listView(in window: NSWindow) -> NSTableView? {
    func find(_ view: NSView) -> NSTableView? { view as? NSTableView ?? view.subviews.lazy.compactMap(find).first }
    return find(window.contentView!)
}

private func device(_ id: Int, _ name: String) -> Instance {
    Instance(id: String(id), name: name, avdName: "gawport_\(id)", port: 5570 + 2 * id, cores: 4, memoryMB: 4096, width: 720, height: 1600, dpi: 320,
             systemImage: "", device: "", createdAt: Date(), lastPid: 0)
}

/// Two lines are enough to tell devices apart, and the rest is one hover away.
@MainActor
func testLongNames() {
    func height(_ name: String) -> CGFloat { NSHostingView(rootView: DeviceTitle(name: name).frame(width: 360)).fittingSize.height }
    let one = height("Pixel"), long = String(repeating: "Second account for the weekend raid ", count: 6)
    expect(height(long) > one * 1.1 && height(long) < one * 2.5, "a long name gets smaller, and then takes two lines: \(height(long)), one is \(one)")
    expect(height(String(repeating: "Pneumonoultramicroscopic", count: 9)) == height(long), "a long word too")
}

/// The note about a deleted device lies on top of the list, so the list has to end above it.
@MainActor
func testEveryRowCanBeReached() {
    let many = (1...30).map { device($0, "Device \($0)") }
    /// How far above the window's lower edge the last row ends once the list is scrolled down.
    func room(_ deleted: Engine.TrashRecord?) -> CGFloat? {
        let window = window(AppModel(showing: many, deleted: deleted))
        defer { window.close() }
        guard let list = listView(in: window), list.numberOfRows > 30 else { return nil }
        // The heights of rows further down are only a guess until they were seen.
        for _ in 0..<8 {
            list.scrollToEndOfDocument(nil)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        return list.convert(list.rect(ofRow: list.numberOfRows - 1), to: nil).minY
    }
    let without = room(nil), with = room(Engine.TrashRecord(instance: device(31, "Gone"), avdTrash: URL(fileURLWithPath: "/"), iniTrash: nil))
    expect(without != nil && with ?? 0 >= 50, "the last row ends above the note: \(String(describing: with)), without one \(String(describing: without))")
}

/// The blue ring around the filter was the first thing to be seen, and the arrow keys did not go through the devices.
@MainActor
func testTheFilterWaitsToBeAsked() async {
    let desk = Desk(), apps = (1...20).map { #"{"package": "com.ex.app\#($0)", "name": "App \#($0)", "version": "1", "isSystem": false}"# }
    desk.box.addInstance(13, name: "Thirteen")
    desk.box.file("Library/Application Support/Gawport/apps/gawport_13/apps.json", #"{"state": "", "apps": [\#(apps.joined(separator: ","))]}"#)
    let model = desk.open(), window = window(model)
    model.selection = "13"
    // Where the keyboard goes is settled when a window comes to the screen, so this one is behind the desktop.
    window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
    window.orderFrontRegardless()
    _ = await desk.wait(0.5) { false }
    func filter(in view: NSView) -> NSSearchField? { view as? NSSearchField ?? view.subviews.lazy.compactMap(filter).first }
    let field = filter(in: window.contentView!)
    expect(field != nil, "there are enough apps for a filter")
    expect(window.firstResponder === listView(in: window), "the list of devices has the keyboard: \(String(describing: window.firstResponder))")
    window.makeFirstResponder(field)
    expect(field?.currentEditor() != nil, "a click on the filter gives it the keyboard")
    window.close()
    await desk.leave(model)
}

// MARK: VoiceOver

/// What VoiceOver finds in a view, as "role: label, value". SwiftUI answers to the messages, but not to
/// the protocol that belongs to them.
/// Buttons with these names are pressed, in this order, and `then` gets what is there afterwards.
@MainActor
func spoken(_ view: some View, _ size: CGSize = CGSize(width: 760, height: 480), pressing names: [String] = [], then: (([String]) -> Void)? = nil) -> [String] {
    NSApplication.shared.setActivationPolicy(.prohibited)
    // What VoiceOver does first. Without it SwiftUI does not describe its views.
    NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
    let window = NSWindow(contentViewController: NSHostingController(rootView: view))
    window.isReleasedWhenClosed = false
    window.setContentSize(size)
    window.layoutIfNeeded()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
    defer { window.close() }
    func ask(_ element: NSObject, _ what: String) -> Any? {
        let selector = NSSelectorFromString("accessibility" + what)
        return element.responds(to: selector) ? element.perform(selector)?.takeUnretainedValue() : nil
    }
    var found: [String] = [], buttons: [String: NSObject] = [:]
    func walk(_ element: NSObject) {
        let words = ["Label", "Title", "Value", "ValueDescription"].compactMap { ask(element, $0) as? String }.filter { !$0.isEmpty }
        if ask(element, "Role") as? String == "AXButton" { words.first.map { buttons[$0] = element } }
        if !words.isEmpty { found.append("\((ask(element, "Role") as? String ?? "").replacingOccurrences(of: "AX", with: "")): " + words.joined(separator: ", ")) }
        (ask(element, "Children") as? [NSObject])?.forEach(walk)
        // A list makes its rows when they are looked at.
        if let list = element as? NSTableView { (0..<list.numberOfRows).compactMap { list.view(atColumn: 0, row: $0, makeIfNecessary: true) }.forEach(walk) }
    }
    // With the toolbar.
    walk(window.contentView!.superview!)
    for name in names { _ = buttons[name]?.perform(NSSelectorFromString("accessibilityPerformPress")) }
    guard let then else { return found }
    let first = found
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
    (found, buttons) = ([], [:])
    walk(window.contentView!.superview!)
    then(found)
    return first
}

@MainActor
func testVoiceOverOnThePort() {
    for (state, words) in [(PortState.stopped, "Stopped"), (.filling(0.6), "In progress, 60%"), (.running, "Running"), (.asking, "Needs your permission"), (.failed, "Failed")] {
        let found = spoken(Port(state: state).padding(), CGSize(width: 200, height: 60))
        expect(found.count == 1 && found[0].hasSuffix(": " + words), "a port says “\(words)”: \(found)")
    }
}

@MainActor
func testVoiceOverOnTheStage() {
    let milestones = BootMilestones(spawnedAt: Date(), grpcReadyAt: Date(), adbReadyAt: Date())
    func live(_ phase: InstancePhase, _ failure: LaunchFailure? = nil) -> AppModel.Live {
        .init(isRunning: failure == nil, life: LifecycleSnapshot(avd: "", phase: phase, milestones: milestones, failure: failure))
    }
    for (state, stage, row) in [(live(.booting), "Button: Open Pixel, Starting, 60%", "Pixel, Starting"), (live(.ready), "Button: Open Pixel, Running", "Pixel, Running"),
                                (live(.failed, LaunchFailure(kind: .engineExited, message: "")), "Button: Start Pixel, Could not start", "Pixel, Could not start")] {
        let found = spoken(MainView().environmentObject(AppModel(showing: [device(1, "Pixel"), device(2, "Racing")], live: ["1": state])))
        expect(found.contains(stage), "the device on the stage says “\(stage)”: \(found)")
        expect(found.contains { $0.hasSuffix(": " + row) }, "and its row “\(row)”: \(found)")
        expect(["New Device", "Details", "Actions"].allSatisfy { name in found.contains { $0.contains("Button: \(name)") } }, "every button in the toolbar has a name: \(found)")
    }
}

@MainActor
func testVoiceOverOnTheApps() {
    let apps = [app("Balap", "com.ex.racing"), app("Clock", "com.android.clock", isSystem: true), app("Settings", "com.android.settings", isSystem: true)]
    func found(_ apps: [GuestApp], filter: String = "") -> [String] {
        spoken(AppGrid(instance: device(1, "Pixel"), apps: apps, isReady: true, filter: .constant(filter)).environmentObject(AppModel(showing: [])))
    }
    expect(found(apps) == ["Button: Balap", "Button: Settings", "Button: Came with Android, collapsed"], "apps have their names, and Android's own are behind a row: \(found(apps))")
    let bare = found([apps[1]])
    expect(bare.contains("Button: Clock") && bare.contains("Button: Came with Android, expanded"), "the row is open when there is nothing else to see: \(bare)")
    let many = apps + (1...12).map { app("App \($0)", "com.ex.app\($0)") }
    expect(found(many, filter: "clock") == ["Button: Clock"], "the filter finds what is behind the row: \(found(many, filter: "clock"))")
}

/// Opened once, the row stays open for that device and for no other.
@MainActor
func testTheRowOfAppsIsRemembered() async {
    let desk = Desk()
    for id in [11, 12] {
        desk.box.addInstance(id, name: "Device \(id)")
        desk.box.file("Library/Application Support/Gawport/apps/gawport_\(id)/apps.json", """
        {"state": "", "apps": [{"package": "com.android.settings", "name": "Settings", "version": "1", "isSystem": true},
                               {"package": "com.android.clock", "name": "Clock", "version": "1", "isSystem": true}]}
        """)
    }
    var model = desk.open()
    func look(_ id: String, pressing names: [String] = []) -> (before: [String], after: [String]) {
        var after: [String] = []
        model.selection = id
        let before = spoken(MainView().environmentObject(model), pressing: names, then: { after = $0 })
        return (before, after)
    }
    let first = look("11", pressing: ["Came with Android"])
    expect(first.before.contains("Button: Settings") && !first.before.contains("Button: Clock"), "a clock is not in the way: \(first.before)")
    expect(first.after.contains("Button: Clock") && first.after.contains("Button: Came with Android, expanded"), "a press opens the row in place: \(first.after)")
    model = desk.open()
    expect(look("11").before.contains("Button: Clock"), "it is open when Gawport opens again")
    expect(!look("12").before.contains("Button: Clock"), "and closed for another device")
    _ = look("11", pressing: ["Came with Android"])
    model = desk.open()
    expect(!look("11").before.contains("Button: Clock"), "closed again, it stays closed")
    await desk.leave(model)
}

/// The picture of the first run is a progress bar while something is on its way.
@MainActor
func testVoiceOverOnTheFirstRun() {
    let package = SdkPackage(id: "emulator", title: "", version: "1", bytes: 100, url: URL(fileURLWithPath: "/"), sha1: "", licenseID: "")
    func found(_ phase: Setup.Phase, _ arrived: Int64 = 0) -> [String] {
        let model = AppModel(showing: [], setup: Setup(showing: phase, packages: [package], arrived: arrived))
        return spoken(MainView().environmentObject(model))
    }
    let before = found(.ready), during = found(.installing("emulator", .downloading(40)), 40)
    expect(during.contains { $0.hasSuffix(": Download, 30%") }, "the port says how far it is, with the unpacking to come: \(during)")
    expect(!before.contains { $0.contains("%") } && before.contains("Heading: Android on this Mac"), "and before that it is only a picture: \(before)")
    expect(["Phone", "Landscape", "Tablet"].allSatisfy { during.contains("Button: " + $0) }, "the shapes of the first device have names: \(during)")
}

/// A cap at the edge of the picture was cut in half.
@MainActor
func testCapsStayInThePicture() {
    let picture = CGSize(width: 300, height: 640), caps = CGSize(width: 82, height: 82)
    func middle(_ x: Double, _ y: Double) -> CGPoint { CapSpot.middle(of: caps, for: .init(.button, keys: ["k"], x: x, y: y), in: picture) }
    expect(middle(0.5, 0.25) == CGPoint(x: 150, y: 160), "caps lie where they touch")
    expect(middle(0, 0.01) == CGPoint(x: 41, y: 41) && middle(1, 1) == CGPoint(x: 259, y: 599), "and at an edge as near as they fit")
}

// MARK: The real model with a stand-in engine

/// Everything the app does with a device, in the home of the tests. The windows are made and never shown.
@MainActor
private final class Desk {
    let box = Sandbox(home: FileManager.default.homeDirectoryForCurrentUser)

    init() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        for key in ["ANDROID_SDK_ROOT", "ANDROID_HOME"] { setenv(key, box.sdk.path, 1) }
    }

    func leave(_ model: AppModel) async {
        // A start that goes on would disturb the next test, whose device has the same number.
        _ = await wait { !model.instances.contains { model.isBusy($0) } }
        for instance in InstanceStore.shared.all { _ = try? Engine.delete(instance) }
        for player in model.players.values { player.close() }
        for key in ["ANDROID_SDK_ROOT", "ANDROID_HOME"] { unsetenv(key) }
    }

    func open(isSeen: Bool = true, setup: Setup? = nil) -> AppModel {
        let model = AppModel(setup: setup ?? Setup())
        model.show = { _ in }
        // As if its window were on the screen.
        model.isSeen = isSeen
        return model
    }

    /// Waits for what the model does on its own.
    func wait(_ seconds: Double = 20, until isTrue: () -> Bool) async -> Bool {
        for _ in 0..<Int(seconds * 20) {
            if isTrue() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return isTrue()
    }

    /// Its engine ends without a click on Stop. The file with its number goes too, or adb would answer for the
    /// next one before it is there.
    func end(_ device: Instance, _ signal: Int32) {
        EngineProcess.pid(of: device).map { _ = kill($0, signal) }
        try? FileManager.default.removeItem(at: box.home.appendingPathComponent("engine-pid"))
    }

    /// How many screenshots Android was asked for.
    var pictures: Int { adbLog.components(separatedBy: "screencap").count }
    var adbLog: String { (try? String(contentsOf: box.home.appendingPathComponent("adb-log"), encoding: .utf8)) ?? "" }
}

/// After the download came a form, then Boot, then Open Player. Here the window itself has to notice the end.
@MainActor
func testFirstDeviceStartsByItself() async {
    let desk = Desk()
    let files = FileManager.default, elsewhere = desk.box.home.appendingPathComponent("not-yet")
    try? files.moveItem(at: desk.box.sdk, to: elsewhere)
    let package = SdkPackage(id: "emulator", title: "", version: "1", bytes: 100, url: URL(fileURLWithPath: "/"), sha1: "", licenseID: "")
    let setup = Setup(showing: .installing("emulator", .unpacking(0.9)), packages: [package], arrived: 100)
    let model = desk.open(setup: setup), window = window(model)
    expect(model.needsSetup && model.instances.isEmpty, "a new Mac has nothing to start")
    model.firstDevice.shape = .landscape
    model.firstDevice.name = "  "
    expect(model.firstDevice.chosenName == "Phone", "a device has a name even when nobody gave it one")
    model.firstDevice.name = " Balap "
    model.setupFinished()
    expect(model.needsSetup && model.instances.isEmpty, "nothing is made before Android is there")
    try? files.moveItem(at: elsewhere, to: desk.box.sdk)
    setup.finish()
    let isOpen = await desk.wait { model.selected.map { model.players[$0.id] != nil } == true }
    let device = model.selected
    expect(!model.needsSetup && device?.name == "Balap" && device?.width == 1600 && device?.height == 720, "the device is the one that was named: \(String(describing: device))")
    expect(isOpen && model.sheet == nil && model.problem == nil, "it starts and opens without another click: \(model.problem?.message ?? "")")
    window.close()
    await desk.leave(model)
}

/// Whoever closed the window during the download found a spinner without an end behind it.
@MainActor
func testTheWindowWasClosedDuringTheDownload() async {
    let desk = Desk(), files = FileManager.default, elsewhere = desk.box.home.appendingPathComponent("not-yet")
    try? files.moveItem(at: desk.box.sdk, to: elsewhere)
    let model = desk.open(setup: Setup(showing: .done))
    expect(model.needsSetup, "it is not looked at again before the window is back")
    try? files.moveItem(at: elsewhere, to: desk.box.sdk)
    let window = window(model), isMade = await desk.wait { !model.needsSetup && model.selected != nil }
    expect(isMade, "the first device is made once the window is back")
    window.close()
    await desk.leave(model)
}

@MainActor
func testStartOpensTheWindow() async {
    let desk = Desk()
    desk.box.addInstance(1, name: "One")
    let booting = desk.box.file("booting"), model = desk.open()
    guard let device = model.instances.first else { return expect(false, "the device is listed") }
    model.start(device)
    expect(model.port(of: device) == .filling(0) && model.word(for: device) == "Starting", "a click is answered at once")
    let answers = await desk.wait { model.port(of: device) == .filling(0.6) }
    expect(answers && model.players.isEmpty, "while Android starts, the port shows the step and no window opens: \(model.port(of: device))")
    try? FileManager.default.removeItem(at: booting)
    let isOpen = await desk.wait { model.players[device.id] != nil }
    expect(isOpen && model.state(of: device).isReady && model.port(of: device) == .running, "the window opens once Android is ready")

    model.players[device.id]?.close()
    let isClosed = model.players[device.id] == nil
    _ = await desk.wait(2.5) { false }
    expect(isClosed && model.players.isEmpty, "a window that was closed stays closed")
    model.stop(device)
    expect(model.port(of: device) == .stopped && model.word(for: device) == "Stopping", "a stop is answered at once too")
    let isStopped = await desk.wait { !model.isBusy(device) && !model.state(of: device).isRunning }
    let word = model.word(for: device)
    expect(isStopped && word == "Stopped", "and ends: \(isStopped) \(word)")

    desk.box.file("booting")
    model.start(device)
    _ = await desk.wait { model.port(of: device) == .filling(0.6) }
    model.stop(device)
    _ = await desk.wait { !model.isBusy(device) }
    _ = await desk.wait(2.5) { false }
    expect(model.players.isEmpty && !model.state(of: device).isRunning, "a start that was stopped opens nothing")
    try? FileManager.default.removeItem(at: booting)
    await desk.leave(model)
}

@MainActor
func testAppOnAStoppedDevice() async {
    let desk = Desk()
    desk.box.addInstance(2, name: "Two")
    let model = desk.open(), game = app("Game", "com.ex.game")
    guard let device = model.instances.first(where: { $0.id == "2" }) else { return expect(false, "the device is listed") }
    model.open(game, on: device)
    expect(model.port(of: device) == .filling(0) && !desk.adbLog.contains("com.ex.game"), "a stopped device starts first")
    // `monkey` opened it too, and turned a rotated device upright.
    let isOpen = await desk.wait { desk.adbLog.contains("did: am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10200000 -n com.ex.game/.Main") }
    expect(isOpen && model.players[device.id] != nil && model.problem == nil, "then the app opens in its window")

    let missing = app("Gone", "com.ex.missing")
    model.open(missing, on: device)
    let isTold = await desk.wait { model.problem != nil }
    expect(isTold && model.problem?.title.contains("Gone") == true, "an app that does not open is named by its name: \(model.problem?.title ?? "nil")")

    model.stop(device)
    let cover = { model.players[device.id]?.surface.cover.rootView.content }
    expect(cover() == .stopping, "its window says that it stops: \(String(describing: cover()))")
    let isOff = await desk.wait { cover() == .stopped }
    expect(isOff, "and then that it is off: \(String(describing: cover()))")
    await desk.leave(model)
}

/// Files over a window, the way Finder brings them there.
@MainActor
private final class Drag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingDestinationWindow: NSWindow? = nil, draggingSource: Any? = nil, draggedImage: NSImage? = nil
    let draggingSourceOperationMask: NSDragOperation = [.copy, .link, .generic], draggingSequenceNumber = 1
    let draggingLocation = NSPoint.zero, draggedImageLocation = NSPoint.zero, springLoadingHighlight = NSSpringLoadingHighlight.none
    var draggingFormation = NSDraggingFormation.default, animatesToDestination = false, numberOfValidItemsForDrop = 1

    init(_ things: [NSPasteboardWriting]) {
        super.init()
        draggingPasteboard.writeObjects(things)
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

/// Only the first of several apps was installed, and what came along with an app was left out.
@MainActor
func testSeveralFilesAtOnce() async {
    let desk = Desk()
    desk.box.addInstance(1, name: "One")
    let model = desk.open(), files = ["one.apk", "bad.apk", "two.apk", "notes.txt"].map { desk.box.file($0) }
    guard let device = model.instances.first else { return expect(false, "the device is listed") }
    model.start(device)
    _ = await desk.wait { model.state(of: device).isReady && !model.isBusy(device) }
    model.take(files, on: device)
    let isDone = await desk.wait { desk.adbLog.contains("push \(files[3].path) /sdcard/Download/") && !model.isBusy(device) }
    expect(isDone && files[0...2].allSatisfy { desk.adbLog.contains("install -r \($0.path)") }, "every app is installed, and the rest goes to Downloads: \(desk.adbLog.suffix(500))")
    expect(model.problem?.message.contains("bad.apk") == true && model.problem?.message.contains("one.apk") == false, "it is told which one Android refused: \(model.problem?.message ?? "nil")")
    await desk.leave(model)
}

/// The home screen says that a file can be dragged into the window, and the window took none.
@MainActor
func testFilesDroppedOnTheDevicesWindow() async {
    let desk = Desk()
    desk.box.addInstance(1, name: "One")
    let booting = desk.box.file("booting"), model = desk.open(), files = ["one.apk", "two.apk", "notes.txt"].map { desk.box.file($0) }
    guard let device = model.instances.first else { return expect(false, "the device is listed") }
    model.start(device)
    model.openPlayer(device)
    guard let player = model.players[device.id], let window = player.window else { return expect(false, "its window opens") }
    let view = player.view, apps = Drag(files.map { $0 as NSURL }), words = Drag(["words" as NSString])
    defer { for drag in [apps, words] { drag.draggingPasteboard.releaseGlobally() } }
    var touches = 0, told: [String] = []
    model.tell = { problem, _ in told.append("\(problem.title): \(problem.message)") }
    /// What is said above the bar.
    var note: String? { view.subviews.compactMap { ($0 as? NSBox)?.subviews.flatMap { [$0] + $0.subviews }.lazy.compactMap { ($0 as? NSStackView)?.views.first as? NSTextField }.first }.first?.stringValue }
    view.surface.input.onTouch = { _, _, _, _ in touches += 1 }
    var isLit: Bool { view.subviews.contains { $0 is PassiveHost<DropHint> && !$0.isHidden && $0.frame == view.surface.frame } }
    _ = await desk.wait { model.port(of: device) == .filling(0.6) }
    expect(view.draggingEntered(apps) == [] && !isLit, "a device that is starting takes no file, and does not look as if it did")

    try? FileManager.default.removeItem(at: booting)
    _ = await desk.wait { model.state(of: device).isReady && !model.isBusy(device) }
    let hadKeys = window.firstResponder
    expect(view.registeredDraggedTypes.contains(.fileURL) && view.draggingUpdated(apps) == .copy && isLit, "once it is ready, it lights up under a file")
    view.draggingExited(apps)
    expect(!isLit, "and goes dark when the file leaves")
    // "Drop to install" was there for a photo too.
    for (files, words) in [([files[0]], "Drop to install"), ([files[2]], "Drop to copy to Downloads"), (files, "Drop to install apps and copy other files to Downloads")] {
        let drag = Drag(files.map { $0 as NSURL })
        _ = view.draggingEntered(drag)
        expect(view.dropHint.rootView.text == words, "it says what will happen: \(view.dropHint.rootView.text)")
        view.draggingExited(drag)
        drag.draggingPasteboard.releaseGlobally()
    }
    expect(view.draggingEntered(words) == [] && !isLit, "only files count")

    player.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification))
    expect(view.draggingEntered(apps) == .copy && isLit, "the same in full screen")
    expect(view.performDragOperation(apps) && !isLit, "the drop is taken")
    expect(view.draggingEntered(apps) == [] && note == "Installing 2 apps", "one at a time, and it says what it is doing: \(note ?? "nil")")
    let isDone = await desk.wait { desk.adbLog.contains("push \(files[2].path) /sdcard/Download/") && !model.isBusy(device) }
    expect(isDone && files[0...1].allSatisfy { desk.adbLog.contains("install -r \($0.path)") }, "all of them arrive, as from the main window: \(desk.adbLog.suffix(400))")
    expect(note == "Copied notes.txt to Downloads" && told.isEmpty, "and it says so where they were dropped: \(note ?? "nil") \(told)")
    expect(touches == 0 && window.firstResponder === hadKeys, "the game under it felt nothing, and keeps the keys: \(touches)")

    let bad = Drag([desk.box.file("bad.apk") as NSURL])
    defer { bad.draggingPasteboard.releaseGlobally() }
    expect(view.performDragOperation(bad), "the next one is taken")
    _ = await desk.wait { !told.isEmpty }
    expect(told.first?.hasPrefix("Could not install bad.apk: ") == true && note == nil && model.problem == nil, "a refusal is told once, and there: \(told) \(note ?? "nil")")
    await desk.leave(model)
}

/// A stopped phone was a black box.
@MainActor
func testLastPicture() async {
    let desk = Desk()
    desk.box.addInstance(3, name: "Three")
    let png = NSBitmapImageRep(cgImage: Wallpaper.image(width: 72, height: 160)).representation(using: .png, properties: [:])!
    try? png.write(to: desk.box.home.appendingPathComponent("screen.png"))
    var model = desk.open(isSeen: false)
    guard let device = model.instances.first(where: { $0.id == "3" }) else { return expect(false, "the device is listed") }
    model.selection = device.id
    expect(model.state(of: device).picture == nil && model.word(for: device) == "New", "a new device has no picture")
    model.start(device)
    _ = await desk.wait { model.state(of: device).isReady }
    let before = desk.pictures
    // Longer than the time from one picture to the next.
    _ = await desk.wait(4) { false }
    expect(desk.pictures == before, "nobody can see the window, so Android is not asked for pictures")
    model.isSeen = true
    let isLive = await desk.wait { model.state(of: device).picture?.png == png }
    expect(isLive && model.state(of: device).picture?.image.size == CGSize(width: 72, height: 160), "a running one shows its screen")
    model.stop(device)
    let isStopped = await desk.wait { !model.isBusy(device) && !model.state(of: device).isRunning }
    expect(isStopped && model.state(of: device).picture?.png == png, "it stays after the stop")
    model = desk.open()
    let isBack = await desk.wait { model.state(of: device).picture?.png == png }
    expect(isBack, "and is there when Gawport opens again")

    var sharper = try! InstancePreferences.load(device)
    sharper.cores = 2
    try? model.updateHardware(of: device, to: sharper, driver: .automatic)
    expect(model.state(of: device).picture != nil, "more power does not change how it looks")
    let wide = FirstDevice.Shape.landscape.hardware
    try? model.updateHardware(of: device, to: wide, driver: .automatic)
    expect(model.state(of: device).picture == nil && model.instances.last?.width == 1600, "another screen does")
    try? png.write(to: GawportPaths.support.appendingPathComponent("pictures/gawport_3.png"))

    model.delete(device)
    _ = await desk.wait { !model.isBusy(device) }
    let left = (try? FileManager.default.contentsOfDirectory(atPath: GawportPaths.support.appendingPathComponent("pictures").path)) ?? []
    expect(left.isEmpty && !model.instances.contains { $0.id == device.id }, "a deleted device takes its picture with it: \(left)")
    LastPicture.keep(png, of: device)
    expect(LastPicture.load(device) == nil, "also one that was on its way, or the next device would get its face")
    var next = device
    next.createdAt = Date()
    InstanceStore.shared.add(next)
    LastPicture.keep(png, of: device)
    expect(LastPicture.load(next) == nil, "even when that one is there already, with the same number")
    LastPicture.keep(png, of: next)
    expect(LastPicture.load(next) == png, "its own is kept")
    LastPicture.forget(next)
    await desk.leave(model)
}

/// Switched off from its own menu, a device was remembered by "Power off".
@MainActor
func testThePictureFromBeforeThePowerMenu() async {
    let desk = Desk()
    func screen(_ width: Int) -> Data {
        let png = NSBitmapImageRep(cgImage: Wallpaper.image(width: width, height: 160)).representation(using: .png, properties: [:])!
        try? png.write(to: desk.box.home.appendingPathComponent("screen.png"))
        return png
    }
    desk.box.addInstance(6, name: "Six")
    let game = screen(72), model = desk.open()
    guard let device = model.instances.first(where: { $0.id == "6" }) else { return expect(false, "the device is listed") }
    model.selection = device.id
    model.start(device)
    let isLive = await desk.wait { model.state(of: device).picture?.png == game }
    expect(isLive, "it shows the game")
    for (file, text) in [("focus", "  mCurrentFocus=Window{d57578b u0 GlobalActionsDialogLite}\n"), ("shutdown", "0userrequested\n")] {
        desk.box.file(file, text)
        _ = screen(90)
        let asked = desk.pictures
        _ = await desk.wait { desk.pictures > asked + 1 }
        expect(model.state(of: device).picture?.png == game, "the menu, and what comes after it, is no picture of it")
    }
    // It goes without anybody's click on Stop, and in the middle of a look at it.
    desk.box.file("slow-screen")
    let asked = desk.pictures
    _ = await desk.wait { desk.pictures > asked }
    desk.end(device, SIGTERM)
    let isOff = await desk.wait { model.word(for: device) == "Stopped" }
    expect(isOff && LastPicture.load(device) == game, "and it is remembered by the game")
    for file in ["focus", "shutdown", "slow-screen", "screen.png"] { try? FileManager.default.removeItem(at: desk.box.home.appendingPathComponent(file)) }
    await desk.leave(model)
}

// MARK: Nothing is lost by a click

/// It switched nine apps off on a device in use, and said nothing about it.
@MainActor
func testTheHomeScreenAsksFirst() async {
    let desk = Desk()
    desk.box.addInstance(1, name: "One")
    let model = desk.open()
    guard let device = model.instances.first else { return expect(false, "the device is listed") }
    model.start(device)
    _ = await desk.wait { model.state(of: device).isReady && !model.isBusy(device) }
    let question = AppModel.Confirmation.useHome(device)
    _ = spoken(VStack { InstanceActions(model: model, instance: device) }, CGSize(width: 400, height: 900), pressing: ["Use Gawport's Home Screen…"])
    expect(model.confirmation?.id == question.id && !model.isBusy(device), "the click only asks: \(model.confirmation?.id ?? "nil")")
    expect(["Gmail", "Nothing is deleted", "switches it on again", "stay on"].allSatisfy(question.message.contains) && !question.isDestructive, "it says what happens to the apps: \(question.message)")
    model.confirm(question)
    let isTried = await desk.wait { !model.isBusy(device) && (model.problem != nil || model.results[device.id] != nil) }
    expect(isTried, "after a yes it is done")
    model.problem = nil
    await desk.leave(model)
}

/// "Force Stop" came where Stop had been, did not ask, and threw the saved state away: a double click was enough.
@MainActor
func testForceStopAsks() async {
    let one = device(1, "Pixel"), ready = AppModel.Live(isRunning: true, life: LifecycleSnapshot(avd: "", phase: .ready, milestones: BootMilestones()))
    func buttons(_ age: TimeInterval) -> (found: [String], model: AppModel) {
        let stop = AppModel.Operation(title: "Stopping", kind: .stop, startedAt: Date(timeIntervalSinceNow: -age), cancel: AppModel.CancelFlag())
        let model = AppModel(showing: [one], live: ["1": ready], operations: ["1": stop])
        return (spoken(MainView().environmentObject(model), pressing: ["Force Stop…"]), model)
    }
    let early = buttons(0), late = buttons(8)
    expect(!early.found.contains { $0.contains("Force") }, "right after the click on Stop, nothing else is there to click: \(early.found)")
    expect(late.found.contains("Button: Force Stop…"), "a stop that takes long can be forced: \(late.found)")
    expect(late.model.confirmation?.id == "force1" && late.model.operations["1"]?.cancel?.isSet == false, "but only after a yes")

    let desk = Desk()
    desk.box.addInstance(4, name: "Four")
    let slow = desk.box.file("slow-stop"), model = desk.open()
    guard let device = model.instances.first(where: { $0.id == "4" }) else { return expect(false, "the device is listed") }
    model.start(device)
    _ = await desk.wait { model.state(of: device).isReady }
    model.stop(device)
    _ = await desk.wait(3) { false }
    expect(model.isBusy(device) && model.state(of: device).isRunning, "the engine takes its time")
    model.confirmation = .forceStop(device)
    model.confirm(.forceStop(device))
    let isStopped = await desk.wait { !model.isBusy(device) && !model.state(of: device).isRunning }
    expect(isStopped, "after the yes it does not")
    expect(model.confirmation == nil, "and nobody is asked about a stop that is over")
    try? FileManager.default.removeItem(at: slow)
    await desk.leave(model)
}

/// After `gawport stop` in a terminal, the window took 14 s to say so, and then it said Running once more.
@MainActor
func testAStopElsewhereIsSeen() async {
    let desk = Desk()
    desk.box.addInstance(5, name: "Five")
    let model = desk.open()
    guard let device = model.instances.first(where: { $0.id == "5" }) else { return expect(false, "the device is listed") }
    model.start(device)
    _ = await desk.wait { model.players[device.id] != nil }
    let content = { model.players[device.id]?.surface.cover.rootView.content }
    // An Android that is being saved does not answer, and a look at it is under way: whether it is up, or for its picture.
    for (silence, question) in [("hung", "sys.boot_completed"), ("slow-screen", "screencap")] {
        func asked() -> Int { desk.adbLog.components(separatedBy: question).count }
        let file = desk.box.file(silence), before = asked()
        _ = await desk.wait { asked() > before }
        LifecycleStore.shared.stopping(device.avdName)
        let isSeen = await desk.wait(5) { model.word(for: device) == "Stopping" && content() == .stopping }
        expect(isSeen, "both windows say it within seconds: \(model.word(for: device)), \(String(describing: content()))")
        // It answers again before its engine is gone.
        try? FileManager.default.removeItem(at: file)
        let isBack = await desk.wait(5) { model.word(for: device) != "Stopping" }
        expect(!isBack && LifecycleStore.shared.snapshot(device.avdName).phase == .stopping, "and it stays that way: \(model.word(for: device))")
        LifecycleStore.shared.bootCompleted(device.avdName)
        _ = await desk.wait { model.word(for: device) == "Running" }
    }
    await desk.leave(model)
}

/// "Try Again" on a start that took too long ended an Android that may have been fine, and its saved state with it.
@MainActor
func testAStuckStartIsNotThrownAway() async {
    let desk = Desk()
    desk.box.addInstance(5, name: "Five")
    let booting = desk.box.file("booting"), model = desk.open()
    guard let device = model.instances.first(where: { $0.id == "5" }) else { return expect(false, "the device is listed") }
    model.selection = device.id
    model.start(device)
    _ = await desk.wait { model.port(of: device) == .filling(0.6) }
    let engine = desk.box.enginePid ?? 0
    LifecycleStore.shared.fail(device.avdName, .bootTimeout, "too long", by: engine)
    let isStuck = await desk.wait { model.isStuck(device) }
    let found = spoken(MainView().environmentObject(model), pressing: ["Try Again"])
    expect(isStuck && ["Open", "Try Again", "Start Fresh", "Show Log"].allSatisfy { found.contains("Button: \($0)") }, "it can be looked at first: \(found)")
    expect(model.confirmation?.id == "again5false" && !model.isBusy(device) && kill(engine, 0) == 0, "Try Again asks, and Android goes on meanwhile")
    model.actions(for: device).start(true)
    expect(model.confirmation?.id == "again5true" && kill(engine, 0) == 0, "so does Start Fresh")
    try? FileManager.default.removeItem(at: booting)
    model.confirm(.startAgain(device, isFresh: true))
    let isUp = await desk.wait { model.state(of: device).isReady && !model.isBusy(device) }
    expect(isUp && desk.box.enginePid != engine && kill(engine, 0) != 0, "after a yes it starts from scratch")

    model.useWallpaper(on: device)
    _ = await desk.wait { !model.isBusy(device) }
    expect(desk.adbLog.contains("Helper use-wallpaper") || model.problem != nil, "our wallpaper is there for whoever asks for it: \(model.problem?.message ?? "")")
    model.problem = nil
    await desk.leave(model)
}

/// What was seen before a stop flashed up after it.
@MainActor
func testAnOldLookIsNotShown() async {
    let desk = Desk()
    desk.box.addInstance(6, name: "Six")
    let model = desk.open()
    guard let device = model.instances.first(where: { $0.id == "6" }) else { return expect(false, "the device is listed") }
    model.selection = device.id
    model.start(device)
    _ = await desk.wait { model.state(of: device).isReady }
    let slow = desk.box.file("slow-screen"), before = desk.pictures
    let isLooking = await desk.wait { desk.pictures > before }
    model.stop(device)
    let isStopped = await desk.wait(2.5) { !model.isBusy(device) && !model.state(of: device).isRunning }
    var isBack = false
    _ = await desk.wait(4) { isBack = isBack || model.state(of: device).isRunning; return isBack }
    expect(isLooking && isStopped && !isBack, "a look from before the stop does not bring the device back")
    try? FileManager.default.removeItem(at: slow)
    await desk.leave(model)
}

/// Asking for a close look during another one lost its turn, and the picture came seconds later.
@MainActor
func testALookIsNotLost() {
    let model = AppModel(showing: [device(1, "Pixel"), device(2, "Racing")])
    model.selection = "2"
    expect(model.ticks == 0, "the next look is still a close one: \(model.ticks)")
}

/// Setup said that nothing was missing, and the start said that the engine is too old: nobody was told what to do.
@MainActor
func testAnOldEngineWasPicked() async {
    let desk = Desk(), files = FileManager.default
    desk.box.addInstance(7, name: "Seven")
    desk.box.file("old/emulator/source.properties", "Pkg.Revision=36.3.10\n")
    let old = desk.box.home.appendingPathComponent("old/emulator/emulator")
    try? files.linkItem(at: desk.box.sdk.appendingPathComponent("emulator/emulator"), to: old)
    var settings = GawportSettings.load()
    settings.enginePath = old.path
    try? settings.save()
    let model = desk.open()
    expect(!model.needsSetup, "a good engine is there, so there is nothing to download")
    guard let device = model.instances.first(where: { $0.id == "7" }) else { return expect(false, "the device is listed") }
    model.start(device)
    let isTold = await desk.wait { model.problem != nil }
    expect(isTold && model.problem?.message.contains("Settings") == true, "a start says where to choose it: \(model.problem?.message ?? "nil")")
    settings.enginePath = nil
    try? settings.save()
    await desk.leave(model)
}

/// Killed on its way up, a device was "Stopped" now and then, and always when it had been up.
@MainActor
func testAnEngineThatDiesIsAFailure() async {
    let desk = Desk()
    desk.box.addInstance(10, name: "Ten")
    let booting = desk.box.file("booting"), model = desk.open()
    guard let device = model.instances.first(where: { $0.id == "10" }) else { return expect(false, "the device is listed") }
    model.selection = device.id
    // Whoever sees it first: the watcher of the start, or a look of the app.
    for i in 1...4 {
        model.start(device)
        _ = await desk.wait { model.port(of: device) == .filling(0.6) }
        desk.end(device, SIGKILL)
        let isTold = await desk.wait { model.port(of: device) == .failed }
        _ = await desk.wait(1.5) { false }
        let failure = model.state(of: device).life.failure
        expect(isTold && model.port(of: device) == .failed && failure?.kind == .engineExited, "\(i): a start that ends too early has failed: \(model.word(for: device)), \(String(describing: failure))")
    }
    try? FileManager.default.removeItem(at: booting)
    model.start(device)
    _ = await desk.wait { model.players[device.id] != nil }
    desk.end(device, SIGKILL)
    let isTold = await desk.wait { model.port(of: device) == .failed }
    expect(isTold && model.word(for: device) == "Ended unexpectedly" && model.problem == nil, "one that was up says that it ended unexpectedly: \(model.word(for: device))")
    let content = { model.players[device.id]?.surface.cover.rootView.content }
    let isShown = await desk.wait { if case .failed(let failure, isRunning: false) = content() { failure.kind == .died } else { false } }
    expect(isShown, "in its window too: \(String(describing: content()))")
    let found = spoken(MainView().environmentObject(model))
    expect(["Start Again", "Show Log"].allSatisfy { found.contains("Button: \($0)") }, "with a way out: \(found)")

    model.start(device)
    _ = await desk.wait { model.state(of: device).isReady }
    // What an engine does that somebody closes: it saves, and says so.
    desk.end(device, SIGTERM)
    let isOff = await desk.wait { !model.state(of: device).isRunning }
    _ = await desk.wait(1.5) { false }
    expect(isOff && model.word(for: device) == "Stopped", "one that was closed has only stopped: \(model.word(for: device))")
    await desk.leave(model)
}

/// "Advanced" did not open for VoiceOver.
@MainActor
func testAdvancedOpensForVoiceOver() {
    for (view, title, row) in [(AnyView(InstanceForm(instance: nil)), "Advanced", "Refresh rate"),
                               (AnyView(DeviceTab(instance: device(1, "Pixel"), isReady: true)), "For testing", "Airplane mode")] {
        var opened: [String] = []
        let closed = spoken(view.environmentObject(AppModel(showing: [])), CGSize(width: 460, height: 900), pressing: [title], then: { opened = $0 })
        expect(closed.contains("Button: \(title), collapsed") && !closed.contains { $0.contains(row) }, "“\(title)” is closed at first: \(closed)")
        expect(opened.contains("Button: \(title), expanded") && opened.contains { $0.contains(row) }, "and a press opens it: \(opened)")
    }
}

/// After a cancel at 592 MB it said "2.4 GB to download" again.
@MainActor
func testACancelledDownloadSaysWhatIsLeft() {
    let package = SdkPackage(id: "emulator", title: "", version: "1", bytes: 2_400_000_000, url: URL(fileURLWithPath: "/"), sha1: "", licenseID: "")
    func found(_ arrived: Int64) -> String { spoken(Agreement(setup: Setup(showing: .ready, packages: [package], arrived: arrived))).joined(separator: "; ") }
    expect(found(0).contains("2.4 GB to download"), "before a download it says how much it is: \(found(0))")
    expect(found(592_000_000).contains("1.81 GB left to download"), "and later what is left: \(found(592_000_000))")
}

/// The same words came twice, in a dialog over the note that has the buttons.
@MainActor
func testAFailedStartIsToldOnce() async {
    let desk = Desk()
    desk.box.addInstance(8, name: "Eight")
    desk.box.addInstance(9, name: "Nine")
    let model = desk.open()
    guard let device = model.instances.first(where: { $0.id == "8" }) else { return expect(false, "the device is listed") }
    // Another program has its port.
    let other = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    (address.sin_family, address.sin_port, address.sin_addr.s_addr) = (sa_family_t(AF_INET), UInt16(device.grpcPort).bigEndian, inet_addr("127.0.0.1"))
    let isTaken = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(other, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0 && listen(other, 8) == 0
    defer { close(other) }
    model.selection = device.id
    model.start(device)
    _ = await desk.wait { !model.isBusy(device) }
    expect(isTaken && model.port(of: device) == .failed && model.state(of: device).life.failure?.kind == .portInUse, "the stage says that it failed: \(model.port(of: device))")
    expect(model.problem == nil, "and no dialog says it again: \(model.problem?.message ?? "")")
    let log = (try? String(contentsOf: device.logFile, encoding: .utf8)) ?? ""
    expect(log.contains("is used by another program"), "Show Log has the reason too: \(log.suffix(200))")
    model.selection = "9"
    model.start(device)
    _ = await desk.wait { !model.isBusy(device) }
    expect(model.problem?.message == LaunchFailure.portInUse, "one that is not on the stage needs the dialog: \(model.problem?.message ?? "nil")")
    await desk.leave(model)
}

// MARK: The sidebar

/// The selection is drawn by Gawport, and everything else is still the system's list.
@MainActor
func testTheSidebarIsStillAList() {
    let model = AppModel(showing: [device(1, "Pixel"), device(2, "Racing"), device(3, "Tablet")]), window = window(model)
    defer { window.close() }
    guard let list = listView(in: window) else { return expect(false, "there is a list") }
    expect(model.selection == "1" && list.selectionHighlightStyle == .none, "the system draws no selection of its own")
    window.makeFirstResponder(list)
    func press(_ key: Int, _ code: UInt16) {
        let text = String(UnicodeScalar(key)!)
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0, windowNumber: window.windowNumber,
                                           context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return }
        window.firstResponder?.keyDown(with: event)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    }
    press(NSDownArrowFunctionKey, 125)
    expect(model.selection == "2", "the arrow keys go from device to device: \(model.selection ?? "nil")")
    press(NSDownArrowFunctionKey, 125)
    press(NSUpArrowFunctionKey, 126)
    expect(model.selection == "2" && list.selectedRowIndexes.count == 1, "in both directions")

    let row = list.rect(ofRow: list.selectedRow), middle = list.convert(NSPoint(x: row.midX, y: row.midY), to: nil)
    let click = NSEvent.mouseEvent(with: .rightMouseDown, location: middle, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                   eventNumber: 0, clickCount: 1, pressure: 1)
    let titles = click.flatMap { list.menu(for: $0) }?.items.map { $0.title } ?? []
    expect(titles.contains("Start") && titles.contains("Rename…"), "a row has its menu: \(titles)")
}
