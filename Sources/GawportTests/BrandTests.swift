import AppKit
@testable import GawportApp
@testable import GawportCore
import SwiftUI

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
    let asks = AppModel.Live(isRunning: true, life: LifecycleSnapshot(avd: "a", phase: .failed, milestones: BootMilestones(), failure: LaunchFailure(kind: .adbUnavailable, message: "")))
    expect(PortState(asks) == .asking && ScreenLight(.asking) == .on, "Android that asks for a yes is up, and nothing is broken")
    func new(up seconds: Double, settled: Date? = nil) -> AppModel.Live {
        var steps = BootMilestones(spawnedAt: Date(), bootCompletedAt: Date(timeIntervalSinceNow: -seconds))
        steps.settledAt = settled
        return .init(isRunning: true, life: LifecycleSnapshot(avd: "a", phase: .ready, milestones: steps), isNew: true)
    }
    let first = new(up: 2)
    expect(first.isStarting && !first.isReady && PortState(first) == .filling(0.9), "a new device is not shown with Android's wallpaper: \(PortState(first))")
    expect(new(up: 2, settled: Date()).isReady && PortState(new(up: 2, settled: Date())) == .running, "but as soon as it has ours or will not get it")
    expect(new(up: 70).isReady, "and nobody waits for that for long")
    expect(port(.ready, isRunning: false) == .stopped && port(.booting, isRunning: false) == .stopped, "an engine that died leaves no light on")
}

/// A screen wakes up on the way, and is only lit at the end of it.
@MainActor
func testScreenWakesUp() {
    let way = [PortState.stopped, .filling(0), .filling(0.4), .filling(0.9), .filling(1), .running].map { ScreenLight($0).look.brightness }
    expect(zip(way, way.dropFirst()).allSatisfy { $0 < $1 } && way.last == 1, "it is brighter with every step: \(way)")
    let noon = Date(timeIntervalSince1970: 1_798_103_640), zone = TimeZone.current.secondsFromGMT(for: noon)
    let clocks = ["en_US", "id_ID"].map { HomeScreen.clock(noon.addingTimeInterval(-Double(zone)), Locale(identifier: $0)) }
    expect(clocks == ["9:14", "09.14"], "the clock is the one that Android shows there: \(clocks)")
}

/// The room for a device beside its apps, in the smallest window, an ordinary and a large one.
let stageAreas = [CGSize(width: 444, height: 390), CGSize(width: 704, height: 592), CGSize(width: 1400, height: 1000)]

/// Every size that the app draws a device at.
@MainActor
private func shapes(of panel: CGSize) -> [DeviceShape] {
    // The list, the choices of the first run and the form, on both kinds of screens.
    [CGSize(width: 36, height: 36), CGSize(width: 56, height: 48), CGSize(width: 56, height: 56)].flatMap { room in
        [0.5, 1].map { DeviceShape(panel, in: room, pixel: $0) }
    } + stageAreas.map { StagePlan(panel, in: $0).device } + [CGSize(width: 300, height: 600), CGSize(width: 260, height: 200)].map { .onPort(panel, in: $0) }
}

/// The rounded corners of the screen cut into Android's clock. Its places are measured on real screens: in
/// `dp` from the nearer side and from the top, for a phone that is upright and for everything wider.
@MainActor
func testTheStatusBarIsWhole() {
    let screens = DeviceModel.all.map { ($0.width, $0.height, $0.dpi) } + ResolutionPreset.all.map { ($0.width, $0.height, $0.dpi) }
    for (width, height, dpi) in Set(screens.map { [$0.0, $0.1, $0.2] }).map({ ($0[0], $0[1], $0[2]) }) {
        for panel in [CGSize(width: width, height: height), CGSize(width: height, height: width)] {
            let dp = CGFloat(dpi) / 160, isPhone = panel.width < panel.height && panel.width / dp < 600
            let clock = isPhone ? CGRect(x: 5, y: 6, width: 34, height: 11) : CGRect(x: 16.5, y: 6, width: 27, height: 11)
            let battery = CGRect(x: panel.width / dp - 24 - 30, y: 5.5, width: 30, height: 13), face = CGRect(x: panel.width / dp - 22 - 18, y: 3, width: 18, height: 18)
            for shape in shapes(of: panel) {
                // Enlarged: `contains` takes small curves for straight lines.
                let glass = shape.outline(shape.edge).applying(CGAffineTransform(scaleX: 50, y: 50)), scale = CGSize(width: shape.screen.width / panel.width * dp, height: shape.screen.height / panel.height * dp)
                for (name, box) in [("clock", clock), ("battery", battery), ("face on the lock screen", face)] {
                    let corners = [(box.minX, box.minY), (box.maxX, box.minY), (box.minX, box.maxY), (box.maxX, box.maxY)].map {
                        CGPoint(x: (shape.screen.minX + $0.0 * scale.width) * 50, y: (shape.screen.minY + $0.1 * scale.height) * 50)
                    }
                    expect(corners.allSatisfy { glass.contains($0) }, "the \(name) of \(panel) at \(dpi) dpi is seen whole at \(shape.size)")
                }
            }
        }
    }
}

/// The lower corners began to curve above the port and were cut off by it.
@MainActor
func testTheSidesGoStraightIntoThePort() {
    for panel in [CGSize(width: 720, height: 1600), CGSize(width: 1600, height: 720), CGSize(width: 2560, height: 1600), CGSize(width: 1080, height: 1080)] {
        for shape in shapes(of: panel) {
            let onPixels = [shape.size.width, shape.size.height, shape.edge, shape.screen.width, shape.screen.height].allSatisfy { ($0 * 2).rounded() == $0 * 2 }
            expect(onPixels && shape.edge >= 1, "the edges of \(panel) lie on pixels: \(shape)")
            guard shape.depth > 0 else { continue }
            // A little higher than it ever stands, for a spring that is turned around on its way.
            let floor = shape.size.height + Metrics.portStage, top = 2 * (shape.corner + shape.edge)
            for (inset, line) in [(0, "body"), (shape.edge, "screen")] {
                let outline = shape.outline(inset)
                let isStraight = stride(from: top, through: floor, by: 0.5).allSatisfy {
                    outline.contains(CGPoint(x: inset + 0.01, y: $0)) && outline.contains(CGPoint(x: shape.size.width - inset - 0.01, y: $0))
                }
                expect(isStraight, "the \(line) of \(panel) goes straight down to the port at \(shape.size)")
            }
        }
    }
}

/// Between the long round ends of a port, a small upright device looked like something else.
@MainActor
func testThePortSuitsItsDevice() {
    let rooms = stride(from: CGFloat(60), through: 900, by: 12).flatMap { [CGSize(width: $0, height: 900), CGSize(width: 900, height: $0), CGSize(width: $0, height: $0)] }
    for panel in [CGSize(width: 720, height: 1600), CGSize(width: 1080, height: 2424), CGSize(width: 1600, height: 720), CGSize(width: 2560, height: 1600)] {
        let shapes = rooms.map { ($0, DeviceShape.onPort(panel, in: $0)) }, isUpright = panel.height > panel.width
        for (room, shape) in shapes {
            let whole = shape.sizeOnPort
            expect(whole.width <= room.width + 1 && whole.height <= room.height + 1, "\(panel) fits with its port into \(room): \(whole)")
            expect(shape.overhang <= 26 && shape.overhang <= shape.size.width / 10, "the port of \(panel) stays close to it in \(room): \(shape.overhang) beside \(shape.size.width)")
            expect(shape.hasPort || isUpright && shape.size.width < 110, "only a small upright one goes without: \(shape.size)")
            expect(!shape.hasPort || !isUpright || shape.size.width >= 100, "and all of those do: \(shape.size)")
            // It is not cut off where the port would be.
            if !shape.hasPort { expect(shape.outline().boundingRect.height == shape.size.height && whole == shape.size, "and it is seen whole: \(shape)") }
        }
        expect(shapes.contains { $0.1.overhang == 26 } && shapes.contains { !$0.1.hasPort } == isUpright, "\(panel) is seen both ways")
    }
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
        // Since macOS 26 the system picks black or white for it, before it was always white.
        var tab = contrast(.chosen, .white, look)
        if #available(macOS 26, *) { tab = max(tab, contrast(.chosen, .black, look)) }
        expect(tab >= 4.5, "the label of the chosen tab in \(look.rawValue): \(tab)")
        // In the dark the row is a veil over the sidebar.
        let row = look == .aqua ? NSColor.chosenRow : NSColor(white: 0x3E / 255, alpha: 1)
        expect(contrast(.labelColor, row, look) >= 4.5 && contrast(.live, row, look) >= 3, "the chosen row in \(look.rawValue): \(contrast(.live, row, look))")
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
        for (name, color, least) in [("quiet", NSColor.quiet, 7), ("portEdge", .portEdge, 4.5), ("liveFill", .liveFill, 4.5), ("ring", .ring, 3), ("deviceRim", .deviceRim, 3)] {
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
