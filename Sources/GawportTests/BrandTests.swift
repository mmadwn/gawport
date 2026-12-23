import AppKit
@testable import GawportApp
import GawportCore

/// What a port shows for a device, from the click on Start to the end.
@MainActor
func testPortState() {
    func port(_ phase: InstancePhase, isRunning: Bool, engineIsUp: Bool = false, answers: Bool = false) -> PortState {
        let milestones = BootMilestones(spawnedAt: Date(), grpcReadyAt: engineIsUp ? Date() : nil, adbReadyAt: answers ? Date() : nil)
        return PortState(.init(isRunning: isRunning, life: LifecycleSnapshot(avd: "a", phase: phase, milestones: milestones)))
    }
    let start = [port(.spawning, isRunning: false), port(.spawning, isRunning: true, engineIsUp: true), port(.booting, isRunning: true, engineIsUp: true),
                 port(.booting, isRunning: true, engineIsUp: true, answers: true)]
    let parts = start.map { state -> Double in if case .filling(let part) = state { part } else { -1 } }
    expect(parts[0] > 0 && parts[0] < parts[1] && parts[1] <= parts[2] && parts[2] < parts[3] && parts[3] < 1, "a start fills the port step by step: \(start)")
    expect(port(.ready, isRunning: true) == .running, "and lights it when Android is up")
    expect(port(.stopping, isRunning: true) == .stopped && port(.stopped, isRunning: false) == .stopped, "it is dark from the moment of a stop")
    expect(port(.failed, isRunning: false) == .failed, "a failed start breaks it")
    expect(port(.ready, isRunning: false) == .stopped && port(.booting, isRunning: false) == .stopped, "an engine that died leaves no light on")
}

/// The fill is exactly as long as the work that is done, and never spills over.
@MainActor
func testPortFill() {
    let size = CGSize(width: 110, height: 10)
    let widths = [-1, 0, 0.5, 1, 7].map { Port.fillWidth($0, in: size) }
    expect(widths == [0, 0, 60, 110, 110], "nothing, half and all of the way: \(widths)")
}

/// Text is readable at 4.5 to 1 and a mark at 3 to 1, in light and dark. This is what has to hold
/// when the palette changes.
@MainActor
func testBrandContrast() {
    for look in [NSAppearance.Name.aqua, .darkAqua] {
        for (name, color, least) in [("live", NSColor.live, 4.5), ("alarm", .alarm, 4.5), ("quiet", .quiet, 4.5), ("liveFill", .liveFill, 3), ("portEdge", .portEdge, 3)] {
            let ratio = contrast(color, .stage, look)
            expect(ratio >= least, "\(name) on the stage in \(look.rawValue): \(ratio)")
        }
        let label = max(contrast(.action, .white, look), contrast(.action, .black, look))
        expect(label >= 4.5, "the label of the primary button in \(look.rawValue): \(label)")
        expect(contrast(.chosen, .white, look) >= 4.5, "the label of the chosen tab in \(look.rawValue): \(contrast(.chosen, .white, look))")
    }
}

/// How well a colour reads on another one, which may shine through it, by WCAG's formula.
@MainActor
func contrast(_ a: NSColor, _ b: NSColor, _ look: NSAppearance.Name) -> Double {
    /// Relative luminance.
    func brightness(_ color: NSColor, over back: NSColor) -> Double {
        func linear(_ part: CGFloat) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        var sum = 0.0
        NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
            let top = color.usingColorSpace(.sRGB)!, rgb = back.usingColorSpace(.sRGB)!.blended(withFraction: top.alphaComponent, of: top.withAlphaComponent(1))!
            sum = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        }
        return sum
    }
    let pair = [brightness(a, over: b), brightness(b, over: b)].sorted()
    return (pair[1] + 0.05) / (pair[0] + 0.05)
}
