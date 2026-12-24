// Draws the app icon, a device that is a G: swift scripts/make-icon.swift
// Writes Resources/Gawport.icns, the site's copies and site/img/og.jpg, the picture that links to the site show.
// With a size and a file it writes that one picture of the icon instead.
import SwiftUI

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

/// The numbers of `Brand.swift`: `liveFill` and `liveGlint` in the dark, `iconMetal`, and the two greys of `quiet`.
let live = 0x32D8CD, glint = 0xD8FFFA, metal = [0xE6EAEE, 0xC2C8D0, 0x9AA0A8]

func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: x, y: y, width: width, height: height) }

/// The corner of macOS, not a circle's.
func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath { Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath }
func capsule(_ rect: CGRect) -> CGPath { CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil) }

func canvas(_ width: Int, _ height: Int, _ alpha: CGImageAlphaInfo = .premultipliedLast) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue)!
}

/// Where the parts lie on Apple's grid of 1024 points, origin at the bottom left. Each size has edges that lie on
/// its pixels, the same stroke all around, and an opening at least as wide as that stroke, or the G would close.
struct Plan {
    let plate, device, slot: CGRect
    let stroke: CGFloat
    /// The upper end of the opening.
    let end: CGFloat

    init(_ side: Int) {
        switch side {
        case ..<20:
            (plate, device, slot) = (box(64, 64, 896, 896), box(192, 192, 640, 640), box(448, 384, 384, 128))
            (stroke, end) = (128, 640)
        case ..<40:
            (plate, device, slot) = (box(96, 96, 832, 832), box(192, 288, 640, 448), box(480, 448, 352, 64))
            (stroke, end) = (64, 608)
        case ..<100:
            (plate, device, slot) = (box(100, 100, 824, 824), box(192, 288, 640, 448), box(480, 448, 352, 64))
            (stroke, end) = (64, 612)
        default:
            // A little above the middle: most of the G's weight is in its lower half.
            (plate, device, slot) = (box(100, 100, 824, 824), box(192, 288, 640, 464), box(472, 456, 360, 72))
            (stroke, end) = (72, 636)
        }
    }

    /// The outline of the device, from below the slot all the way round to the end of the opening.
    func frame(isRound: Bool) -> CGPath {
        let gap = CGPath(rect: box(700, slot.midY, 300, end - slot.midY), transform: nil)
        return rounded(device.insetBy(dx: stroke / 2, dy: stroke / 2), 124 - stroke / 2).lineSubtracting(gap)
            .copy(strokingWithWidth: stroke, lineCap: isRound ? .round : .butt, lineJoin: .round, miterLimit: 1).normalized()
    }
}

struct Icon {
    let context: CGContext
    let side: Int
    /// Below 40 pixels there is no glow and no shadow: they are dirt there.
    var isSmall: Bool { side < 40 }

    static func draw(_ side: Int) -> CGImage {
        let icon = Icon(context: canvas(side, side), side: side)
        icon.context.scaleBy(x: CGFloat(side) / 1024, y: CGFloat(side) / 1024)
        icon.draw(Plan(side))
        return icon.context.makeImage()!
    }

    /// The device is pale metal, and its screen as dark as our wallpaper. In it lies the lit slot, the crossbar of
    /// the G, and its light gets out at the opening.
    private func draw(_ plan: Plan) {
        let (device, slot) = (plan.device, plan.slot), plate = rounded(plan.plate, 186), frame = plan.frame(isRound: !isSmall)
        within(plate) {
            fade([color(0x363C44), color(0x0F1114)], from: CGPoint(x: 0, y: plan.plate.maxY), to: CGPoint(x: 0, y: plan.plate.minY))
            within(rounded(device.insetBy(dx: 30, dy: 30), 94)) {
                fade([color(0x061718), color(0x061718, 0)], from: CGPoint(x: 480, y: 0), to: CGPoint(x: 790, y: 0))
            }
            light(live, 0.45, at: CGPoint(x: slot.midX, y: slot.midY), 400, 260)

            shadow(color(0x07090B, 0.55), blur: 36, down: 14) { fill(frame) }
            within(frame) {
                fade(metal.map { color($0) }, from: CGPoint(x: 0, y: device.maxY), to: CGPoint(x: 0, y: device.minY))
                if !isSmall { edge(frame, 3, [0.7, 0.12, 0.1], in: device) }
            }
            // The slot is a whole one, as everywhere in the app, and lies on the metal.
            shadow(color(live, 0.7), blur: 56) { fill(capsule(slot)) }
            within(frame) { shadow(color(0x062422, 0.9), blur: 26) { fill(capsule(slot)) } }
            within(capsule(slot)) {
                fade([color(live), color(live)], from: .zero, to: CGPoint(x: 1, y: 0))
                // Brightest in the middle, and round at the top, or the eye sees a line there.
                let swell = stride(from: 0, through: 1, by: 0.125).map { color(glint, (isSmall ? 0.35 : 0.65) * pow(sin($0 * .pi), 2)) }
                fade(swell, from: CGPoint(x: slot.minX, y: 0), to: CGPoint(x: slot.maxX, y: 0))
            }
            // At least one pixel, and down to the foot: without it the plate is lost on a dark desktop.
            edge(plate, max(3, 1024 / CGFloat(side)), isSmall ? [0.18, 0.1, 0.12] : [0.3, 0.1, 0.12], in: plan.plate)
        }
    }

    // MARK: Tools

    private func within(_ path: CGPath, _ body: () -> Void) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        body()
        context.restoreGState()
    }

    private func fill(_ path: CGPath) {
        context.addPath(path)
        context.fillPath()
    }

    private func fade(_ colors: [CGColor], at places: [CGFloat]? = nil, from start: CGPoint, to end: CGPoint) {
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: places)!
        context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// Light around a point, falling off softly.
    private func light(_ hex: Int, _ alpha: CGFloat, at center: CGPoint, _ width: CGFloat, _ height: CGFloat) {
        let steps = stride(from: CGFloat(0), through: 1, by: 0.1), colors = steps.map { color(hex, alpha * pow(1 - $0, 2)) }
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: Array(steps))!
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: 1, y: height / width)
        context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: width, options: [])
        context.restoreGState()
    }

    /// Dark or lit. What casts it is drawn over afterwards. Shadows count in pixels, whatever the scale.
    private func shadow(_ color: CGColor, blur: CGFloat, down: CGFloat = 0, _ body: () -> Void) {
        guard !isSmall else { return }
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -down * context.ctm.a), blur: blur * context.ctm.a, color: color)
        context.setFillColor(color.copy(alpha: 1)!)
        body()
        context.restoreGState()
    }

    /// The edge that catches the light from above.
    private func edge(_ path: CGPath, _ width: CGFloat, _ strength: [CGFloat], in area: CGRect) {
        within(path.copy(strokingWithWidth: 2 * width, lineCap: .butt, lineJoin: .round, miterLimit: 1)) {
            fade(strength.map { color(0xFFFFFF, $0) }, at: [0, 0.4, 1], from: CGPoint(x: 0, y: area.maxY), to: CGPoint(x: 0, y: area.minY))
        }
    }
}

/// The site in one picture: the icon, its first words, and a game. In the type and the light colours of `site/style.css`.
func card(_ shot: URL) -> CGImage {
    let context = canvas(1200, 630, .noneSkipLast), ink = NSColor(cgColor: color(0x24221D))!
    context.setFillColor(color(0xFCFAF6))
    context.fill(box(0, 0, 1200, 630))
    context.interpolationQuality = .high
    // One pixel stays one pixel. The plate begins where the words do.
    context.draw(Icon.draw(64), in: box(58, 516, 64, 64))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    func write(_ words: String, _ size: CGFloat, at place: CGPoint) {
        let font = NSFont.systemFont(ofSize: size, weight: .semibold, width: .expanded)
        NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: ink]).draw(at: place)
    }
    write("Gawport", 30, at: CGPoint(x: 134, y: 530))
    write("Android games on your Mac,\neach in its own window", 54, at: CGPoint(x: 62, y: 368))
    guard let game = NSImage(contentsOf: shot) else { fatalError("no \(shot.path)") }
    let area = box(64, 330 - 1072 * game.size.height / game.size.width, 1072, 1072 * game.size.height / game.size.width)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -8), blur: 48, color: color(0x000000, 0.25))
    context.addPath(rounded(area, 10))
    context.setFillColor(color(0x000000))
    context.fillPath()
    context.restoreGState()
    context.addPath(rounded(area, 10))
    context.clip()
    game.draw(in: area)
    return context.makeImage()!
}

func png(_ image: CGImage) -> Data { NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])! }

let arguments = CommandLine.arguments.dropFirst()
if arguments.count == 2, let side = Int(arguments[1]) {
    try png(Icon.draw(side)).write(to: URL(fileURLWithPath: arguments[2]))
    exit(0)
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appendingPathComponent("Gawport.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    // macOS 26 puts these two into a white frame, whatever their shape. Without them it makes a larger one smaller.
    if size > 32 { try png(Icon.draw(size)).write(to: set.appendingPathComponent("icon_\(size)x\(size).png")) }
    try png(Icon.draw(size * 2)).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"),
                           arguments: ["-c", "icns", set.path, "-o", root.appendingPathComponent("Resources/Gawport.icns").path])
tool.waitUntilExit()
try? FileManager.default.removeItem(at: set)
guard tool.terminationStatus == 0 else { exit(1) }

let site = root.appendingPathComponent("site/img")
for side in [16, 32, 64, 180] { try png(Icon.draw(side)).write(to: site.appendingPathComponent("icon-\(side).png")) }
// A game is a photograph to a PNG: half a megabyte, and with fewer colours its sky has steps.
let shared = NSBitmapImageRep(cgImage: card(site.appendingPathComponent("player.webp"))).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!
try shared.write(to: site.appendingPathComponent("og.jpg"))
