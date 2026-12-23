import AppKit
import GawportInput

extension Keymap {
    /// Key name used by controls: lowercased characters, or a few named keys.
    static func keyName(for event: NSEvent) -> String? {
        switch event.keyCode {
        case 36: return "return"
        case 48: return "tab"
        case 49: return "space"
        case 51: return "delete"
        case 53: return "esc"
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        default:
            // Shift must not turn "1" into "!": the release would not match.
            guard let characters = event.characters(byApplyingModifiers: [])?.lowercased(),
                  !characters.isEmpty else { return nil }
            return characters
        }
    }

    static func modifierNames(_ flags: NSEvent.ModifierFlags) -> [String] {
        let names: [(NSEvent.ModifierFlags, String)] = [(.shift, "shift"), (.control, "ctrl"), (.option, "alt")]
        return names.filter { flags.contains($0.0) }.map(\.1)
    }
}
