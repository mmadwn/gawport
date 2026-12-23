import AppKit
import NemuCore
import NemuInput

/// The picture area of a player: shows frames and passes on mouse and keyboard.
final class PlayerSurface: NSView {
    let renderer: FrameRenderer
    let input: PlayerInput
    var onToggleFullscreen: (() -> Void)?
    var onMouseActivity: (() -> Void)?
    var onResize: (() -> Void)?
    var onKeymapEdited: (() -> Void)?
    /// ⌘V: the owner moves the Mac's clipboard over before pasting.
    var onPaste: (() -> Void)?

    private let overlay: KeymapOverlay
    private let message = NSTextField(labelWithString: "")

    var geometry: DisplayGeometry {
        didSet {
            renderer.geometry = geometry
            input.releaseAll()
            input.geometry = geometry
            layoutOverlay()
        }
    }

    init(geometry: DisplayGeometry, keymap: Keymap) {
        self.geometry = geometry
        renderer = FrameRenderer(geometry: geometry)
        input = PlayerInput(geometry: geometry, keymap: keymap)
        overlay = KeymapOverlay(keymap: keymap)
        super.init(frame: .zero)
        wantsLayer = true
        layer = renderer.layer
        layer?.backgroundColor = .black

        message.textColor = .secondaryLabelColor
        message.font = .systemFont(ofSize: 13)
        message.translatesAutoresizingMaskIntoConstraints = false
        addSubview(message)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: centerXAnchor),
            message.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        renderer.onFirstFrame = { [weak self] in self?.message.isHidden = true }
        overlay.autoresizingMask = []
        overlay.onChange = { [weak self] in
            guard let self else { return }
            self.input.keymap = self.overlay.keymap
        }
        addSubview(overlay)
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

    private func layoutOverlay() { overlay.frame = picture }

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
        layoutOverlay()
        onResize?()
    }

    // MARK: Mouse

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

    override func mouseMoved(with event: NSEvent) { onMouseActivity?() }

    override func mouseDown(with event: NSEvent) {
        let p = point(event)
        guard (0...1).contains(p.x), (0...1).contains(p.y) else { return }
        input.pointerDown(p)
    }

    override func mouseDragged(with event: NSEvent) { input.pointerMoved(point(event)) }
    override func mouseUp(with event: NSEvent) { input.pointerUp() }

    override func rightMouseDown(with event: NSEvent) {
        if !input.mouseButton("right", down: true) { super.rightMouseDown(with: event) }
    }

    override func rightMouseUp(with event: NSEvent) {
        if !input.mouseButton("right", down: false) { super.rightMouseUp(with: event) }
    }

    override func otherMouseDown(with event: NSEvent) { otherMouse(event, down: true) }
    override func otherMouseUp(with event: NSEvent) { otherMouse(event, down: false) }

    private func otherMouse(_ event: NSEvent, down: Bool) {
        guard let name = Keymap.mouseButtonName(event.buttonNumber) else { return }
        _ = input.mouseButton(name, down: down)
    }

    private var turningWheel = Set<String>()

    override func scrollWheel(with event: NSEvent) {
        let name = event.scrollingDeltaY > 0 ? "scrollUp" : "scrollDown"
        guard !turningWheel.contains(name), input.mouseButton(name, down: true) else { return }
        turningWheel.insert(name)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            _ = self?.input.mouseButton(name, down: false)
            self?.turningWheel.remove(name)
        }
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, window?.styleMask.contains(.fullScreen) == true {
            onToggleFullscreen?()
            return
        }
        // Menus and window shortcuts had their turn; ⌘ never reaches the guest.
        guard !event.modifierFlags.contains(.command) else { return super.keyDown(with: event) }
        guard !event.isARepeat else { return }
        let plain = event.modifierFlags.isDisjoint(with: [.control, .option])
        let typed = plain ? event.characters : event.charactersIgnoringModifiers
        if !input.keyDown(event.keyCode, name: Keymap.keyName(for: event), typed: typed?.first) {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) { input.keyUp(event.keyCode) }

    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags
        input.modifier(GuestKey.shift, name: "shift", down: flags.contains(.shift))
        input.modifier(GuestKey.control, name: "ctrl", down: flags.contains(.control))
        input.modifier(GuestKey.alt, name: "alt", down: flags.contains(.option))
    }

    @objc func copy(_ sender: Any?) { input.shortcut("c") }
    @objc func cut(_ sender: Any?) { input.shortcut("x") }
    @objc func paste(_ sender: Any?) { onPaste?() }
    @objc override func selectAll(_ sender: Any?) { input.shortcut("a") }

    func toggleKeymapEditor() {
        overlay.keymap = input.keymap
        overlay.isHidden.toggle()
        if overlay.isHidden { onKeymapEdited?() }
        window?.makeFirstResponder(self)
    }
}
