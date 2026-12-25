import Foundation
import GawportCore

/// Turns what happens in the player window into touches and key presses in the
/// guest. Points are fractions of the upright picture, origin top left.
@MainActor
public final class PlayerInput {
    public typealias Point = (x: Double, y: Double)

    /// What reaches the guest, before it is fitted to one instance's panel.
    /// This is what a macro records and what other players mirror.
    public enum Action: Codable, Equatable, Sendable {
        case touch(x: Double, y: Double, down: Bool, finger: Int32)
        /// A Linux key code.
        case key(Int32, down: Bool)
    }

    /// Touches the panel: position, whether the finger is down, finger number.
    public var onTouch: (_ x: Int, _ y: Int, _ down: Bool, _ finger: Int32) -> Void = { _, _, _, _ in }
    /// Presses or releases a Linux key code.
    public var onKey: (_ code: Int32, _ down: Bool) -> Void = { _, _ in }
    /// Sees every action made here, but not the ones replayed with `perform`.
    public var onAction: ((Action) -> Void)?
    /// An aim control wants the pointer locked, or gives it back.
    public var onAimChange: ((Bool) -> Void)?
    /// Runs something repeatedly and returns how to stop it. Tests replace it.
    public var every: (_ seconds: Double, _ run: @escaping @MainActor () -> Void) -> () -> Void = { seconds, run in
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { _ in
            MainActor.assumeIsolated(run)
        }
        return { timer.invalidate() }
    }

    public var geometry: DisplayGeometry { didSet { keymap = keymap.fitted(to: geometry.upright.aspect) } }
    /// Always fits the picture.
    public var keymap: Keymap {
        didSet {
            keymap = keymap.fitted(to: geometry.upright.aspect)
            if keymap != oldValue { releaseAll() }
        }
    }
    /// A text field has focus, so keys type even where the keymap uses them.
    public var isTyping = false { didSet { if isTyping != oldValue { releaseAll() } } }
    public private(set) var isAiming = false { didSet { if isAiming != oldValue { onAimChange?(isAiming) } } }

    private enum Finger {
        static let pointer: Int32 = 1, scroll: Int32 = 2, firstControl: Int32 = 100
    }

    private var fingers: [Int32: Point] = [:]
    private var pointer: Point = (0.5, 0.5)
    /// Keymap keys that are down, by the control they drive.
    private var pressed: [UUID: Set<String>] = [:]
    private var tapping: [UUID: () -> Void] = [:]
    private var scrollEnd: (() -> Void)?
    private var padTurn: Point = (0, 0)
    private var padTurning: (() -> Void)?
    /// What each physical key did when it went down, so its release undoes
    /// exactly that, whatever modifiers or modes changed in between.
    private var held: [UInt16: Held] = [:]
    private enum Held { case mapped(String), key(Int32) }
    private var modifiers = Set<Int32>()

    public init(geometry: DisplayGeometry, keymap: Keymap = Keymap()) {
        self.geometry = geometry
        self.keymap = keymap.fitted(to: geometry.upright.aspect)
    }

    // MARK: Output

    private func emit(_ action: Action) {
        perform(action)
        onAction?(action)
    }

    /// Plays an action from somewhere else: a macro, or another player.
    public func perform(_ action: Action) {
        switch action {
        case .touch(let x, let y, let down, let finger):
            let panel = geometry.touchPoint(x, y)
            onTouch(panel.x, panel.y, down, finger)
        case .key(let code, let down): onKey(code, down)
        }
    }

    private func put(_ finger: Int32, at p: Point) {
        fingers[finger] = p
        emit(.touch(x: p.x, y: p.y, down: true, finger: finger))
    }

    private func lift(_ finger: Int32) {
        guard let p = fingers.removeValue(forKey: finger) else { return }
        emit(.touch(x: p.x, y: p.y, down: false, finger: finger))
    }

    private func key(_ code: Int32, _ down: Bool) { emit(.key(code, down: down)) }

    // MARK: Pointer

    public func pointerDown(_ p: Point) {
        if isAiming { return _ = trigger("mouse.left", down: true) }
        pointer = p
        put(Finger.pointer, at: p)
    }

    public func pointerMoved(_ p: Point) {
        pointer = p
        if fingers[Finger.pointer] != nil { put(Finger.pointer, at: p) }
        for control in keymap.controls where control.kind == .skill && pressed[control.id]?.isEmpty == false {
            aimSkill(control)
        }
    }

    /// Lifts the finger wherever the pointer was let go, inside the picture or not.
    public func pointerUp() {
        _ = trigger("mouse.left", down: false)
        lift(Finger.pointer)
    }

    /// Scrolls with a finger, which every app understands. `dx` and `dy` are
    /// fractions of the picture.
    public func scroll(dx: Double, dy: Double, at p: Point) {
        guard !isAiming else { return }
        let now = fingers[Finger.scroll] ?? p
        if fingers[Finger.scroll] == nil { put(Finger.scroll, at: p) }
        let next: Point = (now.x + dx, now.y + dy)
        // A long scroll needs several strokes, like a thumb does.
        if (0.02...0.98).contains(next.x), (0.02...0.98).contains(next.y) {
            put(Finger.scroll, at: next)
        } else {
            lift(Finger.scroll)
        }
        scrollEnd?()
        scrollEnd = every(0.12) { [weak self] in self?.endScroll() }
    }

    private func endScroll() {
        scrollEnd?()
        scrollEnd = nil
        lift(Finger.scroll)
    }

    // MARK: Keyboard

    /// `name` is how a keymap refers to the key; `typed` is the character it
    /// produces with the current modifiers. Returns false for an unknown key.
    public func keyDown(_ keyCode: UInt16, name: String?, typed: Character?) -> Bool {
        guard held[keyCode] == nil else { return true }
        if let name, trigger(name, down: true) {
            held[keyCode] = .mapped(name)
            return true
        }
        if let code = GuestKey.special(keyCode) {
            // Outside a text field the Mac's delete key is Android's Back.
            let code = code == GuestKey.backspace && !isTyping ? GuestKey.back : code
            held[keyCode] = .key(code)
            key(code, true)
            return true
        }
        guard let typed, let stroke = GuestKey.typing(typed) else { return false }
        let shifted = modifiers.contains(GuestKey.shift)
        if stroke.shift == shifted {
            held[keyCode] = .key(stroke.code)
            key(stroke.code, true)
        } else {
            // Caps Lock, or a layout that shifts other keys than a US one.
            key(GuestKey.shift, stroke.shift)
            key(stroke.code, true)
            key(stroke.code, false)
            key(GuestKey.shift, shifted)
        }
        return true
    }

    public func keyUp(_ keyCode: UInt16) {
        switch held.removeValue(forKey: keyCode) {
        case .mapped(let name): _ = trigger(name, down: false)
        case .key(let code): key(code, false)
        case nil: break
        }
    }

    /// Shift, Control or Option changed. They work as keymap keys too.
    public func modifier(_ code: Int32, name: String, down: Bool) {
        if trigger(name, down: down) { return }
        guard down != modifiers.contains(code) else { return }
        if down { modifiers.insert(code) } else { modifiers.remove(code) }
        key(code, down)
    }

    /// Presses a key while Control is held, for ⌘C and its friends.
    public func shortcut(_ character: Character) {
        guard let code = GuestKey.typing(character)?.code else { return }
        for (code, down) in [(GuestKey.control, true), (code, true), (code, false), (GuestKey.control, false)] {
            key(code, down)
        }
    }

    /// Lets go of everything, for when the window stops receiving events: a
    /// finger or key would stay down in the guest for good.
    public func releaseAll() {
        tapping.values.forEach { $0() }
        tapping.removeAll()
        scrollEnd?()
        scrollEnd = nil
        padTurning?()
        padTurning = nil
        fingers.keys.forEach(lift)
        pressed.removeAll()
        for case .key(let code) in held.values { key(code, false) }
        held.removeAll()
        modifiers.forEach { key($0, false) }
        modifiers.removeAll()
        isAiming = false
    }

    // MARK: Controls

    /// Presses or releases a key, mouse button or gamepad button by name.
    /// Returns true when a control used it.
    public func trigger(_ name: String, down: Bool) -> Bool {
        let users = keymap.controls.enumerated().filter { $0.element.keys.contains(name) }
        guard keymap.isOn, !isTyping || !down, !users.isEmpty else { return false }
        for (index, control) in users {
            var keys = pressed[control.id] ?? []
            let wasHeld = !keys.isEmpty
            if down { keys.insert(name) } else { keys.remove(name) }
            pressed[control.id] = keys
            let finger = Finger.firstControl + Int32(index)
            switch control.kind {
            case .stick:
                func axis(_ minus: Int, _ plus: Int) -> Double {
                    (keys.contains(control.keys[plus]) ? 1 : 0) - (keys.contains(control.keys[minus]) ? 1 : 0)
                }
                push(control, finger, dx: axis(1, 3), dy: axis(0, 2))
            case .button:
                if wasHeld == !keys.isEmpty { continue }
                if down { press(control, finger) } else { release(control, finger) }
            case .skill:
                if wasHeld == !keys.isEmpty { continue }
                if down {
                    put(finger, at: (control.x, control.y))
                    aimSkill(control)
                } else {
                    lift(finger)
                }
            case .aim:
                if down { toggleAim(finger) }
            }
        }
        return true
    }

    /// Whether a control uses this key right now.
    public func isMapped(_ name: String) -> Bool {
        keymap.isOn && !isTyping && keymap.controls.contains { $0.keys.contains(name) }
    }

    private func finger(of control: Keymap.Control) -> Int32 {
        Finger.firstControl + Int32(keymap.controls.firstIndex { $0.id == control.id } ?? 0)
    }

    private func press(_ control: Keymap.Control, _ finger: Int32) {
        put(finger, at: (control.x, control.y))
        guard control.tapsPerSecond > 0 else { return }
        // Down for one half of the time, up for the other.
        tapping[control.id] = every(0.5 / control.tapsPerSecond) { [weak self] in
            guard let self else { return }
            if fingers[finger] == nil { put(finger, at: (control.x, control.y)) } else { lift(finger) }
        }
    }

    private func release(_ control: Keymap.Control, _ finger: Int32) {
        tapping.removeValue(forKey: control.id)?()
        lift(finger)
    }

    /// Moves a stick's knob; `dx` and `dy` run -1...1. Zero lets go.
    private func push(_ control: Keymap.Control, _ finger: Int32, dx: Double, dy: Double) {
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return lift(finger) }
        // Games read the first touch as the stick's center.
        if fingers[finger] == nil { put(finger, at: (control.x, control.y)) }
        let reach = min(length, 1) / length
        put(finger, at: offset(control, dx * reach, dy * reach))
    }

    /// A point `dx`, `dy` radii away from a control. The picture is not
    /// square, so equal steps differ per axis.
    private func offset(_ control: Keymap.Control, _ dx: Double, _ dy: Double) -> Point {
        let size = geometry.upright
        let radius = control.radius * Double(min(size.width, size.height))
        return (control.x + dx * radius / Double(size.width), control.y + dy * radius / Double(size.height))
    }

    /// Characters stand in the middle, so the skill points from there to the
    /// pointer. It is at full strength a third of the short side away.
    private func aimSkill(_ control: Keymap.Control) {
        let size = geometry.upright, short = Double(min(size.width, size.height)) / 3
        var dx = (pointer.x - 0.5) * Double(size.width) / short, dy = (pointer.y - 0.5) * Double(size.height) / short
        let length = (dx * dx + dy * dy).squareRoot()
        if length > 1 { (dx, dy) = (dx / length, dy / length) }
        put(finger(of: control), at: offset(control, dx, dy))
    }

    private func toggleAim(_ finger: Int32) {
        isAiming.toggle()
        lift(finger)
    }

    /// The mouse moved while the pointer is locked. `dx` and `dy` are
    /// fractions of the picture.
    public func look(dx: Double, dy: Double) {
        guard isAiming, let control = aimControl else { return }
        drag(control, dx: dx, dy: dy)
    }

    private var aimControl: Keymap.Control? { keymap.controls.first { $0.kind == .aim } }

    private func drag(_ control: Keymap.Control, dx: Double, dy: Double) {
        let finger = finger(of: control)
        if fingers[finger] == nil { put(finger, at: (control.x, control.y)) }
        let from = fingers[finger] ?? (control.x, control.y)
        let to: Point = (from.x + dx * control.sensitivity, from.y + dy * control.sensitivity)
        put(finger, at: to)
        let edge = offset(control, 1, 1)
        if abs(to.x - control.x) > edge.x - control.x || abs(to.y - control.y) > edge.y - control.y {
            // Out of room: start the next stroke from the middle.
            lift(finger)
        }
    }

    // MARK: Gamepad

    /// The left stick drives the first stick control, the right one the view.
    /// Both run -1...1, with y pointing down.
    public func gamepadSticks(left: Point, right: Point) {
        guard keymap.isOn, !isTyping else { return }
        func live(_ p: Point) -> Point { (p.x * p.x + p.y * p.y).squareRoot() < 0.15 ? (0, 0) : p }
        let l = live(left), r = live(right)
        if let stick = keymap.controls.first(where: { $0.kind == .stick }), pressed[stick.id]?.isEmpty != false {
            push(stick, finger(of: stick), dx: l.x, dy: l.y)
        }
        // A stick holds a direction, but a view only turns while it is dragged.
        padTurn = r
        if r == (0, 0) {
            padTurning?()
            padTurning = nil
            if !isAiming, let aim = aimControl { lift(finger(of: aim)) }
        } else if padTurning == nil {
            padTurning = every(1.0 / 60) { [weak self] in
                guard let self, let aim = aimControl else { return }
                drag(aim, dx: padTurn.x * 0.012, dy: padTurn.y * 0.02)
            }
        }
    }

    /// A gamepad button. Buttons without a control steer Android itself.
    public func gamepadButton(_ name: String, down: Bool) {
        if trigger("pad." + name, down: down) { return }
        let codes: [String: Int32] = ["up": 103, "down": 108, "left": 105, "right": 106,
                                      "a": GuestKey.enter, "b": GuestKey.back, "home": 102]
        if let code = codes[name] { key(code, down) }
    }
}
