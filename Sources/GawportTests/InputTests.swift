import Foundation
import GawportCore
import GawportInput

/// Records what reaches the guest, and runs timers by hand.
@MainActor
private final class Guest {
    var touches: [(x: Int, y: Int, down: Bool, finger: Int32)] = []
    var keys: [String] = []
    let input: PlayerInput

    var ticks: [() -> Void] = []
    var actions: [PlayerInput.Action] = []

    init(_ geometry: DisplayGeometry = DisplayGeometry(panel: PixelSize(720, 1600)), controls: Bool = false,
         _ custom: [Keymap.Control]? = nil) {
        var keymap = custom.map { Keymap(controls: $0) } ?? Keymap()
        keymap.isOn = controls || custom != nil
        input = PlayerInput(geometry: geometry, keymap: keymap)
        input.onTouch = { [unowned self] in touches.append(($0, $1, $2, $3)) }
        input.onKey = { [unowned self] in keys.append(($1 ? "+" : "-") + String($0)) }
        input.onAction = { [unowned self] in actions.append($0) }
        input.every = { [unowned self] _, run in
            ticks.append(run)
            return { [unowned self] in ticks.removeAll() }
        }
    }

    /// Upright picture points of the touches so far, on an unrotated panel.
    var points: [String] { touches.map { "\($0.x),\($0.y)\($0.down ? "" : " up")" } }

    func press(_ keyCode: UInt16, _ name: String, _ typed: Character? = nil) {
        _ = input.keyDown(keyCode, name: name, typed: typed ?? name.first)
        input.keyUp(keyCode)
    }
}

/// The files in Resources/controls, as they ship.
@MainActor
func testShippedControls() {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/controls")
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    expect(files.count >= 2, "there are some: \(files.count)")
    for file in files {
        let name = file.lastPathComponent
        guard file.pathExtension == "json", let map = try? Keymap.read(file) else { expect(false, "\(name) is read"); continue }
        // This one only says how its game is drawn.
        if map.controls.isEmpty { expect((try? String(contentsOf: file, encoding: .utf8))?.contains("usesAngle") == true, "\(name): it says something"); continue }
        let keys = map.controls.flatMap(\.keys)
        expect(Set(keys).count == keys.count, "\(name): every key does one thing")
        // Without a camera, a left click touches what is under the pointer and never plays.
        expect(!keys.contains("mouse.left") || map.controls.contains { $0.kind == .aim }, "\(name): the left button reaches its control")
        expect(map.aspect != nil && map.controls.allSatisfy { !$0.keys.isEmpty && !$0.label.isEmpty }, "\(name): it says where it was measured, and every control has a key and a name")
        for shape in [16.0 / 9, 16.0 / 10, 2.4] {
            let spots = map.fitted(to: shape).controls
            expect(spots.allSatisfy { $0.x > 0 && $0.x < 1 }, "\(name): every control is on a picture of \(shape)")
        }
    }
}

/// Games keep a button at its distance from the corner, so on another shape it is another fraction.
@MainActor
func testControlsFitTheShape() {
    var map = Keymap(controls: [.init(.button, keys: ["a"], x: 0.1, y: 0.8), .init(.button, keys: ["b"], x: 0.9, y: 0.8)])
    let wide = DisplayGeometry(panel: PixelSize(2000, 1000)), narrow = DisplayGeometry(panel: PixelSize(1800, 1000))
    func touch(_ geometry: DisplayGeometry, _ key: String) -> Int {
        let guest = Guest(geometry)
        guest.input.keymap = map
        _ = guest.input.trigger(key, down: true)
        return guest.touches.last?.x ?? -1
    }
    expect(touch(narrow, "a") == 180 && touch(narrow, "b") == 1620, "without a shape they are fractions, as in every older file")
    map.aspect = 2
    expect(touch(wide, "b") == 1800 && touch(narrow, "a") == 200 && touch(narrow, "b") == 1600, "with one they keep their distance: \(touch(narrow, "b"))")
    // Where two games have a button, seen on devices of 20:9, 16:9 and 16:10.
    var seen = Keymap(controls: [.init(.button, keys: ["a"], x: 0.919, y: 0.822)])
    seen.aspect = 1600.0 / 720
    func isNear(_ shape: Double, _ x: Double, _ y: Double) -> Bool {
        let spot = seen.fitted(to: shape).controls[0]
        return abs(spot.x - x) < 0.005 && abs(spot.y - y) < 0.005
    }
    expect(isNear(16.0 / 9, 0.899, 0.822) && isNear(1.6, 0.899, 0.838), "in the corner: \(seen.fitted(to: 1.6).controls[0])")
    seen.controls = [.init(.button, keys: ["a"], x: 0.829, y: 0.853)]
    seen.isCentered = true
    expect(isNear(16.0 / 9, 0.911, 0.853) && isNear(1.6, 0.911, 0.867), "or around the middle: \(seen.fitted(to: 1.6).controls[0])")
    let turned = Guest(DisplayGeometry(panel: PixelSize(1000, 1800)))
    turned.input.keymap = map
    expect(turned.input.keymap.controls == map.controls, "the upright picture before the game turns it changes nothing")
    turned.input.geometry = DisplayGeometry(panel: PixelSize(1000, 1800), rotation: 1)
    expect(abs(turned.input.keymap.controls[1].x - 1600.0 / 1800) < 1e-9, "and then they fit: \(turned.input.keymap.controls[1].x)")
}

/// Finding M6: letting go of the mouse outside the picture left the finger down.
@MainActor
func testPointer() {
    let g = Guest()
    g.input.pointerDown((0.5, 0.5))
    g.input.pointerMoved((1.4, 0.5))
    g.input.pointerUp()
    expect(g.touches.map(\.down) == [true, true, false], "a drag that ends outside still lifts the finger")
    expect(g.touches.last.map { $0.x == 719 && $0.y == 800 } == true, "it lifts at the edge it left through")
    g.input.pointerUp()
    g.input.pointerMoved((0.2, 0.2))
    expect(g.touches.count == 3, "nothing is touched without a press")

    g.input.pointerDown((0.1, 0.1))
    _ = g.input.keyDown(0, name: "a", typed: "a")
    g.input.releaseAll()
    expect(g.touches.last?.down == false && g.keys == ["+30", "-30"], "losing the window lets go of everything")
}

@MainActor
func testTyping() {
    let g = Guest()
    g.press(0, "a", "a")
    expect(g.keys == ["+30", "-30"], "a letter is pressed and released as a key")
    g.keys = []
    g.input.modifier(GuestKey.shift, name: "shift", down: true)
    g.press(18, "1", "!")
    g.input.modifier(GuestKey.shift, name: "shift", down: false)
    expect(g.keys == ["+42", "+2", "-2", "-42"], "Shift+1 types an exclamation mark: \(g.keys)")
    g.keys = []
    g.press(0, "a", "A")
    expect(g.keys == ["+42", "+30", "-30", "-42"], "Caps Lock types a capital: \(g.keys)")
    g.keys = []
    g.press(51, "delete")
    g.input.isTyping = true
    g.press(51, "delete")
    expect(g.keys == ["+158", "-158", "+14", "-14"], "delete goes back, or erases in a text field")
    g.keys = []
    g.input.shortcut("v")
    expect(g.keys == ["+29", "+47", "-47", "-29"], "paste is Control+V in the guest")
    expect(!g.input.keyDown(99, name: "字", typed: "字"), "a character without a key is reported")
    for (character, code) in [("q", 16), ("p", 25), ("l", 38), ("m", 50), ("0", 11), ("/", 53)] as [(Character, Int32)] {
        expect(GuestKey.typing(character)?.code == code, "\(character) is key \(code)")
    }
}

@MainActor
func testGameControls() {
    let g = Guest(controls: true)
    _ = g.input.keyDown(13, name: "w", typed: "w")
    expect(g.keys.isEmpty && g.points == ["72,1152", "72,1098"], "W presses the stick, then pushes it up: \(g.points)")
    _ = g.input.keyDown(2, name: "d", typed: "d")
    g.input.keyUp(13)
    g.input.keyUp(2)
    expect(g.touches.map(\.down) == [true, true, true, true, false], "the stick follows both keys, then lets go")

    g.touches = []
    g.input.isTyping = true
    g.press(13, "w")
    expect(g.touches.isEmpty && g.keys == ["+17", "-17"], "keys type while a text field has focus")
    g.input.isTyping = false

    // A landscape game on a portrait panel: controls sit on the upright picture.
    let game = Guest(DisplayGeometry(panel: PixelSize(720, 1600), rotation: 1), controls: true)
    game.press(38, "j")
    expect(game.touches.first.map { $0.x == 503 && $0.y == 1408 } == true, "buttons turn with the game: \(game.touches)")

    g.touches = []
    _ = g.input.keyDown(38, name: "j", typed: "j")
    g.input.keymap.isOn = false
    expect(g.touches.map(\.down) == [true, false], "switching controls off lifts held buttons")
}

@MainActor
func testOtherControls() {
    // Auto-tap: down, up, down... for as long as the key is held.
    let tap = Guest(DisplayGeometry(panel: PixelSize(1000, 1000)), [.init(.button, keys: ["j", "pad.a"], x: 0.5, y: 0.5, tapsPerSecond: 10)])
    _ = tap.input.trigger("j", down: true)
    for _ in 0..<3 { tap.ticks.forEach { $0() } }
    expect(tap.touches.map(\.down) == [true, false, true, false], "a held key taps over and over")
    _ = tap.input.trigger("j", down: false)
    expect(tap.ticks.isEmpty && tap.touches.last?.down == false, "letting go stops it with the finger up")
    tap.touches = []
    tap.input.gamepadButton("a", down: true)
    _ = tap.input.trigger("j", down: true)
    tap.input.gamepadButton("a", down: false)
    expect(tap.touches.count == 1, "two keys on one control are one finger")

    // Aimed skill: hold, point, let go.
    let cast = Guest(DisplayGeometry(panel: PixelSize(1000, 1000)), [.init(.skill, keys: ["q"], x: 0.8, y: 0.8, radius: 0.1)])
    cast.input.pointerMoved((0.5, 0.0))
    _ = cast.input.trigger("q", down: true)
    cast.input.pointerMoved((0.5 + 1.0 / 6, 0.5))
    _ = cast.input.trigger("q", down: false)
    expect(cast.points == ["800,800", "800,700", "850,800", "850,800 up"],
           "a skill is aimed from the middle of the picture to the pointer: \(cast.points)")

    // Camera: the pointer is locked and the mouse drags the view.
    let shoot = Guest(DisplayGeometry(panel: PixelSize(1000, 1000)), [
        .init(.aim, keys: ["`"], x: 0.5, y: 0.5, radius: 0.1), .init(.button, keys: ["mouse.left"], x: 0.9, y: 0.9),
    ])
    var locked: [Bool] = []
    shoot.input.onAimChange = { locked.append($0) }
    shoot.input.look(dx: 0.05, dy: 0)
    expect(shoot.touches.isEmpty, "the view only turns while the pointer is locked")
    _ = shoot.input.trigger("`", down: true)
    _ = shoot.input.trigger("`", down: false)
    shoot.input.look(dx: 0.06, dy: 0)
    shoot.input.look(dx: 0.06, dy: 0)
    shoot.input.look(dx: 0.01, dy: 0.02)
    expect(shoot.points == ["500,500", "560,500", "620,500", "620,500 up", "500,500", "510,520"],
           "at the edge of its room the drag starts over in the middle: \(shoot.points)")
    shoot.touches = []
    shoot.input.pointerDown((0.1, 0.1))
    shoot.input.pointerUp()
    expect(shoot.points == ["900,900", "900,900 up"], "a click fires instead of touching the pointer's place")
    shoot.input.releaseAll()
    expect(locked == [true, false] && !shoot.input.isAiming, "losing the window gives the pointer back")
}

@MainActor
func testGamepadAndScroll() {
    let g = Guest(DisplayGeometry(panel: PixelSize(1000, 1000)), [
        .init(.stick, keys: ["w", "a", "s", "d"], x: 0.2, y: 0.8, radius: 0.1), .init(.aim, keys: ["`"], x: 0.6, y: 0.5, radius: 0.2),
    ])
    g.input.gamepadSticks(left: (0.05, 0.05), right: (0, 0))
    expect(g.touches.isEmpty, "a stick at rest is not exactly zero")
    g.input.gamepadSticks(left: (0.5, 0), right: (0, 0))
    expect(g.points == ["200,800", "250,800"], "half a push is half the way: \(g.points)")
    g.input.gamepadSticks(left: (0, 0), right: (1, 0))
    g.touches = []
    g.ticks.forEach { $0() }
    g.ticks.forEach { $0() }
    expect(g.points == ["600,500", "612,500", "624,500"], "the right stick keeps turning the view: \(g.points)")
    g.input.gamepadSticks(left: (0, 0), right: (0, 0))
    expect(g.ticks.isEmpty && g.touches.last?.down == false, "and stops with it")

    let menu = Guest()
    menu.input.gamepadButton("b", down: true)
    menu.input.gamepadButton("b", down: false)
    expect(menu.keys == ["+158", "-158"], "without controls, B goes back")

    let list = Guest(DisplayGeometry(panel: PixelSize(1000, 1000)))
    list.input.scroll(dx: 0, dy: -0.1, at: (0.5, 0.5))
    list.input.scroll(dx: 0, dy: -0.1, at: (0.5, 0.5))
    list.ticks.last?()
    expect(list.points == ["500,500", "500,400", "500,300", "500,300 up"], "scrolling is a swipe: \(list.points)")
}

@MainActor
func testMacro() async {
    let g = Guest(controls: true)
    let recorder = MacroRecorder()
    g.input.onAction = { recorder.add($0) }
    g.input.pointerDown((0.25, 0.5))
    g.input.pointerUp()
    g.press(0, "x", "x")
    let macro = recorder.finish()
    expect(macro.steps.map(\.action) == [.touch(x: 0.25, y: 0.5, down: true, finger: 1), .touch(x: 0.25, y: 0.5, down: false, finger: 1),
                                         .key(45, down: true), .key(45, down: false)], "a macro records touches and keys")

    // Played on a landscape game it lands on the same part of the picture.
    let other = Guest(DisplayGeometry(panel: PixelSize(720, 1600), rotation: 1))
    await macro.play(times: 2, speed: 100) { other.input.perform($0) }
    expect(other.touches.count == 4 && other.touches[0].x == 360 && other.touches[0].y == 400, "it fits another screen")
    expect(other.actions.isEmpty, "what is played back is not recorded or mirrored again")

    let half = Macro(steps: [.init(at: 0, action: .touch(x: 0.5, y: 0.5, down: true, finger: 1)),
                             .init(at: 0, action: .key(30, down: true)),
                             .init(at: 60, action: .key(30, down: false))], duration: 60)
    let stopped = Guest()
    let playing = Task { await half.play { stopped.input.perform($0) } }
    while stopped.touches.isEmpty || stopped.keys.isEmpty { await Task.yield() }
    playing.cancel()
    await playing.value
    expect(stopped.touches.map(\.down) == [true, false] && stopped.keys == ["+30", "-30"],
           "stopping halfway lets go of everything: \(stopped.keys)")
    let data = (try? JSONEncoder().encode(macro)) ?? Data()
    expect((try? JSONDecoder().decode(Macro.self, from: data)) == macro, "a macro survives a round trip")
}
