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

private func app(_ name: String, _ package: String, isSystem: Bool = false, isGame: Bool? = false) -> GuestApp {
    var fields: [String: Any] = ["package": package, "name": name, "version": "1", "isSystem": isSystem]
    fields["isGame"] = isGame
    return try! JSONDecoder().decode(GuestApp.self, from: JSONSerialization.data(withJSONObject: fields))
}

@MainActor
func testAppFilter() {
    let apps = [app("Balap", "com.ex.racing"), app("Kamera", "com.ex.camera", isSystem: true), app("Café", "com.ex.food")]
    let all = AppGrid.groups(apps, matching: " ")
    expect(all.own.map(\.name) == ["Balap", "Café"] && all.system.map(\.name) == ["Kamera"], "what somebody installed is apart from Android's own")
    expect(AppGrid.groups(apps, matching: "CAFE").own.map(\.name) == ["Café"], "capitals and accents do not matter")
    let camera = AppGrid.groups(apps, matching: "camera")
    expect(camera.own.isEmpty && camera.system.map(\.name) == ["Kamera"], "the package counts too, for a name in another language")
    let none = AppGrid.groups(apps, matching: "chess")
    expect(none.own.isEmpty && none.system.isEmpty, "and nothing is found when nothing fits")
}

@MainActor
func testAppActions() {
    let game = app("Game", "com.ex.game", isGame: true), notes = app("Notes", "com.ex.notes"), clock = app("Clock", "com.android.clock", isSystem: true)
    expect(AppGrid.actions(for: game, isReady: true) == [.open, .close, .frameRate, .copyPackage, .uninstall], "a game has them all")
    expect(!AppGrid.actions(for: notes, isReady: true).contains(.frameRate), "Android sets the frame rate of games only")
    let unknown = app("Unknown", "com.ex.unknown", isGame: nil)
    expect(AppGrid.actions(for: unknown, isReady: true).contains(.frameRate), "but it is offered for all while nobody knows which are games")
    expect(!AppGrid.actions(for: clock, isReady: true).contains(.uninstall), "what came with Android cannot be uninstalled")
    expect(AppGrid.actions(for: game, isReady: false) == [.open, .copyPackage], "a stopped device can only be opened with it")
}

func testArrowKeysInTheGrid() {
    // Five of one's own and three of Android's, in rows of four:  0 1 2 3 / 4 / 5 6 7
    func go(_ step: GridStep, _ from: Int) -> Int { step.from(from, groups: [5, 3], columns: 4) }
    expect(go(.down, 2) == 4 && go(.down, 4) == 5 && go(.up, 7) == 4 && go(.up, 4) == 0, "up and down go through both groups")
    expect(go(.right, 3) == 4 && go(.left, 5) == 4, "left and right go on in the next row")
    expect(go(.left, 0) == 0 && go(.right, 7) == 7 && go(.up, 1) == 1 && go(.down, 6) == 6, "and nothing goes over an edge")
}

/// The device keeps its proportions, and leaves room for its apps in every window that is allowed.
func testStagePlan() {
    for area in [CGSize(width: 444, height: 390), CGSize(width: 704, height: 592), CGSize(width: 1400, height: 1000)] {
        for panel in [CGSize(width: 720, height: 1600), CGSize(width: 1600, height: 720), CGSize(width: 2560, height: 1600), CGSize(width: 1080, height: 1080)] {
            let plan = StagePlan(panel, in: area)
            expect(abs(plan.screen.width / plan.screen.height - panel.width / panel.height) < 0.01, "\(panel) keeps its shape in \(area)")
            expect(plan.isBeside == (panel.height > panel.width) && plan.size.width <= area.width && plan.size.height <= area.height, "\(panel) fits into \(area): \(plan)")
            expect(plan.isBeside ? area.width - plan.size.width > 220 : area.height - plan.size.height > 220, "and leaves room in \(area): \(plan)")
        }
    }
}

/// Whether the model would work in the throwaway home that `testDelete` leaves the process with. The home
/// comes first: the paths are settled by the first question for them, and before that test for the real one.
private var isInThrowawayHome: Bool {
    FileManager.default.homeDirectoryForCurrentUser.path.contains("/gawport-home-") && GawportPaths.support.path.contains("/gawport-home-")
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

private func device(_ id: Int, _ name: String) -> Instance {
    Instance(id: String(id), name: name, avdName: "gawport_\(id)", port: 5570 + 2 * id, cores: 4, memoryMB: 4096, width: 720, height: 1600, dpi: 320,
             systemImage: "", device: "", createdAt: Date(), lastPid: 0)
}

/// Two lines are enough to tell devices apart, and the rest is one hover away.
@MainActor
func testLongNames() {
    func height(_ name: String) -> CGFloat { NSHostingView(rootView: DeviceTitle(name: name).frame(width: 360)).fittingSize.height }
    let one = height("Pixel"), long = String(repeating: "Second account for the weekend raid ", count: 6)
    expect(height(long) > one * 1.5 && height(long) < one * 2.5, "a long name takes two lines: \(height(long)), one is \(one)")
    expect(height(String(repeating: "Pneumonoultramicroscopic", count: 9)) == height(long), "a long word too")
}

/// The note about a deleted device lies on top of the list, so the list has to end above it.
@MainActor
func testEveryRowCanBeReached() {
    guard isInThrowawayHome else { return expect(false, "the window looks for apps in a throwaway home") }
    let many = (1...30).map { device($0, "Device \($0)") }
    /// How far above the window's lower edge the last row ends once the list is scrolled down.
    func room(_ deleted: Engine.TrashRecord?) -> CGFloat? {
        func find(_ view: NSView) -> NSTableView? { view as? NSTableView ?? view.subviews.lazy.compactMap(find).first }
        let window = window(AppModel(showing: many, deleted: deleted))
        defer { window.close() }
        guard let list = find(window.contentView!), list.numberOfRows > 30 else { return nil }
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

// MARK: The real model with a stand-in engine

/// Everything the app does with a device, in the throwaway home that `testDelete` leaves the process
/// with. The windows are made and never shown.
@MainActor
private final class Desk {
    let box: Sandbox
    private let before = ["HOME", "ANDROID_SDK_ROOT", "ANDROID_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }

    init?() {
        guard isInThrowawayHome else { expect(false, "devices are made in a throwaway home"); return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser
        NSApplication.shared.setActivationPolicy(.prohibited)
        box = Sandbox(home: home)
        // `testDelete` took this folder away, and it is only made once.
        try? FileManager.default.createDirectory(at: box.support.appendingPathComponent("lifecycle"), withIntermediateDirectories: true)
        for (key, path) in [("HOME", home.path), ("ANDROID_SDK_ROOT", box.sdk.path), ("ANDROID_HOME", box.sdk.path)] { setenv(key, path, 1) }
    }

    func leave(_ model: AppModel) async {
        for instance in model.instances { Engine.stop(instance, discardState: true) }
        for player in model.players.values { player.close() }
        for (key, value) in before { if let value { setenv(key, value, 1) } else { unsetenv(key) } }
    }

    func open() -> AppModel {
        let model = AppModel()
        model.show = { _ in }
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

    var adbLog: String { (try? String(contentsOf: box.home.appendingPathComponent("adb-log"), encoding: .utf8)) ?? "" }
}

/// After the download came a form, then Boot, then Open Player.
@MainActor
func testFirstDeviceStartsByItself() async {
    guard let desk = Desk() else { return }
    let files = FileManager.default, elsewhere = desk.box.home.appendingPathComponent("not-yet")
    try? files.moveItem(at: desk.box.sdk, to: elsewhere)
    let model = desk.open()
    expect(model.needsSetup && model.instances.isEmpty, "a new Mac has nothing to start")
    model.firstDevice.shape = .landscape
    model.firstDevice.name = "  "
    expect(model.firstDevice.chosenName == "Phone", "a device has a name even when nobody gave it one")
    model.firstDevice.name = " Balap "
    model.setupFinished()
    expect(model.needsSetup && model.instances.isEmpty, "nothing is made before Android is there")
    try? files.moveItem(at: elsewhere, to: desk.box.sdk)
    model.setupFinished()
    let isOpen = await desk.wait { model.selected.map { model.players[$0.id] != nil } == true }
    let device = model.selected
    expect(!model.needsSetup && device?.name == "Balap" && device?.width == 1600 && device?.height == 720, "the device is the one that was named: \(String(describing: device))")
    expect(isOpen && model.sheet == nil && model.problem == nil, "it starts and opens without another click: \(model.problem?.message ?? "")")
    await desk.leave(model)
}

@MainActor
func testStartOpensTheWindow() async {
    guard let desk = Desk() else { return }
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
    expect(isStopped && model.word(for: device) == "Stopped", "and ends")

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
    guard let desk = Desk() else { return }
    desk.box.addInstance(2, name: "Two")
    let model = desk.open(), game = app("Game", "com.ex.game")
    guard let device = model.instances.first(where: { $0.id == "2" }) else { return expect(false, "the device is listed") }
    model.open(game, on: device)
    expect(model.port(of: device) == .filling(0) && !desk.adbLog.contains("monkey"), "a stopped device starts first")
    let isOpen = await desk.wait { desk.adbLog.contains("monkey -p com.ex.game") }
    expect(isOpen && model.players[device.id] != nil && model.problem == nil, "then the app opens in its window")

    let missing = app("Gone", "com.ex.missing")
    model.open(missing, on: device)
    let isTold = await desk.wait { model.problem != nil }
    expect(isTold && model.problem?.title.contains("Gone") == true, "an app that does not open is named by its name: \(model.problem?.title ?? "nil")")
    await desk.leave(model)
}

/// A stopped phone was a black box.
@MainActor
func testLastPicture() async {
    guard let desk = Desk() else { return }
    desk.box.addInstance(3, name: "Three")
    let png = NSBitmapImageRep(cgImage: Wallpaper.image(width: 72, height: 160)).representation(using: .png, properties: [:])!
    try? png.write(to: desk.box.home.appendingPathComponent("screen.png"))
    var model = desk.open()
    guard let device = model.instances.first(where: { $0.id == "3" }) else { return expect(false, "the device is listed") }
    model.selection = device.id
    expect(model.state(of: device).picture == nil && model.word(for: device) == "New", "a new device has no picture")
    model.start(device)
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
    await desk.leave(model)
}
