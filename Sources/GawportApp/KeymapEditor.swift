import AppKit
import GawportCore
import GawportInput
import SwiftUI
import UniformTypeIdentifiers

/// The controls being edited, shared between the player and the editor.
@MainActor
final class KeymapDraft: ObservableObject {
    @Published var keymap: Keymap
    @Published var selected: UUID?
    /// The control whose key is asked for, and which of a stick's four keys.
    @Published var binding: (id: UUID, slot: Int?)? { didSet { listen() } }
    private var monitor: Any?

    init(_ keymap: Keymap) { self.keymap = keymap }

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
        selected = control.id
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
}

/// Lies over the picture: drag controls into place, pick one to change it.
struct KeymapEditor: View {
    @ObservedObject var draft: KeymapDraft
    let done: () -> Void

    var body: some View {
        GeometryReader { area in
            ZStack {
                Color.black.opacity(0.35).onTapGesture { draft.selected = nil }
                ForEach($draft.keymap.controls) { $control in
                    ControlMark(control: control, isSelected: draft.selected == control.id, size: area.size)
                        .position(x: control.x * area.size.width, y: control.y * area.size.height)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("picture")).onChanged { drag in
                            draft.selected = control.id
                            guard hypot(drag.translation.width, drag.translation.height) > 3 else { return }
                            control.x = min(max(drag.location.x / area.size.width, 0), 1)
                            control.y = min(max(drag.location.y / area.size.height, 0), 1)
                        })
                }
                panel(for: area.size)
            }
            .coordinateSpace(name: "picture")
        }
        .environment(\.colorScheme, .dark)
    }

    /// Sits on the half of the picture the selected control is not on.
    private func panel(for size: CGSize) -> some View {
        let selected = draft.keymap.controls.firstIndex { $0.id == draft.selected }
        let isLow = selected.map { draft.keymap.controls[$0].y > 0.5 } ?? false
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Menu("Add") {
                    Button("Button") { draft.add(.button) }
                    Button("Stick") { draft.add(.stick) }
                    Button("Aimed Skill") { draft.add(.skill) }
                    Button("Camera") { draft.add(.aim) }
                }
                .fixedSize()
                Menu("File") {
                    Button("Import…", action: importFile)
                    Button("Export…", action: exportFile)
                    Divider()
                    Button("Remove All Controls") { draft.keymap.controls = [] }
                }
                .fixedSize()
                Spacer(minLength: 0)
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
            if let selected {
                ControlInspector(draft: draft, control: $draft.keymap.controls[selected])
            } else {
                (draft.keymap.controls.isEmpty ? Text("Add a control, then drag it onto the game's own button.")
                                               : Text("Pick a control to change it, or drag it into place."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(width: min(340, size.width - 24))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isLow ? .top : .bottom)
        .padding(12)
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            draft.keymap.controls = try Keymap.read(file).controls
            draft.selected = nil
        } catch {
            NSAlert(error: GawportFileError(file: file)).runModal()
        }
    }

    private func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = tr("Game Controls")
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do { try draft.keymap.write(to: file) } catch { NSAlert(error: error).runModal() }
    }
}

private struct GawportFileError: LocalizedError {
    let file: URL
    var errorDescription: String? { tr("“\(file.lastPathComponent)” does not contain Gawport game controls.") }
}

private struct ControlMark: View {
    let control: Keymap.Control
    let isSelected: Bool
    let size: CGSize

    var body: some View {
        let radius = max(control.radius * min(size.width, size.height), 14)
        ZStack {
            Circle().fill((isSelected ? Color.orange : .blue).opacity(0.35))
            Circle().strokeBorder(.white.opacity(0.9), lineWidth: isSelected ? 2.5 : 1.5)
            VStack(spacing: 1) {
                Text(control.keyText).font(.system(size: 12, weight: .bold))
                if !control.label.isEmpty { Text(control.label).font(.system(size: 9)) }
            }
            .foregroundStyle(.white).lineLimit(1).fixedSize()
            .shadow(color: .black.opacity(0.8), radius: 2)
        }
        .frame(width: radius * 2, height: radius * 2)
        .contentShape(Circle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(control.kind.title) \(control.label) \(control.keyText)")
    }
}

private extension Keymap.Control {
    var keyText: String {
        let names = keys.map(Keymap.displayName)
        if kind == .stick { return names.joined() }
        return names.isEmpty ? "?" : names.joined(separator: " / ")
    }
}

private extension Keymap.Control.Kind {
    var title: String {
        switch self {
        case .button: return tr("Button")
        case .stick: return tr("Stick")
        case .skill: return tr("Aimed Skill")
        case .aim: return tr("Camera")
        }
    }

    var explanation: String {
        switch self {
        case .button: return tr("Touches this spot while the key is held.")
        case .stick: return tr("Drags from the middle in the direction of the keys, or of a gamepad's left stick.")
        case .skill: return tr("Hold the key, aim with the pointer, let go to cast.")
        case .aim: return tr("The key locks the pointer; moving the mouse then turns the view. Press it again to get the pointer back.")
        }
    }
}

private struct ControlInspector: View {
    @ObservedObject var draft: KeymapDraft
    @Binding var control: Keymap.Control

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(control.kind.title).font(.headline)
            Text(control.kind.explanation).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if control.kind == .stick {
                HStack {
                    ForEach(Array([tr("Up"), tr("Left"), tr("Down"), tr("Right")].enumerated()), id: \.offset) { slot, name in
                        VStack(spacing: 2) {
                            keyButton(Keymap.displayName(control.keys[slot]), slot: slot)
                            Text(name).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                HStack {
                    TextField("Name", text: $control.label).textFieldStyle(.roundedBorder).frame(width: 90)
                    ForEach(control.keys, id: \.self) { key in
                        Button { control.keys.removeAll { $0 == key } } label: {
                            Label(Keymap.displayName(key), systemImage: "xmark").labelStyle(.titleAndIcon)
                        }
                        .help("Remove this key")
                    }
                    keyButton(control.keys.isEmpty ? tr("Set Key") : "+", slot: nil)
                }
            }
            slider("Size", $control.radius, 0.02...0.4)
            if control.kind == .button {
                slider("Taps per second", $control.tapsPerSecond, 0...20, step: 1,
                       text: control.tapsPerSecond == 0 ? tr("Hold") : "\(Int(control.tapsPerSecond))")
            }
            if control.kind == .aim {
                slider("Speed", $control.sensitivity, 0.2...4, text: String(format: "%.1f×", control.sensitivity))
            }
            Button("Delete Control", role: .destructive) {
                draft.keymap.controls.removeAll { $0.id == draft.selected }
                draft.selected = nil
            }
        }
        .controlSize(.small)
    }

    private func keyButton(_ title: String, slot: Int?) -> some View {
        let isWaiting = draft.binding.map { $0.id == control.id && $0.slot == slot } ?? false
        return Menu(isWaiting ? tr("Press a key…") : title) {
            // A left click cannot be asked for by clicking, and a wheel does not press.
            ForEach(["mouse.left", "mouse.right", "mouse.middle", "mouse.scrollUp", "mouse.scrollDown"], id: \.self) { key in
                Button(Keymap.displayName(key)) {
                    draft.binding = (control.id, slot)
                    draft.bind(key)
                }
            }
        } primaryAction: {
            draft.binding = isWaiting ? nil : (control.id, slot)
        }
        .fixedSize()
        .help("Click, then press a key, a mouse button or a gamepad button")
    }

    private func slider(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        step: Double? = nil, text: String? = nil) -> some View {
        HStack {
            Text(title).frame(width: 100, alignment: .leading)
            if let step { Slider(value: value, in: range, step: step) } else { Slider(value: value, in: range) }
            if let text { Text(text).monospacedDigit().frame(width: 36, alignment: .trailing) }
        }
        .font(.callout)
    }
}
