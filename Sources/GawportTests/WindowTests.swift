import AppKit
@testable import GawportApp
import GawportCore
import GawportInput

/// A real player window, without an engine behind it. It is never shown.
@MainActor
private final class Player {
    let controller: PlayerWindowController, window: NSWindow, surface: PlayerSurface
    private(set) var touches = 0
    private(set) var isClosed = false

    init(_ id: Int) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        controller = PlayerWindowController(instance: Instance(
            id: String(id), name: "Player \(id)", avdName: "gawport_\(id)", port: 5670 + 2 * id, cores: 2, memoryMB: 2048,
            width: 720, height: 1600, dpi: 320, systemImage: "", device: "", createdAt: Date(), lastPid: 0))
        window = controller.window!
        surface = window.contentView as! PlayerSurface
        surface.input.onTouch = { [weak self] _, _, _, _ in self?.touches += 1 }
        controller.onClose = { [weak self] in self?.isClosed = true }
    }

    func has(_ title: String) -> Bool { controller.controlsMenu().items.contains { $0.title == title } }

    /// Picks an item of the game controls menu, or one of its submenu.
    func choose(_ title: String, _ name: String? = nil) {
        var item = controller.controlsMenu().items.first { $0.title == title }
        if let name { item = item?.submenu?.items.first { $0.title == name } }
        guard let item, let action = item.action else { return expect(false, "the menu has \(title)") }
        NSApp.sendAction(action, to: item.target, from: item)
    }

    /// Buttons that are there and not cut off.
    var shownButtons: [NSButton] {
        func buttons(in view: NSView) -> [NSButton] {
            view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons(in: $0) }
        }
        return buttons(in: surface).filter {
            !$0.isHiddenOrHasHiddenAncestor && surface.bounds.contains($0.convert($0.bounds, to: surface))
        }
    }
}

private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

/// A fixed pause is too short on a busy Mac, so this gives it up to 10 s.
@MainActor
private func wait(until isDone: () -> Bool) async {
    for _ in 0..<200 where !isDone() { await pause(0.05) }
}

/// The text can wrap since it also explains failures. Such a text can be
/// selected too, and a click on it took the keyboard from the game for good.
@MainActor
func testWaitingTextLeavesTheKeyboard() {
    let player = Player(1), surface = player.surface
    surface.layoutSubtreeIfNeeded()
    let text = surface.hitTest(NSPoint(x: surface.bounds.midX, y: surface.bounds.midY)) as? NSTextField
    expect(text?.stringValue.contains("Player 1") == true, "the waiting text is in the middle")
    expect(text?.isSelectable == false, "a click on it leaves the keyboard with the game")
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

    player.choose("Mirror Input to Other Players")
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
    for width in [252.0, 312, 391, 700] {
        player.window.setContentSize(NSSize(width: width, height: width * 20 / 9))
        player.surface.layoutSubtreeIfNeeded()
        let shown = player.shownButtons
        expect(shown.count == PlayerControl.allCases.count || shown.contains { $0.toolTip == "More controls" },
               "every control can be reached at \(width): \(shown.map { $0.toolTip ?? "" })")
    }
    await wait { player.shownButtons.isEmpty }
    expect(player.shownButtons.isEmpty, "the controls hide")
    player.window.performClose(nil)
    expect(player.isClosed, "and the window still closes")
}
