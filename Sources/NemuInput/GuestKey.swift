/// Linux key codes for the guest's US hardware keyboard.
public enum GuestKey {
    public static let back: Int32 = 158
    public static let backspace: Int32 = 14
    public static let enter: Int32 = 28
    public static let shift: Int32 = 42
    public static let control: Int32 = 29
    public static let alt: Int32 = 56

    private static let plain: [Character: Int32] = table([
        "1234567890-=": 2, "qwertyuiop[]": 16, "asdfghjkl;'`": 30, "\\zxcvbnm,./": 43, " ": 57,
    ])
    private static let shifted: [Character: Int32] = table([
        "!@#$%^&*()_+": 2, "QWERTYUIOP{}": 16, "ASDFGHJKL:\"~": 30, "|ZXCVBNM<>?": 43,
    ])

    /// The keys of a row are numbered one after another.
    private static func table(_ rows: [String: Int32]) -> [Character: Int32] {
        rows.reduce(into: [:]) { keys, row in
            for (offset, character) in row.key.enumerated() { keys[character] = row.value + Int32(offset) }
        }
    }

    /// The key that types `character`, and whether it needs Shift. Going by
    /// character instead of position keeps AZERTY and Dvorak Macs correct.
    public static func typing(_ character: Character) -> (code: Int32, shift: Bool)? {
        if let code = plain[character] { return (code, false) }
        return shifted[character].map { ($0, true) }
    }

    /// Keys without a character, by macOS virtual key code.
    public static func special(_ keyCode: UInt16) -> Int32? {
        switch keyCode {
        case 36, 76: return enter
        case 48: return 15   // tab
        case 51: return backspace
        case 53: return 1    // escape
        case 117: return 111 // forward delete
        case 116: return 104 // page up
        case 121: return 109 // page down
        case 123: return 105
        case 124: return 106
        case 125: return 108
        case 126: return 103
        default: return nil
        }
    }
}
