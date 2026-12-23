import SwiftUI

/// The light of a screen. Without it the last picture stays, dark and pale; a device that starts
/// wakes up halfway between.
enum ScreenLight {
    case on, waking, off

    init(_ state: PortState) {
        switch state {
        case .running: self = .on
        case .filling: self = .waking
        case .stopped, .failed: self = .off
        }
    }

    var look: (brightness: Double, saturation: Double) {
        switch self {
        case .on: return (1, 1)
        case .waking: return Metrics.waking
        case .off: return Metrics.off
        }
    }
}

/// The screen of a device in its true proportions, as large as there is room.
struct DeviceScreen: View {
    /// Of the panel, in pixels.
    let panel: CGSize
    let picture: NSImage?
    var light = ScreenLight.on
    var isRaised = false

    var body: some View {
        GeometryReader { area in
            let shape = RoundedRectangle(cornerRadius: min(area.size.width, area.size.height) * Metrics.deviceCorner, style: .continuous)
            ZStack {
                shape.fill(.screenOff)
                    .shadow(color: isRaised ? .deviceShadow : .clear, radius: 12, y: 4)
                if let picture {
                    Image(nsImage: picture).resizable().saturation(light.look.saturation).clipShape(shape)
                    shape.fill(.black).opacity(1 - light.look.brightness)
                }
                shape.strokeBorder(.ring, lineWidth: 1)
            }
        }
        .aspectRatio(panel, contentMode: .fit)
    }
}

/// A device standing on its port. It rises out of it when it starts and sinks back when it stops.
struct DeviceFrame: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let panel: CGSize
    let picture: NSImage?
    let state: PortState
    /// Set for a device that is only shown and not there yet.
    var light: ScreenLight?

    /// Up from the first moment of a start, so a click on Start is answered at once.
    private var isUp: Bool {
        switch state {
        case .filling, .running: return true
        case .stopped, .failed: return false
        }
    }

    var body: some View {
        DeviceScreen(panel: panel, picture: picture, light: light ?? ScreenLight(state), isRaised: true)
            .modifier(Lowered(part: isUp ? 0 : Metrics.sunk))
            // Without motion, the device in its new place fades in over the old one.
            .id(reduceMotion ? isUp : true)
            .transition(.opacity)
            .clipShape(AboveFloor())
            .overlay(alignment: .bottom) {
                GeometryReader { area in
                    Port(state: state, size: CGSize(width: area.size.width + 2 * Metrics.portOverhang, height: Metrics.portStage))
                        // The front of the slot: what is down in it is out of sight.
                        .background(.stage, in: Capsule())
                        .position(x: area.size.width / 2, y: area.size.height)
                }
            }
            .padding(.horizontal, Metrics.portOverhang)
            .padding(.bottom, Metrics.portStage / 2)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .dock, value: state)
    }
}

/// Moves a view down by a part of its own height.
private struct Lowered: GeometryEffect {
    var part: Double
    var animatableData: Double {
        get { part }
        set { part = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 0, y: size.height * part))
    }
}

/// Everything but what is below the port, with room around it for the shadow.
private struct AboveFloor: Shape {
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX - 60, y: rect.minY - 60, width: rect.width + 120, height: rect.height + 60))
    }
}
