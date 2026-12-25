import AppKit
import SwiftUI
@testable import GawportApp
@testable import GawportCore
import GawportGRPC
import GawportInput

/// A real player window, without an engine behind it. It is never shown, and does not depend on the screen
/// of the Mac: those that run CI have a low one.
@MainActor
private final class Player {
    let controller: PlayerWindowController, window: NSWindow, view: PlayerView, surface: PlayerSurface, chrome: PlayerChrome
    private(set) var touches = 0
    private(set) var isClosed = false

    init(_ id: Int, desktop: NSRect = NSRect(x: 0, y: 80, width: 1512, height: 869)) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        // What an earlier test made in its editor.
        try? FileManager.default.removeItem(at: GawportPaths.keymapFile("gawport_\(id)"))
        controller = PlayerWindowController(instance: Instance(
            id: String(id), name: "Player \(id)", avdName: "gawport_\(id)", port: 5670 + 2 * id, cores: 2, memoryMB: 2048,
            width: 720, height: 1600, dpi: 320, systemImage: "", device: "", createdAt: Date(), lastPid: 0), desktop: desktop)
        window = controller.window!
        view = window.contentView as! PlayerView
        (surface, chrome) = (view.surface, view.chrome)
        surface.input.onTouch = { [weak self] _, _, _, _ in self?.touches += 1 }
        controller.onClose = { [weak self] in self?.isClosed = true }
    }

    /// As wide as this, in the shape that the window gives itself.
    func resize(_ width: CGFloat) {
        let shape = surface.geometry.upright
        window.setContentSize(PlayerLayout(shape: CGSize(width: shape.width, height: shape.height)).content(width: width))
        view.layoutSubtreeIfNeeded()
    }

    /// Drags an edge or a corner the way macOS reports it.
    func drag(_ dx: CGFloat, _ dy: CGFloat, check: () -> Void) {
        let start = window.frame
        controller.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification))
        for part in [0.3, 0.7, 1] {
            let wanted = NSSize(width: start.width + (dx * part).rounded(), height: start.height + (dy * part).rounded())
            window.setFrame(NSRect(origin: start.origin, size: controller.windowWillResize(window, to: wanted)), display: false)
            check()
        }
        controller.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification))
    }

    /// What a key on the keyboard does in this window.
    func press(_ code: UInt16, _ characters: String) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, characters: characters,
                                              charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
        }
    }

    /// Clicks on one of the two sides of the control for the keys.
    func click(play: Bool) {
        chrome.keys.selectedSegment = play ? 1 : 0
        chrome.keys.sendAction(chrome.keys.action, to: chrome.keys.target)
    }

    var showsPlay: Bool { chrome.keys.selectedSegment == 1 }

    func has(_ title: String) -> Bool { controller.controlsMenu().items.contains { $0.title == title } }

    /// Picks an item of the game controls menu, or one of its submenu.
    func choose(_ title: String, _ name: String? = nil) {
        var item = controller.controlsMenu().items.first { $0.title == title }
        if let name { item = item?.submenu?.items.first { $0.title == name } }
        guard let item, let action = item.action else { return expect(false, "the menu has \(title)") }
        NSApp.sendAction(action, to: item.target, from: item)
    }

    /// Everything of the bar that can be clicked, and is there and not cut off.
    var shown: [NSControl] {
        func controls(in view: NSView) -> [NSControl] {
            view.subviews.flatMap { ($0 as? NSButton ?? $0 as? NSSegmentedControl).map { [$0] } ?? controls(in: $0) }
        }
        return controls(in: chrome).filter {
            !$0.isHiddenOrHasHiddenAncestor && chrome.bounds.contains($0.convert($0.bounds, to: chrome))
        }
    }
}

private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

/// A fixed pause is too short on a busy Mac, so this gives it up to 10 s.
@MainActor
private func wait(until isDone: () -> Bool) async {
    for _ in 0..<200 where !isDone() { await pause(0.05) }
}

/// A text that explains a failure could be selected, and a click on it took the keyboard from the game for good.
@MainActor
func testTheCoverLeavesTheKeyboard() {
    let player = Player(1), surface = player.surface
    player.view.layoutSubtreeIfNeeded()
    let middle = player.view.hitTest(NSPoint(x: surface.frame.midX, y: surface.frame.midY))
    expect(!surface.cover.isHidden && surface.cover.rootView.content == .waiting(0), "without a picture the window waits for one: \(surface.cover.rootView.content)")
    expect(middle === surface.cover && middle?.acceptsFirstResponder == false, "a click on it leaves the keyboard with the game: \(String(describing: middle))")
    player.controller.close()
}

/// The window was a blank page with "try again" on it, and no button to do that.
@MainActor
func testTheCoverHasAWayOut() {
    var done: [String] = []
    let actions = DeviceActions(start: { done.append($0 ? "fresh" : "again") }, stop: { done.append("stop") }, showLog: { done.append("log") })
    func press(_ content: PlayerCover.Content, _ names: [String]) -> [String] {
        done = []
        let found = spoken(PlayerCover(name: "Racing", content: content, actions: actions), CGSize(width: 700, height: 320), pressing: names)
        expect(names.allSatisfy { name in found.contains("Button: \(name)") }, "\(content) has \(names): \(found)")
        return done
    }
    let quit = LaunchFailure(kind: .engineExited, message: "dyld: Library not loaded")
    expect(press(.failed(quit, isRunning: false), ["Try Again", "Start Fresh", "Show Log"]) == ["again", "fresh", "log"], "a failed start can be tried again there: \(done)")
    expect(press(.refused, ["Stop", "Show Log"]) == ["stop", "log"], "a device without a picture can be stopped: \(done)")
    expect(press(.stopped, ["Start"]) == ["again"], "a stopped one can be started: \(done)")

    // The engine's own words are for the log.
    let player = Player(1), log = GawportPaths.logFile("gawport_1")
    try? GawportPaths.ensure()
    try? "INFO         | Started\n".write(to: log, atomically: true, encoding: .utf8)
    player.controller.refuse("Failed to open shared memory region: permission denied")
    expect(player.surface.cover.rootView.content == .refused && player.chrome.status.state == .failed, "a refused picture is told in our words")
    expect(wait { (try? String(contentsOf: log, encoding: .utf8))?.contains("permission denied") == true }, "and the reason is in the log")
    player.controller.close()
}

/// After a turn the old picture lay on its side for a second.
func testATurnHidesTheOldPicture() {
    /// Two bars and a few buttons, the way a panel shows them: `isTurned` once the device lies on its side.
    func glance(isTurned: Bool, _ width: Int = 360, _ height: Int = 800) -> TurnWatch.Glance {
        var pixels = [UInt32](repeating: 0xFF20_2020, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let (across, down) = isTurned ? (Double(y) / Double(height), Double(x) / Double(width)) : (Double(x) / Double(width), Double(y) / Double(height))
                if down < 0.1 || down > 0.9 || across > 0.4 && across < 0.6 && down > 0.6 { pixels[y * width + x] = 0xFFE0_E0E0 }
            }
        }
        return pixels.withUnsafeBytes { TurnWatch.glance(at: $0.baseAddress!, width: width, height: height) }
    }
    let old = glance(isTurned: false), new = glance(isTurned: true)
    var turn = TurnWatch()
    let before = turn.isOld(old, at: 1)
    turn.turned(at: 5)
    expect(!before && turn.isOld(old, at: 5.01), "the picture from before the turn is not drawn on its side")
    expect(turn.isOld(glance(isTurned: false, 180, 400), at: 5.3), "nor when it comes again in another size")
    expect(!turn.isOld(new, at: 5.6) && !turn.isOld(old, at: 5.7), "the first new one ends that")

    turn = TurnWatch()
    _ = turn.isOld(old, at: 1)
    _ = turn.isOld(new, at: 4.9)
    turn.turned(at: 5)
    expect(!turn.isOld(new, at: 5.01), "one that was there before the news of the turn is not hidden")

    turn = TurnWatch()
    _ = turn.isOld(old, at: 1)
    turn.turned(at: 5)
    expect(turn.isOld(old, at: 5.1) && !turn.isOld(old, at: 5 + TurnWatch.patience), "and a device that looks the same both ways is not dark for long")
}

/// The View menu offered tabs, which no window of Gawport has.
@MainActor
func testNoTabs() {
    NSWindow.allowsAutomaticWindowTabbing = true
    AppDelegate().applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
    let player = Player(1)
    expect(!NSWindow.allowsAutomaticWindowTabbing && player.window.tabbingMode == .disallowed, "a device is a window and never a tab")
    player.controller.close()
}

/// It shows the way of a start, and what was there before a stop.
@MainActor
func testTheCoverFollowsTheDevice() {
    let player = Player(1), cover = { player.surface.cover.rootView }
    let picture = ScreenPicture(NSBitmapImageRep(cgImage: Wallpaper.image(width: 72, height: 160)).representation(using: .png, properties: [:])!)
    func show(_ phase: InstancePhase, isRunning: Bool, _ milestones: BootMilestones = BootMilestones(), _ failure: LaunchFailure? = nil) {
        player.controller.show(.init(isRunning: isRunning, life: LifecycleSnapshot(avd: "", phase: phase, milestones: milestones, failure: failure), picture: picture))
    }
    show(.booting, isRunning: true, BootMilestones(spawnedAt: Date(), grpcReadyAt: Date(), adbReadyAt: Date()))
    expect(cover().content == .waiting(0.6) && player.chrome.status.state == .filling(0.6), "the screen wakes up with the port: \(cover().content)")
    show(.stopped, isRunning: false)
    expect(cover().content == .stopped && cover().picture === picture?.image, "a stopped device shows its last picture")
    // The picture still moved after the click on Stop, and once it was gone the window waited for a start.
    show(.ready, isRunning: true)
    player.controller.stopping(picture?.image)
    expect(cover().content == .stopping && cover().picture === picture?.image && player.chrome.status.state == .stopped, "a stop shows at once: \(cover().content)")
    show(.stopping, isRunning: true)
    expect(cover().content == .stopping && player.surface.isHeld, "and frames that still come do not lift the cover")
    show(.ready, isRunning: true)
    expect(!player.surface.isHeld && cover().content == .waiting(1), "unless somebody took it back")
    player.controller.stopping(nil)
    show(.stopped, isRunning: false)
    expect(cover().content == .stopped && !player.surface.isHeld, "after it, the device can be started")
    // Switched off from inside, it was waiting for a start.
    let before = ScreenPicture(NSBitmapImageRep(cgImage: Wallpaper.image(width: 90, height: 200)).representation(using: .png, properties: [:])!)
    func look(_ phase: InstancePhase, isRunning: Bool) {
        player.controller.show(.init(isRunning: isRunning, life: LifecycleSnapshot(avd: "", phase: phase, milestones: BootMilestones())))
    }
    player.controller.lastSeen = { before?.image }
    for isTold in [true, false] {
        let how = isTold ? "Android says that it goes off" : "the engine closes the connection"
        look(.ready, isRunning: true)
        if isTold {
            player.controller.handle(.off)
            expect(LifecycleStore.shared.snapshot("gawport_1").phase == .stopping, "the main window hears that Android goes off")
        } else {
            player.controller.attach(EmulatorLink(.init(port: 1, token: nil)))
            player.controller.detach()
        }
        expect(cover().content == .stopping, "it is stopping when \(how): \(cover().content)")
        look(isTold ? .stopping : .ready, isRunning: true)
        expect(cover().content == .stopping && cover().picture === before?.image && player.surface.isHeld, "as long as its engine is there, and with the picture from before")
        look(.stopped, isRunning: false)
        expect(cover().content == .stopped && cover().picture === before?.image && !player.surface.isHeld, "and then it is off: \(cover().content)")
    }
    LifecycleStore.shared.forget("gawport_1")
    let failure = LaunchFailure(kind: .bootTimeout, message: "")
    show(.failed, isRunning: true, BootMilestones(), failure)
    expect(cover().content == .failed(failure, isRunning: true), "a failed start says so")
    show(.failed, isRunning: true, BootMilestones(), LaunchFailure(kind: .adbUnavailable, message: ""))
    expect(cover().content == .waiting(1) && player.chrome.status.state == .asking, "a question on its screen is no failure")
    player.controller.close()
}

/// Opened during its first start, the window showed Google's home screen until ours was there.
@MainActor
func testANewDeviceIsShownOnceItIsSetUp() {
    let player = Player(1)
    func look(isNew: Bool = true, _ phase: InstancePhase = .ready, up seconds: Double = 1, isSettled: Bool = false) {
        var steps = BootMilestones(spawnedAt: Date(), bootCompletedAt: Date(timeIntervalSinceNow: -seconds))
        steps.settledAt = isSettled ? Date() : nil
        player.controller.show(.init(isRunning: true, life: LifecycleSnapshot(avd: "", phase: phase, milestones: steps), isNew: isNew))
    }
    func attach(hasHome: Bool) {
        var device = player.controller.instance
        device.hasHome = hasHome
        InstanceStore.shared.add(device)
        player.controller.attach(EmulatorLink(.init(port: 1, token: nil)))
    }
    defer { InstanceStore.shared.remove(player.controller.instance.id) }
    let ways: [(String, () -> Void)] = [("when it is set up", { look(isSettled: true) }), ("when that takes too long", { look(up: 61) }), ("after a failure, which may be a question on its screen", { look(.failed) })]
    for (when, comes) in ways {
        attach(hasHome: false)
        look()
        expect(player.surface.isHeld && player.surface.cover.rootView.content == .waiting(0.9), "its picture waits: \(player.surface.cover.rootView.content)")
        comes()
        expect(!player.surface.isHeld, "and comes \(when)")
    }
    attach(hasHome: true)
    expect(!player.surface.isHeld, "the picture of any other device comes at once")
    player.controller.close()
}

/// A device that was turned keeps its low window. While it starts again it is upright and too small for a port,
/// so the words and the bar have to say what the port would.
@MainActor
func testASmallDeviceTellsHowItIs() {
    let player = Player(1)
    player.controller.handle(.rotation(1))
    player.resize(player.window.contentMinSize.width)
    let area = player.surface.cover.frame.size, panel = player.surface.cover.rootView.panel
    expect(!DeviceShape.onPort(panel, in: CGSize(width: area.width - 48, height: area.height / 2)).hasPort, "it has no port in \(area)")
    let quit = LaunchFailure(kind: .engineExited, message: "")
    for (phase, isRunning, failure, port, words) in [
        (InstancePhase.booting, true, nil, PortState.filling(0.6), "Waiting for Player 1 to start…"), (.stopped, false, nil, .stopped, "Stopped"),
        (.failed, false, quit, .failed, "Could not start Player 1"),
    ] as [(InstancePhase, Bool, LaunchFailure?, PortState, String)] {
        let steps = BootMilestones(spawnedAt: Date(), grpcReadyAt: Date(), adbReadyAt: Date())
        player.controller.show(.init(isRunning: isRunning, life: LifecycleSnapshot(avd: "", phase: phase, milestones: steps, failure: failure)))
        player.view.layoutSubtreeIfNeeded()
        let mark = player.chrome.status, place = mark.convert(mark.bounds, to: player.view)
        expect(mark.state == port && !mark.isHiddenOrHasHiddenAncestor && player.view.bounds.contains(place), "the bar shows \(port): \(mark.state) at \(place)")
        let found = spoken(player.surface.cover.rootView, area)
        expect(found.contains { $0.hasSuffix(words) }, "and the cover says it: \(found)")
    }
    player.controller.close()
}

/// A macro started while another one played could not be stopped any more.
@MainActor
func testMacroMenu() async {
    let player = Player(1), other = Player(2)
    player.controller.otherPlayers = { [other.controller] }
    let taps = Macro(steps: [.init(at: 0, action: .touch(x: 0.5, y: 0.5, down: true, finger: 1)),
                             .init(at: 0.02, action: .touch(x: 0.5, y: 0.5, down: false, finger: 1))], duration: 0.04)
    try? taps.save(as: "Taps")
    defer { try? Macro.delete("Taps") }

    player.choose("Play Macro", "Taps")
    await wait { player.touches >= 2 && !player.has("Stop Macro") }
    await pause(0.2)
    expect(player.touches == 2 && !player.has("Stop Macro"), "a macro plays once: \(player.touches)")

    player.choose("Loop Macro", "Taps")
    await wait { player.touches > 4 }
    let before = player.touches
    player.choose("Loop Macro", "Taps")
    await wait { player.touches > before + 4 }
    player.choose("Stop Macro")
    await pause(0.1)
    let touches = player.touches
    await pause(0.3)
    expect(touches > 4 && player.touches == touches, "a second loop stops as well: \(touches), then \(player.touches)")

    let mirror = player.chrome.moreMenu().items.last
    _ = mirror?.target?.perform(mirror?.action)
    player.surface.input.pointerDown((0.5, 0.5))
    player.surface.input.pointerUp()
    expect(other.touches == 2, "another player gets the same touches: \(other.touches)")
    player.controller.close()
    other.controller.close()
}

/// In a narrow window, controls were cut off. Once they were hidden, the
/// window did not close any more.
@MainActor
func testPlayerControls() async {
    let player = Player(1)
    for (width, seconds) in [(PlayerLayout.narrowest, nil), (PlayerLayout.narrowest, 4354), (312, 42), (391, nil), (700, 42)] as [(CGFloat, Double?)] {
        player.chrome.setRecording(since: seconds.map { Date(timeIntervalSinceNow: -$0) })
        player.resize(width)
        let shown = player.shown, state = "at \(width), recording \(seconds ?? 0)"
        let names = Set(shown.compactMap { $0.accessibilityLabel() } + player.chrome.moreMenu().items.map(\.title))
        let missing = PlayerControl.allCases.map(\.label).filter { !names.contains($0) && !($0 == "Record Screen" && names.contains("Stop Recording")) }
        let isUpright = player.surface.geometry.upright.height > player.surface.geometry.upright.width
        expect(isUpright && !shown.contains { ["Rotate", "Game Controls"].contains($0.accessibilityLabel()) }, "an upright window keeps rotating and editing in its menu \(state)")
        let controls = player.chrome.moreMenu().items.first { $0.title == "Game Controls" }?.submenu
        expect(controls?.items.contains { $0.title == "Edit Game Controls" } == true, "where one more step leads to the editor \(state)")
        expect(missing.isEmpty, "every control can be reached \(state), missing: \(missing)")
        expect(shown.contains { $0.toolTip == "More controls" } && shown.contains(player.chrome.keys), "so can the menu and the keys \(state)")
        expect(player.chrome.bounds.contains(player.chrome.status.frame), "the port is seen \(state)")
    }
    player.chrome.setRecording(since: nil)
    player.resize(PlayerLayout.narrowest)
    player.controller.toggleControlsEditor()
    player.view.layoutSubtreeIfNeeded()
    expect(player.shown.compactMap { ($0 as? NSButton)?.title } == ["Add", "File", "Done"], "the editor has its tools: \(player.shown)")
    player.controller.toggleControlsEditor()

    for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
        let button = player.window.standardWindowButton(button)
        expect(button?.isEnabled == true && button?.isHiddenOrHasHiddenAncestor == false && button?.superview?.alphaValue == 1, "the window buttons are there")
    }
    player.window.performClose(nil)
    expect(player.isClosed, "and the window closes")
}

private let shapes = [(720, 1600), (1600, 720), (1080, 2424), (2560, 1600), (1080, 1080), (320, 480)].map { CGSize(width: $0.0, height: $0.1) }

/// The window's size follows from the picture's shape, and the picture's size from the window.
@MainActor
func testPlayerLayout() {
    let screen = CGSize(width: 1512, height: 840)
    for shape in shapes {
        let layout = PlayerLayout(shape: shape), ratio = shape.height / shape.width
        for width in stride(from: layout.least.width, through: 1400, by: 1) {
            let content = layout.content(width: width), picture = layout.picture(in: content), bar = content.height - picture.height
            for scale in [1, 2] as [CGFloat] {
                // Windows have whole pixels. The rest of one was a dark line at a side of the picture.
                let drawn = CGSize(width: width * scale, height: (picture.height * scale).rounded())
                let area = FrameRenderer.picture(PixelSize(Int(shape.width), Int(shape.height)), in: drawn)
                if area != CGRect(origin: .zero, size: drawn) { expect(false, "\(shape) at \(width) fills its place: \(area) in \(drawn)") }
            }
            guard abs(picture.height / picture.width - ratio) > 1e-9 || abs(bar - PlayerLayout.bar) > 0.5 || picture.width != width else { continue }
            expect(false, "\(shape) at \(width) keeps its shape: \(picture) in \(content)")
        }
        let old = layout.content(width: 600)
        func drag(_ dx: CGFloat, _ dy: CGFloat, _ lead: PlayerLayout.Lead) -> CGSize {
            layout.content(for: CGSize(width: old.width + dx, height: old.height + dy), lead: lead, most: CGSize(width: 9999, height: 9999))
        }
        expect(drag(-40, 0, .width) == layout.content(width: 560), "the side of \(shape) leads")
        expect(abs(drag(0, 60, .height).height - old.height - 60) <= ratio, "or its lower edge")
        expect(drag(50, 0, .corner) == layout.content(width: 650) && drag(-50, 0, .corner) == old, "a corner reaches the pointer")
        let whole = layout.content(for: screen, lead: .room, most: screen), endless = drag(9000, 0, .width)
        expect(whole.width <= screen.width && whole.height <= screen.height, "\(shape) fits on the screen: \(whole)")
        expect(layout.content(for: endless, lead: .width, most: screen) == whole, "and cannot be dragged past it")
        let low = CGSize(width: 1024, height: 513), lowest = layout.content(for: endless, lead: .width, most: low)
        expect(lowest.width <= low.width && lowest.height <= low.height && lowest.width >= PlayerLayout.narrowest, "\(shape) fits on a low one: \(lowest)")
        let least = layout.content(for: .zero, lead: .corner, most: screen)
        expect(least == layout.least && least.width >= PlayerLayout.narrowest && layout.picture(in: least).height >= PlayerLayout.lowest, "nor made too small: \(least)")
    }
}

/// The picture used to have the window's corners for itself, and the bar lay over it.
@MainActor
func testWindowKeepsTheShape() async {
    let player = Player(1), delegate = player.controller, window = player.window
    func check(_ what: String) {
        player.view.layoutSubtreeIfNeeded()
        let picture = player.surface.frame, bar = player.chrome.frame, shape = player.surface.geometry.upright
        // A separator of the system's drew a dark row into the picture.
        expect(player.chrome.subviews.allSatisfy { player.chrome.bounds.contains($0.frame) }, "nothing of the bar lies on the picture \(what): \(player.chrome.subviews.map(\.frame))")
        // To the nearest pixel, and those are larger on some screens.
        let least = 0.51 / window.backingScaleFactor
        expect(abs(picture.height - picture.width * CGFloat(shape.height) / CGFloat(shape.width)) <= least, "no letterbox \(what): \(picture)")
        let edges = player.view.edges.map(\.frame)
        expect(edges.map(\.minX) == [0, 0] && edges.map(\.width) == [picture.width, picture.width] && edges[0].maxY == picture.maxY && edges[1].minY == picture.minY,
               "the picture has the same hairline above and below \(what): \(edges)")
        expect(bar.maxY == picture.minY && bar.minY == 0 && picture.maxY == player.view.bounds.height && abs(bar.height - PlayerLayout.bar) <= 1,
               "the bar is under the picture \(what): \(bar)")
    }
    check("at first")
    func drag(_ dx: CGFloat, _ dy: CGFloat) { player.drag(dx, dy) { check("while dragged by \(dx), \(dy)") } }
    player.resize(330)
    let old = window.frame.size
    drag(-31, 0)
    let narrower = window.frame.size
    expect(narrower.width == old.width - 31, "the side follows the pointer: \(old), then \(narrower)")
    drag(0, 57)
    expect(abs(window.frame.height - narrower.height - 57) <= 2, "so does the lower edge: \(narrower), then \(window.frame.size)")
    drag(23, 40)
    drag(-500, -900)
    let least = window.contentRect(forFrameRect: window.frame).size
    expect(least.width == PlayerLayout.narrowest, "and it stops where the bar needs the room: \(least)")
    delegate.handle(.rotation(1))
    expect(player.surface.bounds.width > player.surface.bounds.height, "it turns with the device")
    check("in landscape")
    window.setContentSize(NSSize(width: 600, height: 700))
    await wait { window.contentRect(forFrameRect: window.frame).height != 700 }
    check("after macOS gave it another size")
    let content = window.contentRect(forFrameRect: window.frame).size
    expect(content.width <= 600 && content.width > 598, "and it stays in the room it was given: \(content)")
    player.controller.close()
}

/// With large text on a small Mac, the smallest window was higher than the screen, and the bar was not on it.
@MainActor
func testWindowFitsALowScreen() async {
    for height in [705, 677, 605, 545] as [CGFloat] {
        let desktop = NSRect(x: 0, y: 70, width: 1024, height: height), player = Player(1, desktop: desktop), window = player.window
        func check(_ what: String) {
            player.view.layoutSubtreeIfNeeded()
            let size = window.frame.size, bar = player.chrome.frame, whole = player.surface.geometry.upright
            expect(size.width <= desktop.width && size.height <= height, "the window fits on a screen \(height) high \(what): \(size)")
            expect(size.width >= PlayerLayout.narrowest && bar.minY == 0 && abs(bar.height - PlayerLayout.bar) <= 1, "with all of its bar: \(bar) in \(size)")
            let picture = FrameRenderer.picture(whole, in: player.surface.bounds.size)
            expect(player.surface.bounds.insetBy(dx: -0.01, dy: -0.01).contains(picture) && picture.height > 400 || whole.width > whole.height, "and all of the picture: \(picture)")
        }
        check("at first")
        expect(desktop.contains(window.frame), "and lies on it: \(window.frame)")
        expect(window.contentMinSize.height <= window.contentRect(forFrameRect: desktop).height, "macOS may make it that low: \(window.contentMinSize)")
        for (dx, dy) in [(200, 0), (0, 300), (-300, -400), (90, 90)] as [(CGFloat, CGFloat)] { player.drag(dx, dy) { check("dragged by \(dx), \(dy)") } }
        for turn in [1, 0] {
            player.controller.handle(.rotation(turn))
            check("turned to \(turn)")
            expect(desktop.contains(window.frame), "and stays on it: \(window.frame)")
        }
        expect(desktop.contains(player.controller.windowWillUseStandardFrame(window, defaultFrame: desktop)), "zoomed too")
        // Its shape is not the picture's, and that is no reason to change it.
        let before = window.frame
        await pause(0.5)
        expect(window.frame == before, "and it rests: \(before), then \(window.frame)")
        player.controller.close()
    }
}

/// In full screen the picture has the screen, and the bar comes when the pointer is near.
@MainActor
func testBarInFullScreen() async {
    let player = Player(1), view = player.view
    view.isPointerless = { false }
    let note = Notification(name: NSWindow.willEnterFullScreenNotification)
    player.controller.windowWillEnterFullScreen(note)
    player.window.setContentSize(NSSize(width: 1200, height: 750))
    view.layoutSubtreeIfNeeded()
    expect(player.surface.frame == view.bounds && player.chrome.frame.minY == 0, "the bar lies over the picture")
    expect(view.edges.allSatisfy(\.isHidden), "which goes to the edges of the screen, without a line around it")
    player.window.appearance = NSAppearance(named: .aqua)
    expect(player.chrome.effectiveAppearance.name == .darkAqua, "and is dark there in light mode too: \(player.chrome.effectiveAppearance.name.rawValue)")
    await pause(2)
    expect(!player.chrome.isHidden, "it stays while there is no picture")
    player.controller.timer?.invalidate()
    view.keepsBar = false
    await pause(2)
    expect(player.chrome.isHidden, "then it hides")
    view.pointerMoved(to: NSPoint(x: 600, y: 300))
    expect(player.chrome.isHidden, "and does not come for every move")
    view.pointerMoved(to: NSPoint(x: 600, y: 10))
    expect(!player.chrome.isHidden, "but for one near it")
    view.pointerMoved(to: NSPoint(x: 600, y: 300))
    await pause(1)
    view.pointerMoved(to: NSPoint(x: 600, y: 20))
    await pause(1)
    expect(!player.chrome.isHidden, "coming back in time keeps it")
    player.controller.windowWillExitFullScreen(note)
    player.controller.windowDidExitFullScreen(note)
    await pause(2)
    expect(!player.chrome.isHidden && player.chrome.alphaValue == 1 && !view.edges.contains(where: \.isHidden), "in a window it is always there")
    expect(player.chrome.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua, "and looks like the window")
    player.controller.close()
}

/// Buttons count from the top, so the menus that were to open above the bar opened below it.
@MainActor
func testMenusOpenUpwards() {
    let player = Player(1)
    player.resize(700)
    for button in player.shown {
        for size in [NSSize(width: 180, height: 90), NSSize(width: 240, height: 400)] {
            let top = button.convert(PlayerChrome.place(of: size, above: button), to: nil), edge = button.convert(button.bounds, to: nil).maxY
            expect(top.y - size.height >= edge && top.y - size.height <= edge + 10, "a menu ends just above \(button.accessibilityLabel() ?? "a button"): \(top.y - size.height), \(edge)")
        }
    }
    player.controller.close()
}

/// Closing the editor used to make the keys play without a word, whatever was chosen before.
@MainActor
func testKeysPlayOrType() {
    let player = Player(1), controller = player.controller
    let file = GawportPaths.keymapFile("gawport_1")
    func edit(_ change: (KeymapDraft) -> Void = { _ in }) {
        controller.toggleControlsEditor()
        player.surface.draft.map(change)
        controller.toggleControlsEditor()
    }
    expect(!player.showsPlay && !player.surface.keysPlay, "a new device has no controls, so keys type")
    edit { draft in
        expect(!player.chrome.hasControls, "the bar does not ask to pick one of none")
        draft.add(.stick)
        expect(player.chrome.hasControls, "but does once there is one")
        draft.removeAll()
    }
    edit()
    expect(!player.showsPlay && !FileManager.default.fileExists(atPath: file.path), "a look into the editor changes nothing")

    player.click(play: true)
    expect(player.surface.isEditingControls && !player.showsPlay, "without controls, asking to play leads to the editor")
    player.surface.draft?.add(.button)
    player.surface.draft?.bind("k")
    controller.toggleControlsEditor()
    expect(player.showsPlay && player.surface.keysPlay, "the first controls make the keys play")
    func texts(in view: NSView) -> [String] { ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts) }
    expect(texts(in: player.view).contains { $0.hasPrefix("Your keys now control the game") }, "and it is said: \(texts(in: player.view))")

    player.click(play: false)
    expect(!player.surface.keysPlay && !Keymap.load(app: nil, avd: "gawport_1").isOn, "a click makes them type, and that is kept")
    edit { $0.add(.stick) }
    expect(!player.showsPlay && !player.surface.keysPlay && player.surface.input.keymap.controls.count == 2, "editing leaves it that way")
    controller.toggleKeys()
    expect(player.showsPlay && player.surface.keysPlay, "the shortcut switches as well")

    controller.handle(.typing(true))
    expect(!player.showsPlay && !player.surface.keysPlay, "a text field in Android takes the keys")
    controller.handle(.typing(false))
    expect(player.showsPlay, "and gives them back")
    edit { $0.removeAll() }
    expect(!player.showsPlay && !player.surface.keysPlay, "without controls they type again")
    controller.close()
}

/// A folder of ready-made controls in place of the ones that ship, with one game that has some.
private func ship(_ x: Double, for game: String) {
    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("controls")
    var map = Keymap(controls: [.init(.button, label: "Attack", keys: ["k"], x: x, y: 0.5)])
    map.aspect = 2
    do { try map.write(to: folder.appendingPathComponent("\(game).json")) } catch { expect(false, "\(error)") }
    setenv("GAWPORT_CONTROLS", folder.path, 1)
}

@MainActor
private func texts(in view: NSView) -> [String] {
    ((view as? NSTextField).map { [$0.stringValue] } ?? []) + ((view as? NSButton).map { [$0.title] } ?? []) + view.subviews.flatMap(texts)
}

@MainActor
func testReadyControls() {
    defer { unsetenv("GAWPORT_CONTROLS") }
    let game = "com.ex.ready", notice = "Controls for this game are ready"
    ship(0.8, for: game)
    func open(_ package: String) -> Player {
        let player = Player(1)
        player.controller.handle(.rotation(1))
        player.controller.handle(.app(package))
        return player
    }
    var player = open("com.ex.other")
    expect(!player.surface.keysPlay && !texts(in: player.view).contains(notice), "a game without ready-made controls stays as it was")
    expect(!player.controller.fileMenu().items.contains { $0.title.hasPrefix("Reset") }, "and has nothing to reset to")
    player.controller.close()

    player = open(game)
    expect(player.surface.keysPlay && !player.surface.caps.isHidden && player.surface.input.keymap.controls.map(\.keys) == [["k"]], "they play at once")
    expect(texts(in: player.view).contains(notice), "and it is said")
    func button(in view: NSView) -> NSButton? { (view as? NSButton).flatMap { $0.title == "See Keys" ? $0 : nil } ?? view.subviews.lazy.compactMap(button).first }
    button(in: player.view)?.performClick(nil)
    expect(player.surface.isEditingControls && !texts(in: player.view).contains(notice), "the button shows the keys")
    player.controller.toggleControlsEditor()
    player.click(play: false)
    player.controller.close()

    ship(0.7, for: game)
    player = open(game)
    expect(!texts(in: player.view).contains(notice), "it is said once")
    let fitted = 1 - 0.3 * 2 / player.surface.geometry.upright.aspect
    expect(player.surface.input.keymap.controls[0].x == fitted, "better ones of a later Gawport arrive: \(player.surface.input.keymap.controls[0].x)")
    expect(!player.showsPlay, "and keys go where they went before")

    // One changed key makes them the person's own.
    player.controller.toggleControlsEditor()
    player.surface.draft?.keymap.controls[0].keys = ["l"]
    player.controller.toggleControlsEditor()
    ship(0.6, for: game)
    player.controller.close()
    player = open(game)
    expect(player.surface.input.keymap.controls[0].keys == ["l"] && player.surface.input.keymap.controls[0].x == fitted, "changed ones stay as they are")

    func choose(_ title: String) {
        player.controller.toggleControlsEditor()
        guard let item = player.controller.fileMenu().items.first(where: { $0.title == title }), let action = item.action else { return expect(false, "the menu has \(title)") }
        NSApp.sendAction(action, to: item.target, from: item)
        player.controller.toggleControlsEditor()
    }
    choose("Remove All Controls")
    player.controller.close()
    player = open(game)
    expect(player.surface.input.keymap.controls.isEmpty && !texts(in: player.view).contains(notice), "an emptied map stays empty")
    choose("Reset to Gawport's Controls")
    expect(player.surface.input.keymap.controls.map(\.keys) == [["k"]] && player.showsPlay, "a reset brings Gawport's back")
    ship(0.9, for: game)
    player.controller.close()
    player = open(game)
    expect(player.surface.input.keymap.controls[0].x > 0.88, "and later ones reach it again: \(player.surface.input.keymap.controls[0].x)")
    player.controller.close()

    // What cannot be read, perhaps from a newer Gawport, is not replaced.
    let file = GawportPaths.keymaps.appendingPathComponent("apps/com.ex.broken.json")
    ship(0.5, for: "com.ex.broken")
    try? Data(#"{"controls":[{"kind":"teleport"}]}"#.utf8).write(to: file)
    player = open("com.ex.broken")
    expect(player.surface.input.keymap.controls.isEmpty && (try? String(contentsOf: file, encoding: .utf8))?.contains("teleport") == true, "a file that cannot be read is left alone")
    player.controller.close()
}

/// Controls from before they were kept per app are somebody's too.
@MainActor
func testOlderControlsComeFirst() {
    defer { unsetenv("GAWPORT_CONTROLS") }
    ship(0.8, for: "com.ex.older")
    let player = Player(1), file = GawportPaths.keymapFile("gawport_1")
    try? Keymap(controls: [.init(.button, keys: ["o"], x: 0.2, y: 0.2)]).write(to: file)
    player.controller.handle(.app("com.ex.older"))
    expect(player.surface.input.keymap.controls.map(\.keys) == [["o"]] && !Keymap.isKept(for: "com.ex.older"), "they stay")
    player.controller.close()
}

/// A strip as high as the title bar stayed bright, and every control lay that much lower than it was drawn.
@MainActor
func testEditorCoversThePicture() {
    let player = Player(1)
    player.resize(360)
    player.surface.input.keymap = Keymap(controls: [.init(.button, keys: ["k"], x: 0.25, y: 0.1)])
    player.controller.toggleControlsEditor()
    guard let editor = player.surface.editor, let draft = player.surface.draft else { return expect(false, "the editor opens") }
    editor.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    let picture = editor.bitmapImageRepForCachingDisplay(in: editor.bounds)!
    editor.cacheDisplay(in: editor.bounds, to: picture)
    let dimmed = [(1, 1), (picture.pixelsWide / 2, 1), (picture.pixelsWide - 2, picture.pixelsHigh - 2)].map { picture.colorAt(x: $0.0, y: $0.1)?.alphaComponent ?? 0 }
    expect(dimmed.allSatisfy { $0 > 0.4 }, "all of the picture is dimmed: \(dimmed)")
    draft.select(draft.keymap.controls[0].id, opens: true)
    let caps = draft.openPlace ?? .zero
    expect(abs(caps.midX - 90) < 1 && abs(caps.midY - 80) < 1 && caps.width >= 26 && caps.height >= 26, "caps lie where they touch: \(caps)")
    player.controller.close()
}

@MainActor
func testEditorWithoutAMouse() {
    let player = Player(1)
    player.surface.input.keymap = Keymap(controls: [.init(.button, keys: ["k"], x: 0.5, y: 0.5), .init(.button, keys: ["l"], x: 0.6, y: 0.5)])
    player.controller.toggleControlsEditor()
    guard let draft = player.surface.draft else { return expect(false, "the editor opens") }
    player.press(48, "\t")
    player.press(48, "\t")
    expect(draft.selected == draft.keymap.controls[1].id, "Tab goes through the controls")
    player.press(124, "\u{F703}")
    expect(draft.keymap.controls[1].x > 0.6 && draft.keymap.controls[1].y == 0.5, "an arrow moves one")
    player.press(49, " ")
    expect(draft.isOpen, "Space opens its settings")
    player.press(53, "\u{1B}")
    expect(!draft.isOpen && draft.selected != nil, "Esc closes them")
    player.press(51, "\u{7F}")
    expect(draft.keymap.controls.count == 1 && draft.selected == nil, "Delete removes it")
    draft.add(.button)
    expect(draft.binding != nil, "a new one waits for its key")
    player.press(36, "\r")
    expect(!player.surface.isEditingControls, "Return is Done")
    expect(draft.binding == nil, "and nothing waits for a key any more, which would swallow the next one")
    player.controller.close()
}

/// The settings lay on the bar and on Done when their control was near it.
@MainActor
func testSettingsNeverCoverTheBar() {
    let content = CGSize(width: 270, height: 230), screen = CGSize(width: 1512, height: 870), margin: CGFloat = 13
    for picture in [CGSize(width: 1000, height: 450), CGSize(width: 533, height: 240), CGSize(width: 360, height: 800)] {
        // At the bottom, at the top, and in the corner of the screen.
        let tops = [32, screen.height - picture.height - PlayerLayout.bar], lefts = [0, 400, screen.width - picture.width]
        for (left, top) in tops.flatMap({ top in lefts.map { ($0, top) } }) {
            let around = CGRect(x: -left, y: -top, width: screen.width, height: screen.height)
            for (x, y) in stride(from: 0.0, through: 1, by: 0.05).flatMap({ x in stride(from: 0.0, through: 1, by: 0.05).map { (x, $0) } }) {
                let caps = CGRect(x: x * picture.width - 20, y: y * picture.height - 13, width: 40, height: 26)
                let spot = SettingsSpot(for: content, at: caps, in: picture, on: around)
                let body: CGRect
                switch spot.edge {
                case .minY: body = CGRect(x: spot.anchor.midX - content.width / 2, y: spot.anchor.minY - margin - content.height, width: content.width, height: content.height)
                case .minX: body = CGRect(x: spot.anchor.minX - margin - content.width, y: max(spot.anchor.midY - content.height / 2, around.minY), width: content.width, height: content.height)
                default: body = CGRect(x: spot.anchor.maxX + margin, y: max(spot.anchor.midY - content.height / 2, around.minY), width: content.width, height: content.height)
                }
                let bar = CGRect(x: 0, y: picture.height, width: picture.width, height: PlayerLayout.bar)
                if body.intersects(bar) { expect(false, "\(x), \(y) in \(picture) at \(left), \(top) keeps the bar free: \(body)") }
                if spot.edge == .minY, body.minY < around.minY { expect(false, "and has room above") }
            }
        }
    }
    func edge(_ x: Double, _ y: Double) -> NSRectEdge {
        SettingsSpot(for: content, at: CGRect(x: x * 1000 - 13, y: y * 450 - 13, width: 26, height: 26), in: CGSize(width: 1000, height: 450),
                     on: CGRect(x: -200, y: -200, width: 1512, height: 870)).edge
    }
    expect(edge(0.9, 0.8) == .minY && edge(0.1, 0.7) == .minY, "above a control in the bottom third")
    expect(edge(0.9, 0.5) == .minX && edge(0.1, 0.5) == .maxX, "else towards the side with more room")
}

/// "Taps per second" was a line without a knob: a click had opened the settings, and SwiftUI was still at work on it.
@MainActor
func testSettingsHaveTheirKnob() async {
    let player = Player(1), window = player.window
    player.resize(500)
    player.surface.input.keymap = Keymap(controls: [.init(.button, keys: ["k"], x: 0.3, y: 0.5)])
    // A popover only exists on a screen, so this one is behind the desktop.
    window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
    window.orderFrontRegardless()
    player.controller.toggleControlsEditor()
    guard let editor = player.surface.editor else { return expect(false, "the editor opens") }
    await pause(0.3)
    let caps = editor.convert(CGPoint(x: editor.bounds.width * 0.3, y: editor.bounds.height * 0.5), to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        window.sendEvent(NSEvent.mouseEvent(with: type, location: caps, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        await pause(0.1)
    }
    func slider(in view: NSView) -> NSSlider? { view as? NSSlider ?? view.subviews.lazy.compactMap(slider).first }
    /// Whether something is drawn that is as high as a knob, and no line. A picture of the slider would tell
    /// nothing: to take one draws the knob that was missing.
    func hasKnob(_ layer: CALayer) -> Bool {
        layer.className != "NSViewBackingLayer" && layer.frame.height > 10 || layer.sublayers?.contains(where: hasKnob) == true
    }
    var settings: NSSlider? { window.childWindows?.lazy.compactMap { $0.contentView.flatMap(slider) }.first }
    await wait { settings != nil }
    expect(settings != nil, "a click on a control opens its settings")
    await pause(0.5)
    expect(settings?.layer.map(hasKnob) == true, "their slider has a knob")
    player.controller.close()
}

/// "Turbo" was saved without its name.
@MainActor
func testAControlKeepsItsName() {
    let draft = KeymapDraft(Keymap(controls: [.init(.button, label: "Turbo", keys: ["k"], x: 0.5, y: 0.5)]))
    let window = NSWindow(contentViewController: NSHostingController(rootView: ControlSettings(draft: draft, id: draft.keymap.controls[0].id)))
    window.isReleasedWhenClosed = false
    defer { window.close() }
    func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2)) }
    func field(in view: NSView) -> NSTextField? { (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? view.subviews.lazy.compactMap(field).first }
    window.layoutIfNeeded()
    settle()
    guard let name = window.contentView.flatMap(field) else { return expect(false, "it has a field for the name") }
    expect(name.stringValue == "Turbo", "which shows it: \(name.stringValue)")
    window.makeFirstResponder(name)
    func type(_ text: String) {
        guard let editor = name.currentEditor() as? NSTextView else { return expect(false, "it takes what is typed") }
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        settle()
    }
    type("Boost")
    expect(draft.keymap.controls[0].label == "Boost", "a new name is taken: \(draft.keymap.controls[0].label)")
    type("")
    expect(name.stringValue.isEmpty && draft.keymap.controls[0].label == "Boost", "none is not: “\(draft.keymap.controls[0].label)”")
}

/// Whoever knows the keys can have the whole picture. They still have to work.
@MainActor
func testHiddenKeysStillPlay() {
    let player = Player(1), surface = player.surface
    expect(!player.has("Show Keys on the Game"), "without controls there is nothing to show")
    player.controller.toggleControlsEditor()
    surface.draft?.add(.button)
    surface.draft?.bind("k")
    player.controller.toggleControlsEditor()
    expect(!surface.caps.isHidden && player.controller.controlsMenu().items.first { $0.title == "Show Keys on the Game" }?.state == .on, "keys are shown at first")
    player.choose("Show Keys on the Game")
    expect(surface.caps.isHidden && player.showsPlay, "they hide, and still play")
    let touches = player.touches
    player.press(40, "k")
    expect(player.touches == touches + 2, "a hidden key touches the game: \(player.touches - touches)")
    let kept = Keymap.load(app: nil, avd: "gawport_1")
    expect(!kept.showsKeys && kept.controls.count == 1, "that is kept with the controls")
    expect((try? JSONDecoder().decode(Keymap.self, from: Data(#"{"controls": []}"#.utf8)))?.showsKeys == true, "older files show them")
    player.controller.toggleControlsEditor()
    expect(surface.editor != nil, "the editor shows them all the same")
    player.controller.toggleControlsEditor()
    expect(surface.caps.isHidden, "and leaves the choice alone")
    player.choose("Show Keys on the Game")
    expect(!surface.caps.isHidden, "they come back")
    player.controller.close()
}

/// Symbols that can be clicked have to be seen: they were pale grey on white.
@MainActor
func testBarIsReadable() {
    let player = Player(1)
    player.resize(700)
    player.chrome.show(.running, detail: "")
    for recording in [nil, Date()] {
        player.chrome.setRecording(since: recording)
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            for case let button as ChromeButton in player.shown {
                let ratio = button.contentTintColor.map { contrast($0, .bar, look) } ?? 0
                expect(button.isEnabled && ratio >= 4.5, "\(button.accessibilityLabel() ?? "") on the bar in \(look.rawValue): \(ratio)")
            }
        }
    }
    player.chrome.setRecording(since: nil)
    player.controller.close()
}

@MainActor
func testRecordingIsSeen() {
    let clocks = [0, 42, 59.6, 754, 3600, 4354].map(StatusMark.clock)
    let player = Player(1), status = player.chrome.status
    player.chrome.setRecording(since: Date(timeIntervalSinceNow: -42))
    expect((status.accessibilityValue() as? String)?.hasPrefix("0:4") == true, "VoiceOver reads it: \(String(describing: status.accessibilityValue()))")
    player.chrome.setRecording(since: nil)
    expect(status.accessibilityValue() == nil, "and not after the end: \(String(describing: status.accessibilityValue()))")
    player.controller.close()
    expect(clocks == ["0:00", "0:42", "1:00", "12:34", "1:00:00", "1:12:34"], "the time is told: \(clocks)")
}
