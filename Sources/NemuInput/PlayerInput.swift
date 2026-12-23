import NemuCore

/// Turns what happens in the player window into touches and key presses in the
/// guest. Points are fractions of the upright picture, origin top left.
public final class PlayerInput {
    public typealias Point = (x: Double, y: Double)

    /// Touches the panel: position, whether the finger is down, finger number.
    public var onTouch: (_ x: Int, _ y: Int, _ down: Bool, _ finger: Int32) -> Void = { _, _, _, _ in }
    /// Presses or releases a Linux key code.
    public var onKey: (_ code: Int32, _ down: Bool) -> Void = { _, _ in }

    public var geometry: DisplayGeometry
    public var keymap: Keymap { didSet { releaseAll() } }
    /// A text field has focus, so keys type even where the keymap uses them.
    public var isTyping = false { didSet { if isTyping != oldValue { releaseAll() } } }

    private enum Finger {
        static let pointer: Int32 = 1, stick: Int32 = 2, firstButton: Int32 = 100
    }

    private var fingers: [Int32: Point] = [:]
    private var stickKeys = Set<String>()
    /// What each physical key did when it went down, so its release undoes
    /// exactly that, whatever modifiers or modes changed in between.
    private var held: [UInt16: Held] = [:]
    private enum Held { case mapped(String), key(Int32) }
    private var modifiers = Set<Int32>()

    public init(geometry: DisplayGeometry, keymap: Keymap = Keymap()) {
        self.geometry = geometry
        self.keymap = keymap
    }

    // MARK: Pointer

    public func pointerDown(_ p: Point) { put(Finger.pointer, at: p) }

    public func pointerMoved(_ p: Point) {
        if fingers[Finger.pointer] != nil { put(Finger.pointer, at: p) }
    }

    /// Lifts the finger wherever the pointer was let go, inside the picture or not.
    public func pointerUp() { lift(Finger.pointer) }

    private func put(_ finger: Int32, at p: Point) {
        fingers[finger] = p
        let panel = geometry.touchPoint(p.x, p.y)
        onTouch(panel.x, panel.y, true, finger)
    }

    private func lift(_ finger: Int32) {
        guard let p = fingers.removeValue(forKey: finger) else { return }
        let panel = geometry.touchPoint(p.x, p.y)
        onTouch(panel.x, panel.y, false, finger)
    }

    // MARK: Keyboard

    /// `name` is how a keymap refers to the key; `typed` is the character it
    /// produces with the current modifiers. Returns false for an unknown key.
    public func keyDown(_ keyCode: UInt16, name: String?, typed: Character?) -> Bool {
        guard held[keyCode] == nil else { return true }
        if let name, mapped(name, down: true) {
            held[keyCode] = .mapped(name)
            return true
        }
        if let code = GuestKey.special(keyCode) {
            // Outside a text field the Mac's delete key is Android's Back.
            let code = code == GuestKey.backspace && !isTyping ? GuestKey.back : code
            held[keyCode] = .key(code)
            onKey(code, true)
            return true
        }
        guard let typed, let stroke = GuestKey.typing(typed) else { return false }
        let shifted = modifiers.contains(GuestKey.shift)
        if stroke.shift == shifted {
            held[keyCode] = .key(stroke.code)
            onKey(stroke.code, true)
        } else {
            // Caps Lock, or a layout that shifts other keys than a US one.
            onKey(GuestKey.shift, stroke.shift)
            onKey(stroke.code, true)
            onKey(stroke.code, false)
            onKey(GuestKey.shift, shifted)
        }
        return true
    }

    public func keyUp(_ keyCode: UInt16) {
        switch held.removeValue(forKey: keyCode) {
        case .mapped(let name): _ = mapped(name, down: false)
        case .key(let code): onKey(code, false)
        case nil: break
        }
    }

    /// Shift, Control or Option changed. They work as keymap keys too.
    public func modifier(_ code: Int32, name: String, down: Bool) {
        if mapped(name, down: down) { return }
        guard down != modifiers.contains(code) else { return }
        if down { modifiers.insert(code) } else { modifiers.remove(code) }
        onKey(code, down)
    }

    /// Presses a key while Control is held, for ⌘C and its friends.
    public func shortcut(_ character: Character) {
        guard let code = GuestKey.typing(character)?.code else { return }
        for (code, down) in [(GuestKey.control, true), (code, true), (code, false), (GuestKey.control, false)] {
            onKey(code, down)
        }
    }

    /// Lets go of everything, for when the window stops receiving events: a
    /// finger or key would stay down in the guest for good.
    public func releaseAll() {
        fingers.keys.forEach(lift)
        stickKeys.removeAll()
        for case .key(let code) in held.values { onKey(code, false) }
        held.removeAll()
        modifiers.forEach { onKey($0, false) }
        modifiers.removeAll()
    }

    // MARK: Keymap

    /// A mouse button or wheel direction bound to a keymap key.
    public func mouseButton(_ name: String, down: Bool) -> Bool {
        keymap.mouse[name].map { mapped($0, down: down) } ?? false
    }

    /// Returns true when the key belongs to the keymap and was used by it.
    private func mapped(_ name: String, down: Bool) -> Bool {
        guard keymap.isOn, !isTyping || !down else { return false }
        if let stick = keymap.stick, [stick.up, stick.down, stick.left, stick.right].contains(name) {
            if down { stickKeys.insert(name) } else { stickKeys.remove(name) }
            moveStick(stick)
            return true
        }
        guard let index = keymap.buttons.firstIndex(where: { $0.key == name }) else { return false }
        let finger = Finger.firstButton + Int32(index)
        if down {
            if fingers[finger] == nil { put(finger, at: (keymap.buttons[index].x, keymap.buttons[index].y)) }
        } else {
            lift(finger)
        }
        return true
    }

    private func moveStick(_ stick: Keymap.Stick) {
        func axis(_ minus: String, _ plus: String) -> Double {
            (stickKeys.contains(plus) ? 1 : 0) - (stickKeys.contains(minus) ? 1 : 0)
        }
        let dx = axis(stick.left, stick.right), dy = axis(stick.up, stick.down)
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return lift(Finger.stick) }
        // The radius is a fraction of the short side, so the throw is round.
        let size = geometry.upright
        let radius = stick.radius * Double(min(size.width, size.height))
        put(Finger.stick, at: (stick.x + dx / length * radius / Double(size.width),
                               stick.y + dy / length * radius / Double(size.height)))
    }
}
