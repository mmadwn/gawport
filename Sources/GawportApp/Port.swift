import GawportCore
import SwiftUI

/// What a port reports.
enum PortState: Equatable {
    case stopped
    /// On the way, with the part that is really done.
    case filling(Double)
    case running
    case failed
}

extension PortState {
    /// How far it is, in words. Nil when nothing is on its way.
    var percent: String? {
        guard case .filling(let part) = self else { return nil }
        return part.formatted(.percent.precision(.fractionLength(0)))
    }

    init(_ device: AppModel.Live) {
        switch device.life.phase {
        case .failed: self = .failed
        case .spawning: self = .filling(device.life.startProgress)
        // A phase outlives an engine that died.
        case .booting where device.isRunning: self = .filling(device.life.startProgress)
        case .ready where device.isRunning: self = .running
        default: self = .stopped
        }
    }
}

extension LifecycleSnapshot {
    /// How far a start has come, by the steps that were seen and never by the clock: the engine is
    /// there, it talks, Android answers, Android is up.
    var startProgress: Double {
        switch phase {
        case .spawning: return milestones.grpcReadyAt == nil ? 0.1 : 0.3
        case .booting: return milestones.adbReadyAt == nil ? 0.3 : 0.6
        case .ready: return 1
        case .stopped, .stopping, .failed: return 0
        }
    }
}

/// Gawport's one shape: the slot a device docks into. It is the mark, the status light and the
/// progress bar, and each state has a shape of its own, so none of them needs its colour.
struct Port: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: PortState
    var size = Metrics.portMark
    /// Red while recording.
    var light = Color.liveFill

    var body: some View {
        if #available(macOS 14, *) {
            OnSelection { isSelected in isSelected ? shape(light: .white, edge: .white, alarm: .white, isAlive: false) : shape(light: light) }
        } else {
            shape(light: light)
        }
    }

    private func shape(light: Color, edge: Color = .portEdge, alarm: Color = .alarm, isAlive: Bool = true) -> some View {
        ZStack {
            switch state {
            case .stopped:
                Capsule().strokeBorder(edge, lineWidth: line)
            case .filling(let part):
                Capsule().strokeBorder(light, lineWidth: line)
                Capsule().fill(light)
                    .overlay(alignment: .trailing) { if isAlive, !reduceMotion { Pulse().frame(maxWidth: size.height * 3) } }
                    .clipShape(Capsule())
                    .padding(line * 2).frame(width: Self.fillWidth(part, in: size))
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .running:
                Capsule().fill(light)
                    .shadow(color: light.opacity(0.5), radius: size.height * 0.3)
                    .shadow(color: light.opacity(0.35), radius: size.height)
            case .failed:
                BrokenCapsule().strokeBorder(alarm, style: StrokeStyle(lineWidth: line, lineCap: .round))
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(reduceMotion ? nil : .dock, value: state)
        .accessibilityElement()
        .accessibilityLabel(word)
        .accessibilityValue(state.percent ?? "")
    }

    private var line: CGFloat { max(1.5, size.height * 0.14) }

    /// The width of the fill with the gap around it. It starts as a round light at the leading edge
    /// and grows from there; nothing done yet shows nothing.
    static func fillWidth(_ part: Double, in size: CGSize) -> CGFloat {
        guard part > 0 else { return 0 }
        return size.height + (size.width - size.height) * min(part, 1)
    }

    private var word: String {
        switch state {
        case .stopped: return tr("Stopped")
        case .filling: return tr("In progress")
        case .running: return tr("Running")
        case .failed: return tr("Failed")
        }
    }

}

/// A light that comes and goes at the end of the fill. A step of a start can take half a minute, and
/// this says that it goes on without pretending to know how far it is.
private struct Pulse: View {
    @State private var isBright = false

    var body: some View {
        LinearGradient(colors: [.liveGlint.opacity(0), .liveGlint], startPoint: .leading, endPoint: .trailing)
            .opacity(isBright ? 1 : 0)
            .animation(.easeInOut(duration: 1.1).repeatForever(), value: isBright)
            .onAppear { isBright = true }
    }
}

/// Says whether a view lies on a selected row, where teal on the user's accent colour would drown.
/// White is what macOS gives text and symbols there. Unknown before macOS 14.
@available(macOS 14, *)
struct OnSelection<Content: View>: View {
    @Environment(\.backgroundProminence) private var background
    @ViewBuilder let content: (Bool) -> Content

    var body: some View { content(background == .increased) }
}

/// The outline of a capsule, snapped in the middle.
private struct BrokenCapsule: InsettableShape {
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> Self { BrokenCapsule(inset: inset + amount) }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset), radius = r.height / 2
        // Wide enough to see in a mark and across a stage, and never more than the straight part.
        let gap = min(max(rect.height * 0.65, rect.width * 0.08), r.width - r.height) / 2
        return Path { path in
            path.move(to: CGPoint(x: r.midX - gap, y: r.minY))
            path.addArc(center: CGPoint(x: r.minX + radius, y: r.midY), radius: radius,
                        startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
            path.addLine(to: CGPoint(x: r.midX - gap, y: r.maxY))
            path.move(to: CGPoint(x: r.midX + gap, y: r.maxY))
            path.addArc(center: CGPoint(x: r.maxX - radius, y: r.midY), radius: radius,
                        startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
            path.addLine(to: CGPoint(x: r.midX + gap, y: r.minY))
        }
    }
}
