import AppKit
import GawportCore
import GawportInput
import SwiftUI
import UniformTypeIdentifiers

/// The controls being edited, shared between the picture, the bar and the settings of a control.
@MainActor
final class KeymapDraft: ObservableObject {
    @Published var keymap: Keymap
    @Published private(set) var selected: UUID?
    /// The settings of the selected control are open.
    private(set) var isOpen = false
    /// The control whose key is asked for, and which of a stick's four keys.
    @Published var binding: (id: UUID, slot: Int?)? { didSet { listen() } }
    /// Where the caps lie on the picture.
    private var places: [UUID: CGRect] = [:]
    /// The settings have to open, close or move.
    var onSettings: (() -> Void)?
    private var monitor: Any?

    private let picture: PixelSize?

    init(_ keymap: Keymap, on picture: PixelSize? = nil) { (self.keymap, self.picture) = (keymap, picture) }

    func select(_ id: UUID?, opens: Bool = false) {
        guard id != selected || opens != isOpen else { return }
        binding = nil
        (selected, isOpen) = (id, opens && id != nil)
        onSettings?()
    }

    /// The caps whose settings are open.
    var openPlace: CGRect? { isOpen ? selected.flatMap { places[$0] } : nil }

    func place(_ id: UUID, at area: CGRect) {
        places[id] = area
        if isOpen, id == selected { onSettings?() }
    }

    /// Takes the next key or mouse button before anything else sees it.
    private func listen() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard binding != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .rightMouseDown, .otherMouseDown]) { event in
            MainActor.assumeIsolated {
                let name: String?
                switch event.type {
                case .keyDown: name = Keymap.keyName(for: event)
                case .flagsChanged: name = Keymap.modifierNames(event.modifierFlags).first
                default: name = Keymap.mouseButton(event.buttonNumber)
                }
                if let name { self.bind(name) }
            }
            return nil
        }
    }

    func add(_ kind: Keymap.Control.Kind) {
        let control: Keymap.Control
        switch kind {
        case .button: control = .init(.button, label: tr("Button"), keys: [], x: 0.5, y: 0.5)
        case .stick: control = .init(.stick, keys: ["w", "a", "s", "d"], x: 0.15, y: 0.7, radius: 0.12)
        case .skill: control = .init(.skill, label: tr("Skill"), keys: [], x: 0.8, y: 0.7, radius: 0.12)
        case .aim: control = .init(.aim, label: tr("Aim"), keys: ["`"], x: 0.65, y: 0.45, radius: 0.25)
        }
        keymap.controls.append(control)
        select(control.id, opens: true)
        if control.keys.isEmpty { binding = (control.id, nil) }
    }

    /// Gives the waiting control a key, mouse button or gamepad button.
    func bind(_ key: String) {
        guard let (id, slot) = binding, let i = keymap.controls.firstIndex(where: { $0.id == id }) else { return }
        if key != "esc" {
            if let slot {
                keymap.controls[i].keys[slot] = key
            } else if !keymap.controls[i].keys.contains(key) {
                keymap.controls[i].keys.append(key)
            }
        }
        binding = nil
    }

    func deleteSelected() {
        let id = selected
        select(nil)
        keymap.controls.removeAll { $0.id == id }
    }

    func removeAll() {
        select(nil)
        keymap.controls = []
    }

    /// Takes the controls of another map, and leaves alone whether keys play and show.
    func replaceControls(with other: Keymap) {
        let other = picture.map { other.fitted(to: $0.aspect) } ?? other
        select(nil)
        (keymap.controls, keymap.aspect, keymap.isCentered) = (other.controls, other.aspect, other.isCentered)
    }

    /// The editor without a mouse: Tab picks the next control, the arrows move it, Space opens its
    /// settings, Delete removes it and Esc lets go of it. Returns false for any other key.
    func press(_ key: String, isShifted: Bool) -> Bool {
        let index = keymap.controls.firstIndex { $0.id == selected }
        if key == "tab" {
            let count = keymap.controls.count
            guard count > 0 else { return true }
            select(keymap.controls[index.map { ($0 + (isShifted ? count - 1 : 1)) % count } ?? 0].id)
            return true
        }
        guard let index else { return false }
        switch key {
        case "left", "right": keymap.controls[index].x = Self.move(keymap.controls[index].x, key == "left" ? -Self.step : Self.step)
        case "up", "down": keymap.controls[index].y = Self.move(keymap.controls[index].y, key == "up" ? -Self.step : Self.step)
        case "space": select(selected, opens: !isOpen)
        case "delete": deleteSelected()
        case "esc": select(isOpen ? selected : nil)
        default: return false
        }
        return true
    }

    private static let step = 0.0025
    private static func move(_ value: Double, _ step: Double) -> Double { min(max(value + step, 0), 1) }

    // MARK: Files

    func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try replaceControls(with: Keymap.read(file))
        } catch {
            NSAlert(error: GawportFileError(file: file)).runModal()
        }
    }

    func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = tr("Game Controls")
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do { try keymap.write(to: file) } catch { NSAlert(error: error).runModal() }
    }
}

private struct GawportFileError: LocalizedError {
    let file: URL
    var errorDescription: String? { tr("“\(file.lastPathComponent)” does not contain Gawport game controls.") }
}

private extension Keymap {
    /// The control with this id. One that was just removed may still be on its way off the screen.
    subscript(id: UUID) -> Control {
        get { controls.first { $0.id == id } ?? Control(.button, keys: [], x: 0, y: 0) }
        set { if let i = controls.firstIndex(where: { $0.id == id }) { controls[i] = newValue } }
    }
}

/// Lies over the dimmed picture: drag controls into place, click one for its settings.
struct KeymapEditor: View {
    @ObservedObject var draft: KeymapDraft
    /// Where the drag began, and where the control was then.
    @State private var grip: (at: CGPoint, control: CGPoint)?

    var body: some View {
        GeometryReader { area in
            ZStack {
                Color.dim.onTapGesture { draft.select(nil) }
                if draft.keymap.controls.isEmpty {
                    Text("Add a control, then drag it onto the game's own button.")
                        .foregroundStyle(.white).multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.cap, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(24)
                }
                ForEach(draft.keymap.controls) { ReachRing(control: $0, isSelected: draft.selected == $0.id, size: area.size) }
                ForEach(draft.keymap.controls) { control in
                    CapSpot(control: control) {
                        ControlMark(control: control, look: draft.selected == control.id ? .selected : .editing) { draft.place(control.id, at: $0) }
                            .gesture(drag(control, in: area.size))
                    }
                }
            }
            .coordinateSpace(name: ControlMark.picture)
        }
        // Positions count from the corner of the picture, not from below a title bar.
        .ignoresSafeArea()
    }

    /// Moves a control; one that is let go where it was opens its settings.
    private func drag(_ control: Keymap.Control, in size: CGSize) -> some Gesture {
        func isMoved(_ drag: DragGesture.Value) -> Bool { hypot(drag.translation.width, drag.translation.height) > 3 }
        return DragGesture(minimumDistance: 0, coordinateSpace: .named(ControlMark.picture))
            .onChanged { drag in
                if grip?.at != drag.startLocation { grip = (drag.startLocation, CGPoint(x: control.x, y: control.y)) }
                if draft.selected != control.id { draft.select(control.id) }
                guard isMoved(drag), let start = grip?.control else { return }
                draft.select(control.id)
                draft.keymap[control.id].x = min(max(start.x + drag.translation.width / size.width, 0), 1)
                draft.keymap[control.id].y = min(max(start.y + drag.translation.height / size.height, 0), 1)
            }
            .onEnded { if !isMoved($0) { draft.select(control.id, opens: true) } }
    }
}

/// The settings of the selected control, in a popover next to it.
struct ControlSettings: View {
    @ObservedObject var draft: KeymapDraft
    let id: UUID

    var body: some View {
        let control = draft.keymap[id]
        VStack(alignment: .leading, spacing: 10) {
            Text(control.kind.title).font(.headline)
            Text(control.kind.explanation).font(.callout).fixedSize(horizontal: false, vertical: true)
            if control.kind == .stick {
                HStack {
                    ForEach(Array([tr("Up"), tr("Left"), tr("Down"), tr("Right")].enumerated()), id: \.offset) { slot, name in
                        VStack(spacing: 2) {
                            keyButton(Keymap.displayName(control.keys[slot]), slot: slot)
                            Text(name).font(.caption)
                        }
                    }
                }
            } else {
                NameField(name: $draft.keymap[id].label).onSubmit { draft.select(id) }
                ForEach(control.keys, id: \.self) { key in
                    HStack {
                        Text(verbatim: Keymap.displayName(key))
                        Spacer()
                        Button { draft.keymap[id].keys.removeAll { $0 == key } } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless).help("Remove this key").accessibilityLabel("Remove this key")
                    }
                }
                keyButton(control.keys.isEmpty ? tr("Set Key") : tr("Add Key"), slot: nil)
            }
            if control.kind != .button { slider("Reach", $draft.keymap[id].radius, 0.02...0.4) }
            if control.kind == .button {
                slider("Taps per second", $draft.keymap[id].tapsPerSecond, 0...20, step: 1,
                       text: control.tapsPerSecond == 0 ? tr("Hold") : "\(Int(control.tapsPerSecond))")
            }
            if control.kind == .aim {
                slider("Speed", $draft.keymap[id].sensitivity, 0.2...4, text: String(format: "%.1f×", control.sensitivity))
            }
            Button("Delete Control", role: .destructive) { draft.deleteSelected() }
        }
        .capsuleButtons()
        .controlSize(.small)
        .padding(14)
        .frame(width: 270)
        .onExitCommand { draft.select(id) }
    }

    private func keyButton(_ title: String, slot: Int?) -> some View {
        let isWaiting = draft.binding.map { $0.id == id && $0.slot == slot } ?? false
        return Menu(isWaiting ? tr("Press a key…") : title) {
            // A left click cannot be asked for by clicking, and a wheel does not press.
            ForEach(["mouse.left", "mouse.right", "mouse.middle", "mouse.scrollUp", "mouse.scrollDown"], id: \.self) { key in
                Button(Keymap.displayName(key)) {
                    draft.binding = (id, slot)
                    draft.bind(key)
                }
            }
        } primaryAction: {
            draft.binding = isWaiting ? nil : (id, slot)
        }
        .fixedSize()
        .help("Click, then press a key, a mouse button or a gamepad button")
    }

    private func slider(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        step: Double? = nil, text: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                if let text { Text(text).monospacedDigit() }
            }
            Group {
                if let step { Slider(value: value, in: range, step: step) } else { Slider(value: value, in: range) }
            }
            .labelsHidden().tint(.action)
            .accessibilityLabel(title)
        }
        .font(.callout)
    }
}

/// The name of a control. An empty one is not passed on, so the old one stays. The system's own field has a
/// ring in the system's accent.
private struct NameField: View {
    @Binding var name: String
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        TextField("Name", text: $text).textFieldStyle(.plain).tint(.action).focused($isFocused)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(.groove, in: shape)
            .overlay(shape.strokeBorder(isFocused ? Color.action : .ring, lineWidth: isFocused ? 2 : 1))
            .onAppear { text = name }
            .onChange(of: text) { if !$0.trimmingCharacters(in: .whitespaces).isEmpty { name = $0 } }
    }
}

private extension Keymap.Control.Kind {
    var explanation: String {
        switch self {
        case .button: return tr("Touches this spot while the key is held.")
        case .stick: return tr("Drags from the middle in the direction of the keys, or of a gamepad's left stick.")
        case .skill: return tr("Hold the key, aim with the pointer, let go to cast.")
        case .aim: return tr("The key locks the pointer; moving the mouse then turns the view. Press it again to get the pointer back.")
        }
    }
}
