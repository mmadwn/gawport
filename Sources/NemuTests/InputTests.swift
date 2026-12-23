import NemuCore
import NemuInput

/// Records what reaches the guest.
private final class Guest {
    var touches: [(x: Int, y: Int, down: Bool, finger: Int32)] = []
    var keys: [String] = []
    let input: PlayerInput

    init(_ geometry: DisplayGeometry = DisplayGeometry(panel: PixelSize(720, 1600)), controls: Bool = false) {
        var keymap = Keymap()
        keymap.isOn = controls
        input = PlayerInput(geometry: geometry, keymap: keymap)
        input.onTouch = { [unowned self] in touches.append(($0, $1, $2, $3)) }
        input.onKey = { [unowned self] in keys.append(($1 ? "+" : "-") + String($0)) }
    }

    func press(_ keyCode: UInt16, _ name: String, _ typed: Character? = nil) {
        _ = input.keyDown(keyCode, name: name, typed: typed ?? name.first)
        input.keyUp(keyCode)
    }
}

/// Finding M6: letting go of the mouse outside the picture left the finger down.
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

func testGameControls() {
    let g = Guest(controls: true)
    _ = g.input.keyDown(13, name: "w", typed: "w")
    expect(g.keys.isEmpty && g.touches.last.map { $0.x == 72 && $0.y == 1098 && $0.down } == true,
           "W pushes the stick up: \(g.touches)")
    _ = g.input.keyDown(2, name: "d", typed: "d")
    g.input.keyUp(13)
    g.input.keyUp(2)
    expect(g.touches.map(\.down) == [true, true, true, false], "the stick follows both keys, then lets go")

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
