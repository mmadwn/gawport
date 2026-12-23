import AppKit
import GawportCore
import GawportInput
import SwiftUI

/// The picture area of a player: shows frames and passes on mouse and keyboard.
final class PlayerSurface: NSView {
    let renderer: FrameRenderer
    let input: PlayerInput
    var onToggleFullscreen: (() -> Void)?
    var onMouseActivity: (() -> Void)?
    var onResize: (() -> Void)?
    var onControlsEdited: (() -> Void)?
    /// ⌘V: the owner moves the Mac's clipboard over before pasting.
    var onPaste: (() -> Void)?

    private let message = NSTextField(wrappingLabelWithString: "")
    private var draft: KeymapDraft?
    private var editor: NSView?

    var geometry: DisplayGeometry {
        didSet {
            renderer.geometry = geometry
            input.releaseAll()
            input.geometry = geometry
            editor?.frame = picture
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

        message.textColor = .secondaryLabelColor
        message.font = .systemFont(ofSize: 13)
        message.alignment = .center
        // Labels that wrap can be selected, which would take the keyboard along.
        message.isSelectable = false
        message.translatesAutoresizingMaskIntoConstraints = false
        addSubview(message)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: centerXAnchor),
            message.centerYAnchor.constraint(equalTo: centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -40),
        ])
        renderer.onFirstFrame = { [weak self] in self?.message.isHidden = true }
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

    func showMessage(_ text: String) {
        renderer.reset()
        message.stringValue = text
        message.isHidden = false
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
        editor?.frame = picture
        onResize?()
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
        trackingAreas.forEach(removeTrackingArea)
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
            if event.type == .mouseMoved { onMouseActivity?() }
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

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, window?.styleMask.contains(.fullScreen) == true {
            onToggleFullscreen?()
            return
        }
        // Menus and window shortcuts had their turn; ⌘ never reaches the guest.
        guard !event.modifierFlags.contains(.command) else { return super.keyDown(with: event) }
        guard !event.isARepeat, draft == nil else { return }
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

    // MARK: Controls editor

    var isEditingControls: Bool { draft != nil }

    func toggleControlsEditor() {
        if let draft {
            editor?.removeFromSuperview()
            editor = nil
            self.draft = nil
            input.keymap = draft.keymap
            onControlsEdited?()
            window?.makeFirstResponder(self)
        } else {
            input.releaseAll()
            let draft = KeymapDraft(input.keymap)
            let view = EditorView(rootView: KeymapEditor(draft: draft) { [weak self] in self?.toggleControlsEditor() })
            view.sizingOptions = []
            view.frame = picture
            addSubview(view)
            (self.draft, editor) = (draft, view)
        }
    }
}

/// Like the picture under it, the editor reacts to the first click.
private final class EditorView: NSHostingView<KeymapEditor> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
