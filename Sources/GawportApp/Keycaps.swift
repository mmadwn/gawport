import GawportCore
import GawportInput
import SwiftUI

/// Where a control lies on the picture and what drives it, as small dark key caps, so that the
/// game's own buttons stay visible.
struct ControlMark: View {
    enum Look { case playing, editing, selected }

    let control: Keymap.Control
    let look: Look
    /// Told where the caps are, for the settings that open next to them.
    var place: (CGRect) -> Void = { _ in }

    var body: some View {
        caps
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(ControlMark.picture)) } action: { place($0) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(control.spokenName)
            .accessibilityAddTraits(look == .selected ? .isSelected : [])
    }

    /// The coordinates of the picture.
    nonisolated static let picture = "picture"

    @ViewBuilder private var caps: some View {
        if control.kind == .stick {
            // Up, left, down, right.
            VStack(spacing: 2) {
                cap([control.keys[0]])
                HStack(spacing: 2) {
                    cap([control.keys[1]])
                    // The middle can be grabbed as well.
                    Color.clear.frame(width: Metrics.cap, height: Metrics.cap).contentShape(Rectangle())
                    cap([control.keys[3]])
                }
                cap([control.keys[2]])
            }
        } else {
            // One key is reminder enough while playing.
            cap(look == .playing ? Array(control.keys.prefix(1)) : control.keys)
        }
    }

    private func cap(_ keys: [String]) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.capCorner, style: .continuous), isSelected = look == .selected
        return HStack(spacing: 6) {
            if let symbol = control.kind.symbol { Image(systemName: symbol).imageScale(.small) }
            if keys.isEmpty { Text(verbatim: "?") }
            ForEach(keys, id: \.self) { KeyFace(key: $0) }
        }
        .font(.keycap)
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(isSelected ? Color.black : .white)
        .padding(.horizontal, 6)
        .frame(minWidth: Metrics.cap, minHeight: Metrics.cap)
        .background(isSelected ? Color.white : look == .playing ? .quietCap : .cap, in: shape)
        .overlay(shape.strokeBorder(.capRing, lineWidth: 1))
        .contentShape(shape)
    }
}

/// Puts the caps of a control over the spot that it touches, or as near as they fit into the picture.
struct CapSpot: Layout {
    let control: Keymap.Control

    static func middle(of caps: CGSize, for control: Keymap.Control, in picture: CGSize) -> CGPoint {
        func fit(_ place: Double, _ length: CGFloat, _ side: CGFloat) -> CGFloat {
            length >= side ? side / 2 : min(max(place * side, length / 2), side - length / 2)
        }
        return CGPoint(x: fit(control.x, caps.width, picture.width), y: fit(control.y, caps.height, picture.height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for caps in subviews {
            let middle = Self.middle(of: caps.sizeThatFits(.unspecified), for: control, in: bounds.size)
            caps.place(at: CGPoint(x: bounds.minX + middle.x, y: bounds.minY + middle.y), anchor: .center, proposal: .unspecified)
        }
    }
}

/// How far a stick, a skill or the camera reaches. Buttons only touch their spot.
struct ReachRing: View {
    let control: Keymap.Control
    let isSelected: Bool
    let size: CGSize

    var body: some View {
        if control.kind != .button {
            let radius = control.radius * min(size.width, size.height)
            Circle()
                .strokeBorder(isSelected ? Color.white : .capRing, style: StrokeStyle(lineWidth: isSelected ? 1.5 : 1, dash: isSelected ? [] : [4, 4]))
                .frame(width: radius * 2, height: radius * 2)
                .position(x: control.x * size.width, y: control.y * size.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The caps on the picture while keys play.
struct PlayingCaps: View {
    let controls: [Keymap.Control]

    var body: some View {
        GeometryReader { area in
            ForEach(controls.filter { !$0.keys.isEmpty }) { control in
                CapSpot(control: control) { ControlMark(control: control, look: .playing) }.frame(width: area.size.width, height: area.size.height)
            }
        }
        .ignoresSafeArea()
    }
}

/// A key as its cap shows it: its letter or name, or a drawing of the button on a mouse or a gamepad.
private struct KeyFace: View {
    let key: String

    var body: some View {
        if key.hasPrefix("mouse.") {
            MouseMark(button: String(key.dropFirst(6)))
        } else if let symbol = Self.gamepad[key] {
            Image(systemName: symbol).imageScale(.large)
        } else {
            Text(verbatim: Keymap.displayName(key))
        }
    }

    private static let gamepad = [
        "pad.a": "a.circle", "pad.b": "b.circle", "pad.x": "x.circle", "pad.y": "y.circle",
        "pad.l1": "l1.rectangle.roundedbottom", "pad.r1": "r1.rectangle.roundedbottom",
        "pad.l2": "l2.rectangle.roundedtop", "pad.r2": "r2.rectangle.roundedtop",
        "pad.l3": "l.joystick.press.down", "pad.r3": "r.joystick.press.down",
        "pad.up": "dpad.up.filled", "pad.down": "dpad.down.filled", "pad.left": "dpad.left.filled", "pad.right": "dpad.right.filled",
        "pad.menu": "line.3.horizontal.circle", "pad.options": "ellipsis.circle", "pad.home": "house.circle",
    ]
}

/// A mouse with the button that is meant. The system has no such symbols.
private struct MouseMark: View {
    let button: String

    var body: some View {
        ZStack {
            Capsule().strokeBorder(lineWidth: 1.25)
            switch button {
            case "left", "right":
                Capsule().inset(by: 2.5)
                    .clipShape(Rectangle().size(width: 5, height: 8).offset(x: button == "left" ? 0 : 7))
            case "middle": Capsule().frame(width: 2.5, height: 6).offset(y: -2.5)
            default:
                let arrow = ["scrollUp": "arrow.up", "scrollDown": "arrow.down", "back": "arrow.left"][button] ?? "arrow.right"
                Image(systemName: arrow).font(.system(size: 7, weight: .bold))
            }
        }
        .frame(width: 12, height: 17)
    }
}

extension Keymap.Control {
    fileprivate var spokenName: String { ([kind.title, label] + keys.map(Keymap.displayName)).filter { !$0.isEmpty }.joined(separator: ", ") }
}

extension Keymap.Control.Kind {
    var title: String {
        switch self {
        case .button: return tr("Button")
        case .stick: return tr("Stick")
        case .skill: return tr("Aimed Skill")
        case .aim: return tr("Camera")
        }
    }

    /// Next to the key, for controls that do more than touch their spot.
    fileprivate var symbol: String? {
        switch self {
        case .button, .stick: return nil
        case .skill: return "scope"
        case .aim: return "eye"
        }
    }
}
