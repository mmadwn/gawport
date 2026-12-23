// Draws the app icon, a lit screen standing in the port, and what the site shows of it:
//   swift scripts/make-icon.swift [slot|stand|ring]
// With a size and a file behind the name it writes that one picture instead.
import SwiftUI

typealias Hex = Int
func color(_ hex: Hex, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

/// The corner of macOS, not a circle's.
func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath { Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath }
func capsule(_ rect: CGRect) -> CGPath { CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil) }

/// Draws on Apple's grid of 1024 points, origin at the bottom left. Below 40 pixels everything is
/// larger and plainer: a glow is dirt there and a thin line is grey.
struct Icon {
    let context: CGContext
    let isSmall: Bool

    static func draw(_ variant: String, _ side: Int) -> CGImage {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(side) / 1024, y: CGFloat(side) / 1024)
        let icon = Icon(context: context, isSmall: side < 40)
        icon.plate {
            switch variant {
            case "ring": icon.ring()
            case "stand": icon.stand()
            default: icon.slot()
            }
        }
        return context.makeImage()!
    }

    // MARK: Parts

    func fade(_ path: CGPath, _ stops: [(CGFloat, CGColor)], from: CGPoint, to: CGPoint) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
        context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    func glow(_ blur: CGFloat, _ color: CGColor, _ body: () -> Void) {
        context.saveGState()
        // Shadows count in pixels, whatever the scale.
        if !isSmall { context.setShadow(offset: .zero, blur: blur * context.ctm.a, color: color) }
        body()
        context.restoreGState()
    }

    func fill(_ path: CGPath, _ color: CGColor) {
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath()
    }

    /// Light in the room around a point, wider than it is high.
    func light(at center: CGPoint, _ width: CGFloat, _ height: CGFloat, _ alpha: CGFloat) {
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: 1, y: height / width)
        let stops = stride(from: 0.0, through: 1, by: 0.125).map { ($0, color(0x32D8CD, alpha * pow(1 - $0, 2))) }
        let gradient = CGGradient(colorsSpace: nil, colors: stops.map(\.1) as CFArray, locations: stops.map { CGFloat($0.0) })!
        context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: width, options: [])
        context.restoreGState()
    }

    /// Below 40 pixels, edges lie on pixels.
    func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        guard isSmall else { return CGRect(x: x, y: y, width: width, height: height) }
        let pixel = 1 / context.ctm.a
        func snap(_ value: CGFloat) -> CGFloat { (value / pixel).rounded() * pixel }
        return CGRect(x: snap(x), y: snap(y), width: snap(x + width) - snap(x), height: snap(y + height) - snap(y))
    }

    /// Graphite, on Apple's grid: 824 points with 100 around them.
    func plate(_ body: () -> Void) {
        let area = isSmall ? box(84, 84, 856, 856) : box(100, 100, 824, 824), shape = rounded(area, 186)
        let (top, bottom) = (CGPoint(x: 512, y: area.maxY), CGPoint(x: 512, y: area.minY))
        context.saveGState()
        context.addPath(shape)
        context.clip()
        fade(shape, [(0, color(0x363C44)), (1, color(0x0F1114))], from: top, to: bottom)
        body()
        if !isSmall {
            // The edge that catches the light from above.
            let edge = shape.copy(strokingWithWidth: 6, lineCap: .butt, lineJoin: .round, miterLimit: 1)
            fade(edge, [(0, color(0xFFFFFF, 0.3)), (0.4, color(0xFFFFFF, 0.05)), (1, color(0xFFFFFF, 0.04))], from: top, to: bottom)
        }
        context.restoreGState()
    }

    /// Lit from the port: brightest at its foot.
    func screen(_ rect: CGRect, _ radius: CGFloat) {
        fade(rounded(rect, radius), [(0, color(0xDCFFFB)), (0.22, color(0x7DF0E7)), (0.6, color(0x2BBDB4)), (1, color(0x117A75))],
             from: CGPoint(x: rect.midX, y: rect.minY), to: CGPoint(x: rect.midX, y: rect.maxY))
    }

    /// A phone: a dark body with a lit screen. When small, the body is one dark line around it.
    func phone(_ rect: CGRect, _ radius: CGFloat) {
        guard !isSmall else {
            fill(CGPath(rect: rect.insetBy(dx: -1 / context.ctm.a, dy: 0), transform: nil), color(0x15181B))
            return screen(rect, radius)
        }
        glow(80, color(0x32D8CD, 0.45)) { fill(rounded(rect, radius), color(0x07090B)) }
        fill(rounded(rect, radius), color(0x4A525B))
        fill(rounded(rect.insetBy(dx: 5, dy: 5), radius - 5), color(0x07090B))
        screen(rect.insetBy(dx: 18, dy: 18), radius - 18)
        fill(CGPath(ellipseIn: CGRect(x: rect.midX - 11, y: rect.maxY - 58, width: 22, height: 22), transform: nil), color(0x07090B))
    }

    // MARK: Variants

    /// From the front, as in the app: a phone down in its port, which is lit from end to end.
    func stand() {
        let port = isSmall ? box(192, 192, 640, 128) : box(262, 214, 500, 74)
        if !isSmall { light(at: CGPoint(x: 512, y: port.midY), 480, 330, 0.5) }
        phone(isSmall ? box(320, 256, 384, 576) : box(358, 230, 308, 590), 58)
        if isSmall {
            // One dark line keeps the two lights apart.
            fill(CGPath(rect: CGRect(x: port.minX, y: port.maxY, width: port.width, height: 1 / context.ctm.a), transform: nil), color(0x1A1D21))
        }
        glow(70, color(0x32D8CD, 0.9)) { fill(capsule(port), color(0x32D8CD)) }
        if !isSmall { fade(capsule(port), [(0, color(0x9DF7EF)), (0.5, color(0x32D8CD)), (1, color(0x22B8AE))], from: CGPoint(x: 512, y: port.maxY), to: CGPoint(x: 512, y: port.minY)) }
    }

    /// The mark itself, large: the outline of the port, and a screen that breaks through it.
    func ring() {
        let line: CGFloat = isSmall ? 64 : 58
        let port = (isSmall ? box(192, 192, 640, 384) : box(206, 236, 612, 340)).insetBy(dx: line / 2, dy: line / 2)
        let phone = isSmall ? box(384, 384, 256, 448) : box(396, 346, 232, 466), gap: CGFloat = isSmall ? 1 / context.ctm.a : 40
        if !isSmall { light(at: CGPoint(x: 512, y: 390), 480, 360, 0.35) }
        glow(60, color(0x32D8CD, 0.7)) {
            context.addPath(capsule(port))
            context.setStrokeColor(color(0x32D8CD))
            context.setLineWidth(line)
            context.strokePath()
        }
        fill(rounded(phone.insetBy(dx: -gap, dy: -gap), 44 + gap), color(0x1D2125))
        screen(phone, 44)
    }

    /// From a little above: a slot in the floor with light in it. Its back rim is behind the phone,
    /// its front rim before it.
    func slot() {
        let slot = isSmall ? box(128, 192, 768, 256) : box(186, 206, 652, 184), rim: CGFloat = isSmall ? 64 : 26
        let hole = slot.insetBy(dx: rim, dy: rim)
        if !isSmall { light(at: CGPoint(x: 512, y: slot.midY), 560, 250, 0.75) }
        glow(60, color(0x32D8CD, 0.9)) { fill(capsule(slot), color(0x32D8CD)) }
        fade(capsule(hole), [(0, color(0x062422)), (1, color(0x1FA79E))], from: CGPoint(x: 512, y: hole.maxY), to: CGPoint(x: 512, y: hole.minY))
        // What is in front of the hole's upper half, or in the hole.
        let seen = CGMutablePath()
        seen.addRect(CGRect(x: 0, y: hole.midY, width: 1024, height: 1024))
        context.saveGState()
        context.addPath(seen.union(capsule(hole)))
        context.clip()
        phone(isSmall ? box(320, 64, 384, 768) : box(354, 130, 316, 692), 60)
        context.restoreGState()
    }
}

func png(_ image: CGImage) -> Data { NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])! }

let arguments = Array(CommandLine.arguments.dropFirst()), variant = arguments.first ?? "slot"
if arguments.count == 3, let side = Int(arguments[1]) {
    try png(Icon.draw(variant, side)).write(to: URL(fileURLWithPath: arguments[2]))
    exit(0)
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appendingPathComponent("Gawport.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(Icon.draw(variant, size)).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(Icon.draw(variant, size * 2)).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"),
                           arguments: ["-c", "icns", set.path, "-o", root.appendingPathComponent("Resources/Gawport.icns").path])
tool.waitUntilExit()
try? FileManager.default.removeItem(at: set)
guard tool.terminationStatus == 0 else { exit(1) }

let site = root.appendingPathComponent("site/img")
for side in [64, 180] { try png(Icon.draw(variant, side)).write(to: site.appendingPathComponent("icon-\(side).png")) }
