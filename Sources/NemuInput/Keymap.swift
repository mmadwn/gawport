import Foundation
import NemuCore

/// Keyboard/mouse-to-touch mapping for games that only accept touches.
/// Coordinates are normalized to the guest display with a top-left origin.
public struct Keymap: Codable, Equatable {
    public struct Stick: Codable, Equatable {
        public var x: Double
        public var y: Double
        public var radius: Double
        public var up: String
        public var down: String
        public var left: String
        public var right: String

        public init(x: Double = 0.10, y: Double = 0.72, radius: Double = 0.075,
                    up: String = "w", down: String = "s", left: String = "a", right: String = "d") {
            self.x = x
            self.y = y
            self.radius = radius
            self.up = up
            self.down = down
            self.left = left
            self.right = right
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                x: try c.decodeIfPresent(Double.self, forKey: .x) ?? 0.10,
                y: try c.decodeIfPresent(Double.self, forKey: .y) ?? 0.72,
                radius: try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0.075,
                up: try c.decodeIfPresent(String.self, forKey: .up) ?? "w",
                down: try c.decodeIfPresent(String.self, forKey: .down) ?? "s",
                left: try c.decodeIfPresent(String.self, forKey: .left) ?? "a",
                right: try c.decodeIfPresent(String.self, forKey: .right) ?? "d"
            )
        }
    }

    public struct Button: Codable, Equatable {
        public var label: String
        public var key: String
        public var x: Double
        public var y: Double
        public var radius: Double

        public init(label: String, key: String, x: Double, y: Double, radius: Double = 0.05) {
            self.label = label
            self.key = key
            self.x = x
            self.y = y
            self.radius = radius
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let label = try c.decodeIfPresent(String.self, forKey: .label) ?? "?"
            self.init(
                label: label,
                key: try c.decodeIfPresent(String.self, forKey: .key) ?? label.lowercased(),
                x: try c.decodeIfPresent(Double.self, forKey: .x) ?? 0.5,
                y: try c.decodeIfPresent(Double.self, forKey: .y) ?? 0.5,
                radius: try c.decodeIfPresent(Double.self, forKey: .radius) ?? 0.05
            )
        }
    }

    /// Whether keys play instead of type.
    public var isOn = true
    public var stick: Stick?
    public var buttons: [Button]
    /// Mouse button or wheel direction -> key used by stick/buttons, e.g. "right": "j".
    public var mouse: [String: String]

    public init(stick: Stick? = Stick(), buttons: [Button] = [
        Button(label: "Attack", key: "j", x: 0.88, y: 0.30, radius: 0.05),
        Button(label: "Jump", key: "space", x: 0.72, y: 0.20, radius: 0.045),
    ], mouse: [String: String] = [:]) {
        self.stick = stick
        self.buttons = buttons
        self.mouse = mouse
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.isOn = try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? true
        self.stick = try c.decodeIfPresent(Stick.self, forKey: .stick)
        self.buttons = try c.decodeIfPresent([Button].self, forKey: .buttons) ?? Keymap().buttons
        self.mouse = try c.decodeIfPresent([String: String].self, forKey: .mouse) ?? [:]
    }

    public static func mouseButtonName(_ number: Int) -> String? {
        [2: "middle", 3: "back", 4: "forward"][number]
    }

    public static func load(for avd: String) -> Keymap {
        let url = NemuPaths.keymapFile(avd)
        guard let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode(Keymap.self, from: data) else {
            // Until someone sets controls up, a keyboard is for typing.
            var unset = Keymap()
            unset.isOn = false
            return unset
        }
        return map
    }

    public func save(for avd: String) {
        let url = NemuPaths.keymapFile(avd)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        do {
            try data.write(to: url)
            if ProcessInfo.processInfo.environment["NEMU_INPUT_DEBUG"] != nil {
                FileHandle.standardError.write(("keymap saved \(url.path)\n").data(using: .utf8)!)
            }
        } catch {
            FileHandle.standardError.write(("keymap save failed \(error)\n").data(using: .utf8)!)
        }
    }
}
