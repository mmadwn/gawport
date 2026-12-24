import SwiftUI

/// The light of a screen. Without it the last picture stays, dark and pale. While a device starts,
/// its screen wakes up as the port fills.
enum ScreenLight: Hashable {
    case on, waking(Double), off

    init(_ state: PortState) {
        switch state {
        case .running, .asking: self = .on
        case .filling(let part): self = .waking(part)
        case .stopped, .failed: self = .off
        }
    }

    var look: (brightness: Double, saturation: Double) {
        let part: Double
        switch self {
        case .on: part = 1
        case .waking(let done): part = Metrics.waking.from + (Metrics.waking.to - Metrics.waking.from) * min(max(done, 0), 1)
        case .off: part = 0
        }
        return (Metrics.off.brightness + (1 - Metrics.off.brightness) * part, Metrics.off.saturation + (1 - Metrics.off.saturation) * part)
    }
}

/// How a device is built, the same everywhere and in our icon: a slim body, and in it the screen, whose
/// corners have the same middle as the body's. All of it lies on whole pixels.
struct DeviceShape: Equatable {
    /// Of the whole body, or of as much as stands above the port.
    let size: CGSize
    let screen: CGRect
    /// The thickness of the body.
    let edge: CGFloat
    /// The body goes on below `size` by this much, so that its lower corners stay in the port.
    let depth: CGFloat

    /// As large as there is room. `pixel` is the size of one, in points.
    init(_ panel: CGSize, in room: CGSize, isStanding: Bool = false, pixel: CGFloat = 1) {
        func snap(_ length: CGFloat) -> CGFloat { (length / pixel).rounded() * pixel }
        let ends: CGFloat = isStanding ? 1 : 2, part = Metrics.deviceEdge * min(panel.width, panel.height)
        let free = min(room.width / (panel.width + 2 * part), room.height / (panel.height + ends * part))
        edge = max(snap(part * free), 1)
        let most = CGSize(width: max(snap(room.width) - 2 * edge, pixel), height: max(snap(room.height) - ends * edge, pixel))
        let scale = min(most.width / panel.width, most.height / panel.height)
        screen = CGRect(x: edge, y: edge, width: min(max(snap(panel.width * scale), pixel), most.width), height: min(max(snap(panel.height * scale), pixel), most.height))
        size = CGSize(width: screen.width + 2 * edge, height: screen.height + ends * edge)
        depth = isStanding ? Metrics.portStage + 2 * (edge + Metrics.deviceCorner * min(screen.width, screen.height)) : 0
    }

    /// Standing on its port, which takes a part of the room. Without one if it is upright and very small.
    static func onPort(_ panel: CGSize, in room: CGSize) -> DeviceShape {
        let (part, most) = Metrics.portOverhang, width = max(room.width / (1 + 2 * part), room.width - 2 * most)
        let standing = DeviceShape(panel, in: CGSize(width: max(width, 1), height: max(room.height - Metrics.portStage, 1)), isStanding: true)
        return panel.height > panel.width && standing.size.width < Metrics.narrowestOnPort ? DeviceShape(panel, in: room) : standing
    }

    var hasPort: Bool { depth > 0 }

    /// How far the port reaches past the device on each side.
    var overhang: CGFloat { hasPort ? min((size.width * Metrics.portOverhang.part).rounded(.down), Metrics.portOverhang.most) : 0 }

    /// With the port, if there is one.
    var sizeOnPort: CGSize { CGSize(width: size.width + 2 * overhang, height: size.height + (hasPort ? Metrics.portStage : 0)) }

    /// Too small for more than a line around the screen.
    var isSmall: Bool { edge < 3 }

    /// The corners of the screen.
    var corner: CGFloat { Metrics.deviceCorner * min(screen.width, screen.height) }

    /// The outline of the body, or of a line inside of it. `edge` further in is the screen.
    func outline(_ inset: CGFloat = 0) -> Path {
        let area = CGRect(x: 0, y: 0, width: size.width, height: size.height + depth)
        return Path(roundedRect: area.insetBy(dx: inset, dy: inset), cornerRadius: corner + edge - inset, style: .continuous)
    }
}

/// The body in front of a picture and behind it.
private struct Casing: Shape {
    let shape: DeviceShape
    var inset: CGFloat = 0
    var hasHole = false

    func path(in rect: CGRect) -> Path {
        var path = shape.outline(inset)
        if hasHole { path.addPath(shape.outline(shape.edge)) }
        return path
    }
}

/// A device with what its screen shows. The picture may change often, so it lies between two parts of the
/// body that stay as they are: the front one covers its corners, and nothing has to be cut.
struct DeviceBody: View {
    let shape: DeviceShape
    let picture: NSImage?
    var light = ScreenLight.on

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !shape.isSmall {
                Casing(shape: shape).fill(.deviceRim).shadow(color: .deviceShadow, radius: 12, y: 4)
                Casing(shape: shape, inset: 1).fill(.deviceBody)
            }
            screen.frame(width: shape.screen.width, height: shape.screen.height).offset(x: shape.screen.minX, y: shape.screen.minY)
            // When small, one line in the colour that is seen on the ground.
            Casing(shape: shape, inset: shape.isSmall ? 0 : shape.edge / 2, hasHole: true)
                .fill(shape.isSmall ? Color.deviceLine : .deviceBody, style: FillStyle(eoFill: true))
        }
        .frame(width: shape.size.width, height: shape.size.height, alignment: .topLeading)
    }

    @ViewBuilder
    private var screen: some View {
        if let picture {
            Image(nsImage: picture).resizable().saturation(light.look.saturation)
                .overlay(.black.opacity(1 - light.look.brightness))
        } else {
            Rectangle().fill(.screenOff)
        }
    }
}

/// A whole device, as large as there is room: in the list and in forms.
struct SmallDevice: View {
    @Environment(\.displayScale) private var displayScale
    /// Of the screen, in pixels.
    let panel: CGSize
    let picture: NSImage?
    var light = ScreenLight.on

    var body: some View {
        GeometryReader { area in
            let pixel = 1 / max(displayScale, 1), shape = DeviceShape(panel, in: area.size, pixel: pixel)
            DeviceBody(shape: shape, picture: picture, light: light)
                .offset(x: ((area.size.width - shape.size.width) / 2 / pixel).rounded() * pixel, y: ((area.size.height - shape.size.height) / 2 / pixel).rounded() * pixel)
        }
    }
}

/// A device standing in its port. It rises out of it when it starts and sinks back when it stops. One that is
/// too small for a port only lights up and goes dark.
struct DeviceFrame: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Made with `onPort`.
    let shape: DeviceShape
    let picture: NSImage?
    let state: PortState
    /// Set for a device that is only shown and not there yet.
    var light: ScreenLight?

    /// Up from the first moment of a start, so a click on Start is answered at once.
    private var isUp: Bool {
        switch state {
        case .filling, .running, .asking: return true
        case .stopped, .failed: return false
        }
    }

    var body: some View {
        DeviceBody(shape: shape, picture: picture, light: light ?? ScreenLight(state))
            .modifier(Lowered(by: isUp || !shape.hasPort ? 0 : (shape.size.height * Metrics.sunk).rounded()))
            // Without motion, the device in its new place fades in over the old one.
            .id(reduceMotion ? isUp : true)
            .transition(.opacity)
            .clipShape(AboveFloor(isThere: shape.hasPort))
            .overlay(alignment: .top) {
                if shape.hasPort {
                    // The screen ends where the port begins, so all of it is seen while the device is up.
                    Port(state: state, size: CGSize(width: shape.sizeOnPort.width, height: Metrics.portStage))
                        // The front of the slot: what is down in it is out of sight.
                        .background(.stage, in: Capsule())
                        .offset(y: shape.size.height)
                }
            }
            .padding(.horizontal, shape.overhang)
            .padding(.bottom, shape.sizeOnPort.height - shape.size.height)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .dock, value: state)
    }
}

/// Moves what is drawn already. `offset` draws the body anew in every step of the way.
private struct Lowered: GeometryEffect {
    var by: CGFloat
    var animatableData: CGFloat {
        get { by }
        set { by = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 0, y: by)) }
}

/// Everything but what is below the middle of the port, with room around it for the shadow.
private struct AboveFloor: Shape {
    let isThere: Bool

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX - 60, y: rect.minY - 60, width: rect.width + 120, height: rect.height + 60 + (isThere ? (Metrics.portStage / 2).rounded() : 60)))
    }
}
