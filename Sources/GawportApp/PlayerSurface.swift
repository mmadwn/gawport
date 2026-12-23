import AppKit
import GawportCore
import GawportInput
import SwiftUI

/// The picture area of a player: shows frames and passes on mouse and keyboard.
final class PlayerSurface: NSView {
    let renderer: FrameRenderer
    let input: PlayerInput
    var onToggleFullscreen: (() -> Void)?
    var onResize: (() -> Void)?
    /// ⌘V: the owner moves the Mac's clipboard over before pasting.
    var onPaste: (() -> Void)?

    /// Lies here until there is a picture, and says why there is none.
    let cover = NSBox(), message = NSTextField(wrappingLabelWithString: "")
    let caps = PassiveHost(rootView: PlayingCaps(controls: []))
    private(set) var draft: KeymapDraft?
    private(set) var editor: NSView?
    /// The settings of a control, next to its caps.
    private var settings: (popover: NSPopover, id: UUID, edge: NSRectEdge)?

    var geometry: DisplayGeometry {
        didSet {
            renderer.geometry = geometry
            input.releaseAll()
            input.geometry = geometry
            placeOverlays()
        }
    }

    init(geometry: DisplayGeometry, keymap: Keymap) {
        self.geometry = geometry
        renderer = FrameRenderer(geometry: geometry)
        input = PlayerInput(geometry: geometry, keymap: keymap)
        super.init(frame: .zero)
        wantsLayer = true
        layer = renderer.layer
        layer?.backgroundColor = .black

        cover.boxType = .custom
        cover.titlePosition = .noTitle
        cover.borderWidth = 0
        cover.fillColor = .stage
        message.textColor = .labelColor
        message.alignment = .center
        // Labels that wrap can be selected, which would take the keyboard along.
        message.isSelectable = false
        message.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: cover.widthAnchor, constant: -40),
            message.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
        ])
        caps.sizingOptions = []
        for view in [caps, cover] { addSubview(view) }
        showCaps()
        renderer.onFirstFrame = { [weak self] in self?.cover.isHidden = true }
        input.onAimChange = { [weak self] isAiming in
            // The pointer stays put and out of sight while the mouse turns the
            // view, and over the player, or its clicks go to another app.
            CGAssociateMouseAndMouseCursorPosition(isAiming ? 0 : 1)
            if isAiming, let self, let middle {
                CGWarpMouseCursorPosition(middle)
                lockedAt = ProcessInfo.processInfo.systemUptime
            }
            isAiming ? NSCursor.hide() : NSCursor.unhide()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Says why there is no picture, and what is behind it if that is known.
    func showMessage(_ text: String, _ reason: String? = nil) {
        renderer.reset()
        let lines = NSMutableAttributedString(string: text, attributes: [.font: NSFont.preferredFont(forTextStyle: .title3)])
        if let reason {
            lines.append(NSAttributedString(string: "\n" + reason, attributes: [.font: NSFont.preferredFont(forTextStyle: .body)]))
        }
        let centered = NSMutableParagraphStyle()
        (centered.alignment, centered.paragraphSpacing) = (.center, 6)
        lines.addAttributes([.paragraphStyle: centered, .foregroundColor: NSColor.labelColor], range: NSRange(location: 0, length: lines.length))
        message.attributedStringValue = lines
        cover.isHidden = false
    }

    override var acceptsFirstResponder: Bool { true }
    /// With several players open, a click plays in the one under the pointer
    /// instead of only raising its window.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isOpaque: Bool { true }

    // MARK: Layout

    private var picture: CGRect { FrameRenderer.picture(geometry.upright, in: bounds.size) }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        resized()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resized()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resized()
    }

    private func resized() {
        guard let window else { return }
        renderer.resize(bounds.size, scale: window.backingScaleFactor)
        placeOverlays()
        onResize?()
    }

    private func placeOverlays() {
        cover.frame = bounds
        caps.frame = picture
        editor?.frame = picture
    }

    // MARK: Mouse

    /// When the pointer was locked, until the mouse has moved.
    private var lockedAt: TimeInterval?

    /// The middle of the player on the desktop, counted from the top.
    private var middle: CGPoint? {
        guard let window, let desktop = NSScreen.screens.first?.frame else { return nil }
        let p = window.convertPoint(toScreen: convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil))
        return CGPoint(x: p.x, y: desktop.maxY - p.y)
    }

    private func point(_ event: NSEvent) -> PlayerInput.Point {
        let p = convert(event.locationInWindow, from: nil), area = picture
        return (Double((p.x - area.minX) / area.width), Double(1 - (p.y - area.minY) / area.height))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) { moved(event) }
    override func mouseDragged(with event: NSEvent) { moved(event) }
    override func rightMouseDragged(with event: NSEvent) { moved(event) }

    private func moved(_ event: NSEvent) {
        if input.isAiming {
            // The first move after the lock contains the jump to the middle.
            if let locked = lockedAt {
                if event.timestamp > locked { lockedAt = nil }
                return
            }
            input.look(dx: Double(event.deltaX / picture.width), dy: Double(event.deltaY / picture.height))
        } else {
            input.pointerMoved(point(event))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = point(event)
        guard input.isAiming || (0...1).contains(p.x) && (0...1).contains(p.y) else { return }
        input.pointerDown(p)
    }

    override func mouseUp(with event: NSEvent) { input.pointerUp() }
    override func rightMouseDown(with event: NSEvent) { otherMouse(event, down: true) }
    override func rightMouseUp(with event: NSEvent) { otherMouse(event, down: false) }
    override func otherMouseDown(with event: NSEvent) { otherMouse(event, down: true) }
    override func otherMouseUp(with event: NSEvent) { otherMouse(event, down: false) }

    private func otherMouse(_ event: NSEvent, down: Bool) {
        guard let name = Keymap.mouseButton(event.buttonNumber) else { return }
        // Without a control, the second button is Android's Back.
        if !input.trigger(name, down: down), name == "mouse.right", draft == nil {
            input.perform(.key(GuestKey.back, down: down))
        }
    }

    private var turningWheel = Set<String>()

    override func scrollWheel(with event: NSEvent) {
        guard draft == nil, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else { return }
        let name = event.scrollingDeltaY > 0 ? "mouse.scrollUp" : "mouse.scrollDown"
        if input.isMapped(name) {
            guard turningWheel.insert(name).inserted, input.trigger(name, down: true) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                _ = self?.input.trigger(name, down: false)
                self?.turningWheel.remove(name)
            }
            return
        }
        // Android flings on its own once the finger is lifted.
        guard event.momentumPhase.isEmpty else { return }
        let step = event.hasPreciseScrollingDeltas ? 1.0 : 24.0
        input.scroll(dx: Double(event.scrollingDeltaX) * step / picture.width,
                     dy: Double(event.scrollingDeltaY) * step / picture.height, at: point(event))
    }

    // MARK: Keyboard

    private var isFullscreen: Bool { window?.styleMask.contains(.fullScreen) == true }

    override func keyDown(with event: NSEvent) {
        if let draft, !event.modifierFlags.contains(.command) {
            let isUsed = draft.press(Keymap.keyName(for: event) ?? "", isShifted: event.modifierFlags.contains(.shift))
            // Return is for the Done button, which the window finds.
            if isUsed || event.keyCode != 36 && !(event.keyCode == 53 && isFullscreen) { return }
        }
        if event.keyCode == 53, isFullscreen {
            onToggleFullscreen?()
            return
        }
        // Menus and window shortcuts had their turn; ⌘ never reaches the guest.
        guard !event.modifierFlags.contains(.command), draft == nil else { return super.keyDown(with: event) }
        guard !event.isARepeat else { return }
        let plain = event.modifierFlags.isDisjoint(with: [.control, .option])
        let typed = plain ? event.characters : event.charactersIgnoringModifiers
        if !input.keyDown(event.keyCode, name: Keymap.keyName(for: event), typed: typed?.first) {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) { input.keyUp(event.keyCode) }

    override func flagsChanged(with event: NSEvent) {
        guard draft == nil else { return }
        let names = Keymap.modifierNames(event.modifierFlags)
        for (code, name) in [(GuestKey.shift, "shift"), (GuestKey.control, "ctrl"), (GuestKey.alt, "alt")] {
            input.modifier(code, name: name, down: names.contains(name))
        }
    }

    func gamepadButton(_ name: String, down: Bool) {
        if draft?.binding != nil {
            if down { draft?.bind("pad." + name) }
        } else if draft == nil {
            input.gamepadButton(name, down: down)
        }
    }

    @objc func copy(_ sender: Any?) { input.shortcut("c") }
    @objc func cut(_ sender: Any?) { input.shortcut("x") }
    @objc func paste(_ sender: Any?) { onPaste?() }
    @objc override func selectAll(_ sender: Any?) { input.shortcut("a") }

    // MARK: Game controls

    /// Whether a key plays now. A text field in Android takes the keys for as long as it is open.
    var keysPlay: Bool { input.keymap.isOn && !input.keymap.controls.isEmpty && !input.isTyping }

    /// The caps lie on the picture while keys play, unless they are not wanted there.
    func showCaps() {
        caps.rootView = PlayingCaps(controls: input.keymap.controls)
        caps.isHidden = !keysPlay || !input.keymap.showsKeys || draft != nil
    }

    var isEditingControls: Bool { draft != nil }

    func editControls() {
        input.releaseAll()
        let draft = KeymapDraft(input.keymap), view = EditorView(rootView: KeymapEditor(draft: draft))
        draft.onSettings = { [weak self] in self?.showSettings() }
        view.sizingOptions = []
        view.frame = picture
        addSubview(view)
        (self.draft, editor) = (draft, view)
        showCaps()
        window?.makeFirstResponder(self)
    }

    /// Closes the editor and hands over what was made in it.
    func finishEditing() -> Keymap? {
        guard let draft else { return nil }
        // Also stops waiting for a key: the next one belongs to the game again.
        draft.select(nil)
        editor?.removeFromSuperview()
        (self.draft, editor) = (nil, nil)
        showCaps()
        window?.makeFirstResponder(self)
        return draft.keymap
    }

    /// Opens the settings of a control at its caps, and lets them follow.
    private func showSettings() {
        guard let draft, let editor, let window, let id = draft.selected, let caps = draft.openPlace else {
            settings?.popover.close()
            return settings = nil
        }
        let content = NSHostingController(rootView: ControlSettings(draft: draft, id: id))
        content.sizingOptions = .preferredContentSize
        let corner = window.convertPoint(toScreen: editor.convert(.zero, to: nil)), all = window.screen?.visibleFrame ?? window.frame
        let spot = SettingsSpot(for: content.sizeThatFits(in: CGSize(width: 1000, height: 1000)), at: caps, in: editor.bounds.size,
                                on: CGRect(x: all.minX - corner.x, y: corner.y - all.maxY, width: all.width, height: all.height))
        // A new key can make them too high for where they are.
        if let settings, settings.id == id, settings.edge == spot.edge { return settings.popover.positioningRect = spot.anchor }
        settings?.popover.close()
        let popover = NSPopover()
        // It closes with the selection, not with any click: dragging another control is one.
        popover.behavior = .applicationDefined
        popover.contentViewController = content
        popover.show(relativeTo: spot.anchor, of: editor, preferredEdge: spot.edge)
        settings = (popover, id, spot.edge)
    }
}

/// Where the settings of a control open: over the dimmed picture or beside the window, and never over
/// the bar. All of it is measured from the top left corner of the picture.
struct SettingsSpot {
    /// What they point at, and the side of it they are on. `minY` is above.
    var anchor: CGRect
    var edge: NSRectEdge

    /// The arrow, which the size of a popover's content leaves out.
    private static let arrow: CGFloat = 13

    init(for content: CGSize, at caps: CGRect, in picture: CGSize, on screen: CGRect) {
        let height = content.height + 2 * Self.arrow, isOnTheRight = caps.midX > picture.width / 2
        // Beside the caps they are centred, but a popover does not leave the screen at the top.
        let lowerEdge = max(caps.midY - height / 2, screen.minY) + height
        if caps.midY <= picture.height * 2 / 3, lowerEdge <= picture.height {
            (anchor, edge) = (caps, isOnTheRight ? .minX : .maxX)
        } else if caps.minY - screen.minY >= height {
            (anchor, edge) = (caps, .minY)
        } else {
            // A small window at the top of the screen: beside it, at the height of the caps.
            edge = screen.maxX - picture.width > -screen.minX ? .maxX : .minX
            anchor = CGRect(x: edge == .maxX ? picture.width - 1 : 0, y: caps.minY, width: 1, height: caps.height)
        }
    }
}

/// Like the picture under it, the editor reacts to the first click. The keyboard stays with the picture.
private final class EditorView: NSHostingView<KeymapEditor> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
}

/// Something to look at that lets every click through to the game.
final class PassiveHost<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
