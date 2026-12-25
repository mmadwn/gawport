import Foundation
import GawportCore

/// Keyboard, mouse and gamepad controls for games that only take touches.
/// Positions are fractions of the upright picture, origin top left; radii are
/// fractions of its short side.
public struct Keymap: Codable, Equatable, Sendable {
    public struct Control: Codable, Equatable, Identifiable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            /// Touches its spot while a key is held, or taps it over and over.
            case button
            /// Drags its spot in the direction of four keys.
            case stick
            /// Touches its spot and drags it towards the pointer until the key
            /// is let go, for skills that are aimed and then cast.
            case skill
            /// Locks the pointer; moving the mouse drags the view.
            case aim
        }

        public var id = UUID()
        public var kind: Kind
        public var label: String
        /// Any of these triggers it. A stick has up, left, down, right instead.
        public var keys: [String]
        public var x: Double
        public var y: Double
        public var radius: Double
        /// Taps per second while a button's key is held. 0 holds the finger down.
        public var tapsPerSecond: Double
        /// How far an aim control turns for the same mouse movement.
        public var sensitivity: Double

        public init(_ kind: Kind, label: String = "", keys: [String], x: Double, y: Double, radius: Double = 0.05,
                    tapsPerSecond: Double = 0, sensitivity: Double = 1) {
            (self.kind, self.label, self.keys) = (kind, label, keys)
            (self.x, self.y, self.radius) = (x, y, radius)
            (self.tapsPerSecond, self.sensitivity) = (tapsPerSecond, sensitivity)
        }

        private enum CodingKeys: String, CodingKey {
            case kind, label, keys, x, y, radius, tapsPerSecond, sensitivity
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func number(_ key: CodingKeys, _ fallback: Double, _ range: ClosedRange<Double>) throws -> Double {
                let value = try c.decodeIfPresent(Double.self, forKey: key) ?? fallback
                return min(max(value, range.lowerBound), range.upperBound)
            }
            // Files come from other people too, so numbers are kept in range.
            self.init(try c.decode(Kind.self, forKey: .kind),
                      label: try c.decodeIfPresent(String.self, forKey: .label) ?? "",
                      keys: try c.decodeIfPresent([String].self, forKey: .keys) ?? [],
                      x: try number(.x, 0.5, 0...1), y: try number(.y, 0.5, 0...1),
                      radius: try number(.radius, 0.05, 0.01...0.5),
                      tapsPerSecond: try number(.tapsPerSecond, 0, 0...50),
                      sensitivity: try number(.sensitivity, 1, 0.1...10))
            if kind == .stick, keys.count != 4 { keys = ["w", "a", "s", "d"] }
        }

        public static func == (a: Control, b: Control) -> Bool {
            (a.kind, a.label, a.keys) == (b.kind, b.label, b.keys)
                && (a.x, a.y, a.radius, a.tapsPerSecond, a.sensitivity) == (b.x, b.y, b.radius, b.tapsPerSecond, b.sensitivity)
        }
    }

    /// Whether keys play instead of type.
    public var isOn = true
    /// Whether the keys lie on the game while they play. They work either way.
    public var showsKeys = true
    public var controls: [Control]
    /// Width by height of the picture that the positions belong to. Without it they are the same fractions on every one.
    public var aspect: Double?
    /// On a wide picture the game keeps its controls around the middle, and not in the corners.
    public var isCentered = false
    /// These are the controls that Gawport has for the game, so those of a later Gawport replace them.
    public private(set) var isGawports = false

    public static let standardControls = [
        Control(.stick, keys: ["w", "a", "s", "d"], x: 0.10, y: 0.72, radius: 0.075),
        Control(.button, label: "Attack", keys: ["j"], x: 0.88, y: 0.30),
        Control(.button, label: "Jump", keys: ["space"], x: 0.72, y: 0.20, radius: 0.045),
    ]

    public init(controls: [Control] = standardControls) { self.controls = controls }

    /// The same controls on a picture of another shape. Games keep a button at its distance from the nearest corner,
    /// or all of them around the middle, and draw them as large as the height allows. On a tablet, which is less wide
    /// than 16:9, it is the width.
    /// An upright picture is only on the way to the game.
    public func fitted(to other: Double) -> Keymap {
        guard let aspect, other > 1, other != aspect else { return self }
        var fitted = self
        fitted.aspect = other
        let grows = min(other * 9 / 16, 1) / min(aspect * 9 / 16, 1)
        func move(_ place: Double, by scale: Double) -> Double { min(max(place < 0.5 ? place * scale : 1 - (1 - place) * scale, 0), 1) }
        for (i, control) in controls.enumerated() {
            let scale = grows * aspect / other
            fitted.controls[i].x = isCentered ? min(max(0.5 + (control.x - 0.5) * scale, 0), 1) : move(control.x, by: scale)
            fitted.controls[i].y = move(control.y, by: grows)
            fitted.controls[i].radius = control.radius * grows
        }
        return fitted
    }

    // MARK: Reading older files

    private enum CodingKeys: String, CodingKey { case isOn, showsKeys, controls, aspect, isCentered, isGawports }
    private enum OldKeys: String, CodingKey { case stick, buttons, mouse }
    private struct OldStick: Decodable { var x, y, radius: Double?; var up, down, left, right: String? }
    private struct OldButton: Decodable { var label, key: String?; var x, y, radius: Double? }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isOn = try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? true
        showsKeys = try c.decodeIfPresent(Bool.self, forKey: .showsKeys) ?? true
        // Also from other people's files, and a picture without a width would put controls nowhere.
        aspect = try c.decodeIfPresent(Double.self, forKey: .aspect).flatMap { (1...4).contains($0) ? $0 : nil }
        isCentered = try c.decodeIfPresent(Bool.self, forKey: .isCentered) ?? false
        isGawports = try c.decodeIfPresent(Bool.self, forKey: .isGawports) ?? false
        if let controls = try c.decodeIfPresent([Control].self, forKey: .controls) {
            self.controls = controls
            return
        }
        // Until 2026-12 a map had one stick, plain buttons, and mouse buttons
        // that stood in for a button's key.
        let old = try decoder.container(keyedBy: OldKeys.self)
        controls = []
        if let s = try old.decodeIfPresent(OldStick.self, forKey: .stick) {
            controls.append(Control(.stick, keys: [s.up ?? "w", s.left ?? "a", s.down ?? "s", s.right ?? "d"],
                                    x: s.x ?? 0.10, y: s.y ?? 0.72, radius: s.radius ?? 0.075))
        }
        guard let buttons = try old.decodeIfPresent([OldButton].self, forKey: .buttons) else {
            controls += Self.standardControls.filter { $0.kind == .button }
            return
        }
        let mouse = try old.decodeIfPresent([String: String].self, forKey: .mouse) ?? [:]
        for b in buttons {
            let label = b.label ?? "Button", key = b.key ?? label.lowercased()
            controls.append(Control(.button, label: label,
                                    keys: [key] + mouse.filter { $0.value == key }.map { "mouse." + $0.key }.sorted(),
                                    x: b.x ?? 0.5, y: b.y ?? 0.5, radius: b.radius ?? 0.05))
        }
    }

    // MARK: Files

    /// The controls that Gawport has for a game: `Resources/controls/<package>.json`.
    public static func readyMade(for app: String) -> Keymap? {
        guard let folder = GawportPaths.bundled("controls", or: "GAWPORT_CONTROLS"),
              var ours = try? read(folder.appendingPathComponent("\(app).json")),
              // Some files only say how the game is drawn.
              !ours.controls.isEmpty else { return nil }
        ours.isGawports = true
        for i in ours.controls.indices { ours.controls[i].label = tr(String.LocalizationValue(ours.controls[i].label)) }
        return ours
    }

    /// Whether something is kept for this app, if only that Gawport's own controls are in use.
    public static func isKept(for app: String) -> Bool { FileManager.default.fileExists(atPath: file(app: app).path) }

    /// The controls of an app, else the ones this instance had before controls
    /// were kept per app, else Gawport's own, else none.
    public static func load(app: String?, avd: String) -> Keymap {
        let own = app.flatMap { try? read(file(app: $0)) }
        if let own, !own.isGawports { return own }
        // One that cannot be read is still somebody's.
        let ours = app.flatMap { own == nil && isKept(for: $0) ? nil : readyMade(for: $0) }
        if let own {
            guard var ours else { return own }
            (ours.isOn, ours.showsKeys) = (own.isOn, own.showsKeys)
            return ours
        }
        if let older = try? read(GawportPaths.keymapFile(avd)), ours == nil || !older.controls.isEmpty { return older }
        if let ours { return ours }
        var unset = Keymap(controls: [])
        unset.isOn = false
        return unset
    }

    /// Controls belong to the game, so every instance shares them.
    public func save(app: String?, avd: String) throws {
        var kept = self
        let ours = app.flatMap(Self.readyMade)
        kept.isGawports = ours.map { (aspect.map($0.fitted) ?? $0).controls == controls } ?? false
        try kept.write(to: app.map(Self.file(app:)) ?? GawportPaths.keymapFile(avd))
    }

    private static func file(app: String) -> URL {
        GawportPaths.keymaps.appendingPathComponent("apps/\(app).json")
    }

    public static func read(_ file: URL) throws -> Keymap {
        try JSONDecoder().decode(Keymap.self, from: Data(contentsOf: file))
    }

    public func write(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    // MARK: Names

    public static func mouseButton(_ number: Int) -> String? {
        [0: "mouse.left", 1: "mouse.right", 2: "mouse.middle", 3: "mouse.back", 4: "mouse.forward"][number]
    }

    /// How a key is called on screen.
    public static func displayName(_ key: String) -> String {
        let names = ["space": tr("Space"), "return": "↩", "tab": "⇥", "delete": "⌫", "esc": "Esc", "shift": "⇧",
                     // Hardly more than a dot on a key cap.
                     "`": tr("Backtick"), "'": tr("Apostrophe"), ",": tr("Comma"), ".": tr("Period"),
                     "ctrl": "⌃", "alt": "⌥", "up": "↑", "down": "↓", "left": "←", "right": "→",
                     "mouse.left": tr("Left Click"), "mouse.right": tr("Right Click"), "mouse.middle": tr("Middle Click"),
                     "mouse.back": tr("Mouse Back"), "mouse.forward": tr("Mouse Forward"),
                     "mouse.scrollUp": tr("Scroll Up"), "mouse.scrollDown": tr("Scroll Down")]
        if let name = names[key] { return name }
        return key.hasPrefix("pad.") ? "Pad " + key.dropFirst(4).uppercased() : key.uppercased()
    }
}
