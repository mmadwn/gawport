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
        // Forms, sheets and settings stand on the system's grey, which was darker before macOS 26.
        for ground in [NSColor.windowBackgroundColor, .controlBackgroundColor, look == .aqua ? NSColor(white: 0xEC / 255, alpha: 1) : NSColor(white: 0x32 / 255, alpha: 1)] {
            for (name, color) in [("quiet", NSColor.quiet), ("alarm", .alarm), ("live", .live)] {
                expect(contrast(color, ground, look) >= 4.5, "\(name) on a form in \(look.rawValue): \(contrast(color, ground, look))")
            }
        }
        let label = max(contrast(.action, .white, look), contrast(.action, .black, look))
        expect(label >= 4.5, "the label of the primary button in \(look.rawValue): \(label)")
        expect(contrast(.chosen, .white, look) >= 4.5, "the label of the chosen tab in \(look.rawValue): \(contrast(.chosen, .white, look))")
    }
}

/// Increase Contrast in System Settings is for thin lines and small print, which is what the brand has a lot of.
@MainActor
func testIncreasedContrast() {
    defer { NSColor.isAlwaysStrong = false }
    for look in [NSAppearance.Name.aqua, .darkAqua] {
        func on(_ color: NSColor, _ ground: NSColor, _ isStrong: Bool) -> Double {
            NSColor.isAlwaysStrong = isStrong
            return contrast(color, ground, look)
        }
        for (name, color, least) in [("quiet", NSColor.quiet, 7), ("portEdge", .portEdge, 4.5), ("liveFill", .liveFill, 4.5), ("ring", .ring, 3)] {
            let strong = on(color, .stage, true), normal = on(color, .stage, false)
            expect(strong >= least && strong > normal, "\(name) on the stage in \(look.rawValue): \(strong), else \(normal)")
        }
        expect(on(.capRing, .cap, true) >= 7 && on(.capRing, .cap, false) < 7, "the edge of a key cap in \(look.rawValue): \(on(.capRing, .cap, true))")
    }
}

/// How well a colour reads on another one, which may shine through it, by WCAG's formula.
@MainActor
func contrast(_ a: NSColor, _ b: NSColor, _ look: NSAppearance.Name) -> Double {
    /// In the numbers that the formula is made for. `NSColor` blends in others, which made pale text look readable.
    func parts(_ color: NSColor) -> [Double] {
        let color = color.usingColorSpace(.sRGB)!
        return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent].map(Double.init)
    }
    /// Relative luminance.
    func brightness(_ top: [Double], over back: [Double]) -> Double {
        func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        let mixed = (0..<3).map { linear(top[$0] * top[3] + back[$0] * (1 - top[3])) }
        return 0.2126 * mixed[0] + 0.7152 * mixed[1] + 0.0722 * mixed[2]
    }
    var pair: [Double] = []
    NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
        let (a, b) = (parts(a), parts(b))
        pair = [brightness(a, over: b), brightness(b, over: b)].sorted()
    }
    return (pair[1] + 0.05) / (pair[0] + 0.05)
}
