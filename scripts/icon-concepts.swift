// Draws concepts for a new app icon, to choose from: swift -O scripts/icon-concepts.swift <folder>
// Writes A.png to D.png with 1024 pixels, and a sheet that compares them. The shipped icon still comes from
// make-icon.swift. Once a concept is chosen it moves there, and this file goes.
import CoreImage.CIFilterBuiltins
import SwiftUI

// MARK: Tools

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let teal = 0x32D8CD, glint = 0xD8FFFA, black = 0x07090B

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func bitmap(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: x, y: y, width: width, height: height) }

/// The corner of macOS, not a circle's.
func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath { Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath }
func capsule(_ rect: CGRect) -> CGPath { CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil) }

/// A line of `width` along the inside of a rounded rectangle, but not in `gap`.
func openFrame(_ rect: CGRect, _ radius: CGFloat, _ width: CGFloat, gap: CGRect, isRound: Bool) -> CGPath {
    rounded(rect.insetBy(dx: width / 2, dy: width / 2), radius - width / 2).lineSubtracting(CGPath(rect: gap, transform: nil))
        .copy(strokingWithWidth: width, lineCap: isRound ? .round : .butt, lineJoin: .round, miterLimit: 1).normalized()
}

/// Draws on Apple's grid of 1024 points, origin at the bottom left.
struct Icon {
    let context: CGContext
    let side: Int
    /// Below 40 pixels all edges lie on pixels, and there is no glow: it is dirt there.
    var isSmall: Bool { side < 40 }

    init(_ side: Int) {
        self.side = side
        context = bitmap(side, side)
        context.scaleBy(x: CGFloat(side) / 1024, y: CGFloat(side) / 1024)
    }

    func within(_ path: CGPath, _ body: () -> Void) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        body()
        context.restoreGState()
    }

    func fill(_ path: CGPath, _ color: CGColor) {
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath()
    }

    /// From the top of a shape to its foot.
    func fade(_ path: CGPath, _ colors: [CGColor], at places: [CGFloat]? = nil) {
        let area = path.boundingBoxOfPath
        within(path) {
            context.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: places)!,
                                       start: CGPoint(x: 0, y: area.maxY), end: CGPoint(x: 0, y: area.minY), options: [])
        }
    }

    /// Light around a point, falling off softly.
    func light(_ hex: Int, _ alpha: CGFloat, at center: CGPoint, _ width: CGFloat, _ height: CGFloat) {
        let steps = stride(from: CGFloat(0), through: 1, by: 0.1)
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: 1, y: height / width)
        context.drawRadialGradient(CGGradient(colorsSpace: space, colors: steps.map { color(hex, alpha * pow(1 - $0, 2)) } as CFArray, locations: Array(steps))!,
                                   startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: width, options: [])
        context.restoreGState()
    }

    /// A shadow or a glow under a shape. Shadows count in pixels, whatever the scale.
    func halo(_ path: CGPath, _ color: CGColor, blur: CGFloat, down: CGFloat = 0) {
        guard !isSmall else { return }
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -down * context.ctm.a), blur: blur * context.ctm.a, color: color)
        fill(path, color.copy(alpha: 1)!)
        context.restoreGState()
    }

    /// The edge that catches the light from above.
    func edge(_ path: CGPath, _ width: CGFloat, _ strength: [CGFloat]) {
        within(path) { fade(path.copy(strokingWithWidth: 2 * width, lineCap: .butt, lineJoin: .round, miterLimit: 1), strength.map { color(0xFFFFFF, $0) }, at: [0, 0.4, 1]) }
    }

    /// Graphite, 824 points with 100 around them.
    func plate(top: Int = 0x363C44, bottom: Int = 0x0F1114, _ body: () -> Void) {
        let area = side < 20 ? box(64, 64, 896, 896) : isSmall ? box(96, 96, 832, 832) : box(100, 100, 824, 824), shape = rounded(area, 186)
        within(shape) {
            fade(shape, [color(top), color(bottom)])
            body()
            // At least one pixel, and to the foot: without it the plate is lost on a dark desktop.
            edge(shape, max(3, 1024 / CGFloat(side)), isSmall ? [0.18, 0.1, 0.12] : [0.3, 0.1, 0.12])
        }
    }

    /// The lit slot, brightest in its middle.
    func slot(_ rect: CGRect, core: Int = 0xA8F7F0, blur: CGFloat = 60) {
        halo(capsule(rect), color(teal, 0.85), blur: blur)
        fill(capsule(rect), color(teal))
        within(capsule(rect)) { light(core, 1, at: CGPoint(x: rect.midX, y: rect.midY), rect.width * 0.75, rect.width * 0.75) }
    }

    /// Pale metal, lit from above.
    func metal(_ path: CGPath) {
        halo(path, color(black, 0.55), blur: 36, down: 14)
        fade(path, [color(0xE6EAEE), color(0xC2C8D0), color(0x949CA5)])
        if !isSmall { edge(path, 3, [0.7, 0.12, 0.1]) }
    }

    /// What a lit slot throws on the wall below it, and a little above: every point gets as much as it sees of
    /// the slot. A grain of half a step hides the bands of a slow gradient.
    func spill(_ slot: CGRect, down: Double, up: Double, reach: Double, isBlack: Bool = false) {
        var grain: UInt64 = 1, pixels = [UInt8](repeating: 0, count: side * side * 4)
        let scale = 1024 / Double(side), from = slot.minX + slot.height / 2, to = slot.maxX - slot.height / 2
        for row in 0..<side {
            for column in 0..<side {
                let x = (Double(column) + 0.5) * scale, y = 1024 - (Double(row) + 0.5) * scale, away = abs(y - slot.midY) + 6
                let seen = (atan((to - x) / away) - atan((from - x) / away)) / .pi, strength = seen * exp(-away / reach) * (y < slot.midY ? down : up)
                grain = grain &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let alpha = min(max(strength * 255 + Double(grain >> 33) / Double(1 << 31) - 0.5, 0), 255), white = 0.4 * strength * strength
                let place = (row * side + column) * 4
                for (channel, part) in [0.196 + white, 0.847 + white / 4, 0.804 + white / 4].enumerated() { pixels[place + channel] = isBlack ? 0 : UInt8(alpha * part) }
                pixels[place + 3] = UInt8(alpha)
            }
        }
        context.draw(CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                             bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: CGDataProvider(data: Data(pixels) as CFData)!,
                             decode: nil, shouldInterpolate: false, intent: .defaultIntent)!, in: box(0, 0, 1024, 1024))
    }
}

// MARK: The concepts

enum Concept: String, CaseIterable {
    /// A device, open on the right: a G, and its crossbar is the lit slot.
    case A
    /// A device from the front, with the slot as on our wallpaper.
    case B
    /// The slot alone, and its light.
    case C
    /// The Mac's screen with a lit device in its corner: also a G.
    case D

    /// In the language of the one who chooses.
    var name: String {
        switch self {
        case .A: "Gawai berbentuk G"
        case .B: "Layar menyala"
        case .C: "Celah bercahaya"
        case .D: "Gawai di layar Mac"
        }
    }

    func image(_ side: Int) -> CGImage {
        let icon = Icon(side)
        draw(on: icon)
        return icon.context.makeImage()!
    }

    /// The mark without its plate, all black.
    func silhouette(_ side: Int) -> CGImage {
        let icon = Icon(side)
        if self == .C { icon.spill(Self.wide(side), down: 1, up: 0.12, reach: 330, isBlack: true) }
        icon.fill(shape(side), color(0))
        return icon.context.makeImage()!
    }

    func draw(on icon: Icon) {
        switch self {
        case .A: letter(icon)
        case .B: icon.plate { screen(icon) }
        case .C: slot(icon)
        case .D: icon.plate { corner(icon) }
        }
    }

    private func shape(_ side: Int) -> CGPath {
        switch self {
        case .A: Self.frame(side).union(capsule(Self.bar(side)))
        case .B: rounded(Self.body(side), Self.body(side).width * 0.075).subtracting(capsule(Self.line(side)))
        case .C: capsule(Self.wide(side))
        case .D: Self.display(side).union(Self.device(side))
        }
    }

    // A

    private static func outline(_ side: Int) -> CGRect { side < 20 ? box(192, 192, 640, 576) : side < 40 ? box(192, 288, 640, 448) : box(192, 280, 640, 464) }
    private static func bar(_ side: Int) -> CGRect { side < 20 ? box(448, 384, 384, 128) : side < 40 ? box(480, 448, 352, 64) : box(470, 446, 362, 72) }
    private static func frame(_ side: Int) -> CGPath {
        let low = bar(side).midY, high: CGFloat = side < 20 ? 640 : side < 40 ? 608 : 624
        return openFrame(outline(side), 124, side < 40 ? 64 : 72, gap: box(700, low, 300, high - low), isRound: side >= 40)
    }

    private func letter(_ icon: Icon) {
        icon.plate {
            let outline = Self.outline(icon.side), bar = Self.bar(icon.side), frame = Self.frame(icon.side), end = CGPoint(x: bar.midX, y: bar.midY)
            // The screen is as dark as our wallpaper, but not at the opening: there the light gets out.
            icon.within(rounded(outline.insetBy(dx: 30, dy: 30), 94)) {
                icon.context.drawLinearGradient(CGGradient(colorsSpace: space, colors: [color(0x061718), color(0x061718, 0)] as CFArray, locations: nil)!,
                                                start: CGPoint(x: 480, y: 0), end: CGPoint(x: 790, y: 0), options: .drawsBeforeStartLocation)
            }
            icon.light(teal, 0.5, at: end, 400, 260)
            icon.metal(frame)
            // The slot turns down into the metal, and its colour runs out there.
            let turn = CGPath(rect: box(bar.maxX - 100, 0, 100, bar.midY), transform: nil), lit = capsule(bar).union(frame.intersection(turn))
            icon.halo(capsule(bar), color(teal, 0.85), blur: 60)
            icon.within(lit) {
                icon.context.drawLinearGradient(CGGradient(colorsSpace: space, colors: [color(teal), color(teal, 0.4), color(teal, 0)] as CFArray, locations: [0, 0.5, 1])!,
                                                start: CGPoint(x: 0, y: bar.minY), end: CGPoint(x: 0, y: outline.minY + 100), options: .drawsBeforeStartLocation)
                icon.light(0xB8FAF4, 1, at: CGPoint(x: bar.minX + 150, y: bar.midY), 230, 230)
            }
        }
    }

    // B

    private static func body(_ side: Int) -> CGRect { side < 20 ? box(256, 128, 512, 768) : side < 40 ? box(256, 160, 512, 704) : box(262, 162, 500, 700) }
    private static func line(_ side: Int) -> CGRect { side < 40 ? box(384, 640, 256, 64) : box(376, 650, 272, 34) }

    private func screen(_ icon: Icon) {
        let body = Self.body(icon.side), line = Self.line(icon.side), radius = body.width * 0.075
        let rim: CGFloat = icon.side < 20 ? 64 : icon.isSmall ? 32 : 6, edge: CGFloat = icon.isSmall ? rim : 23
        icon.halo(rounded(body, radius), color(0, 0.6), blur: 60, down: 20)
        icon.fade(rounded(body, radius), icon.isSmall ? [color(0x737981), color(0x4A525B)] : [color(0xA0A8B0), color(0x4A525B), color(0x4A525B)])
        icon.fill(rounded(body.insetBy(dx: rim, dy: rim), radius - rim), color(black))
        let glass = rounded(body.insetBy(dx: edge, dy: edge), radius - edge)
        icon.fade(glass, [color(0x12494A), color(0x0F4142), color(0x082223)])
        icon.within(glass) {
            icon.light(teal, 0.75, at: CGPoint(x: line.midX, y: line.midY + 10), 300, 270)
            icon.slot(line, blur: 50)
        }
    }

    // C

    private static func wide(_ side: Int) -> CGRect { side < 20 ? box(192, 576, 640, 64) : side < 40 ? box(192, 608, 640, 64) : box(190, 620, 644, 56) }

    private func slot(_ icon: Icon) {
        icon.plate(top: 0x22282E, bottom: 0x0C0E10) {
            let slot = Self.wide(icon.side)
            icon.spill(slot, down: 1, up: 0.12, reach: 330)
            icon.slot(slot, core: glint)
        }
    }

    // D

    private static func corner(_ side: Int) -> CGRect { side < 20 ? box(512, 256, 320, 192) : side < 40 ? box(480, 256, 352, 224) : box(456, 262, 376, 236) }
    private static let radius: CGFloat = 36
    private static func device(_ side: Int) -> CGPath { rounded(corner(side), radius) }
    private static func display(_ side: Int) -> CGPath {
        let device = corner(side), isSmall = side < 40
        // Room around the device, and more above it, or the G would close.
        let room: CGFloat = side < 20 ? 64 : isSmall ? 32 : 68, above: CGFloat = isSmall ? 128 : 114
        return openFrame(isSmall ? box(192, 256, 640, 512) : box(192, 262, 640, 500), 124, isSmall ? 64 : 68,
                         gap: box(device.minX - room, 0, 900, device.maxY + above), isRound: !isSmall)
    }

    private func corner(_ icon: Icon) {
        let device = Self.device(icon.side), area = Self.corner(icon.side), radius = Self.radius
        icon.metal(Self.display(icon.side))
        icon.halo(device, color(teal, 0.6), blur: 70)
        icon.fade(device, [color(0xA0A8B0), color(0x4A525B)])
        icon.fill(rounded(area.insetBy(dx: 5, dy: 5), radius - 5), color(black))
        // Small, the body is lost on the plate, and the screen is all there is.
        let body: CGFloat = icon.isSmall ? 0 : 20, screen = rounded(area.insetBy(dx: body, dy: body), radius - body)
        icon.fade(screen, [color(0x58E4DA), color(0x1FA89F)])
        icon.within(screen) { icon.light(glint, 0.9, at: CGPoint(x: area.midX, y: area.maxY), area.width * 0.8, area.height) }
    }
}

// MARK: The sheet

/// All concepts side by side: large and at their real sizes on light and dark, in a Dock beside plain squares,
/// and as silhouettes, which show what somebody might take them for.
struct Sheet {
    static let column: CGFloat = 640, height: CGFloat = 2480
    let context = bitmap(Int(column) * Concept.allCases.count, Int(height))

    func draw() -> CGImage {
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        fill(box(0, 0, CGFloat(context.width), Self.height), color(0xFFFFFF))
        for (index, concept) in Concept.allCases.enumerated() {
            let left = CGFloat(index) * Self.column
            text("\(concept.rawValue)  \(concept.name)", left + 40, 34, 40, 0x121417)
            sizes(concept, left, 120, ground: 0xF3F1EC, ink: 0x6B675E)
            sizes(concept, left, 850, ground: 0x1B1D20, ink: 0x9AA0A8)
            dock(concept, left, 1580, ground: [0xDCE6EA, 0xB9C9D0], bar: color(0xFFFFFF, 0.55), squares: [0xC9CDD2, 0xE4E6E9, 0xAEB4BB, 0xD6D9DD])
            dock(concept, left, 1790, ground: [0x2A3338, 0x15191C], bar: color(0xFFFFFF, 0.12), squares: [0x565C63, 0x767C84, 0x454A50, 0x666C74])
            silhouettes(concept, left, 2030)
        }
        return context.makeImage()!
    }

    /// `top` counts from the top of the sheet, as it is read.
    func area(_ left: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect { box(left, Self.height - top - height, width, height) }

    func fill(_ rect: CGRect, _ color: CGColor) {
        context.setFillColor(color)
        context.fill(rect)
    }

    func text(_ words: String, _ left: CGFloat, _ top: CGFloat, _ size: CGFloat, _ ink: Int) {
        NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor(cgColor: color(ink))!])
            .draw(at: CGPoint(x: left, y: Self.height - top - size * 1.2))
    }

    /// One pixel stays one pixel, or becomes a square of them.
    func place(_ image: CGImage, _ left: CGFloat, _ top: CGFloat, _ side: CGFloat) {
        context.interpolationQuality = side > CGFloat(image.width) ? .none : .high
        context.draw(image, in: area(left, top, side, side))
    }

    func sizes(_ concept: Concept, _ left: CGFloat, _ top: CGFloat, ground: Int, ink: Int) {
        fill(area(left, top, Self.column, 730), color(ground))
        place(concept.image(512), left + 64, top + 10, 512)
        var x = left + 40
        for side in [128, 64, 32, 16] {
            place(concept.image(side), x, top + 540 + (128 - CGFloat(side)) / 2, CGFloat(side))
            text("\(side)", x, top + 686, 16, ink)
            x += CGFloat(side) + 16
        }
        text("512", left + 40, top + 24, 16, ink)
        for (side, x) in [(32, left + 362), (16, left + 496)] {
            place(concept.image(side), x, top + 540, 128)
            text("\(side) px, \(128 / side)×", x, top + 686, 16, ink)
        }
    }

    func dock(_ concept: Concept, _ left: CGFloat, _ top: CGFloat, ground: [Int], bar: CGColor, squares: [Int]) {
        let wall = Icon(210)
        wall.fade(CGPath(rect: box(0, 0, 1024, 1024), transform: nil), ground.map { color($0) })
        context.draw(wall.context.makeImage()!, in: area(left, top, Self.column, 210))
        context.addPath(rounded(area(left + 40, top + 40, 560, 130), 36))
        context.setFillColor(bar)
        context.fillPath()
        for place in 0..<5 {
            let tile = area(left + 60 + CGFloat(place) * 104, top + 53, 104, 104)
            if place == 2 {
                context.interpolationQuality = .high
                context.draw(concept.image(208), in: tile)
            } else {
                context.addPath(rounded(tile.insetBy(dx: 10, dy: 10), 19))
                context.setFillColor(color(squares[place > 2 ? place - 1 : place]))
                context.fillPath()
            }
        }
    }

    func silhouettes(_ concept: Concept, _ left: CGFloat, _ top: CGFloat) {
        let large = concept.silhouette(512)
        let shown: [(String, CGImage, CGFloat, CGFloat)] = [
            ("hitam", large, 0, 0), ("kabur", large, 0, 26), ("terbalik", large, 180, 0), ("diputar ke kanan", large, -90, 0),
            ("32 px", concept.silhouette(32), 0, 0), ("16 px", concept.silhouette(16), 0, 0), ("terbalik, kabur", large, 180, 26), ("ke kiri, kabur", large, 90, 26),
        ]
        for (index, (name, image, angle, blur)) in shown.enumerated() {
            let place = CGPoint(x: left + 30 + CGFloat(index % 4) * 148, y: top + CGFloat(index / 4) * 220), tile = area(place.x, place.y, 140, 140)
            context.saveGState()
            context.clip(to: tile.insetBy(dx: -2, dy: -10))
            context.translateBy(x: tile.midX, y: tile.midY)
            context.rotate(by: angle * .pi / 180)
            context.interpolationQuality = image.width < 140 ? .none : .high
            context.draw(blurred(image, blur), in: box(-88, -88, 176, 176))
            context.restoreGState()
            text(name, place.x + 8, place.y + 160, 16, 0x6B675E)
        }
    }

    func blurred(_ image: CGImage, _ radius: CGFloat) -> CGImage {
        guard radius > 0 else { return image }
        let filter = CIFilter.gaussianBlur(), whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        filter.inputImage = CIImage(cgImage: image)
        filter.radius = Float(radius)
        return CIContext().createCGImage(filter.outputImage!, from: whole)!
    }
}

// MARK: Files

guard CommandLine.arguments.count == 2 else { fatalError("usage: swift -O scripts/icon-concepts.swift <folder>") }
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for (name, image) in Concept.allCases.map({ ($0.rawValue, $0.image(1024)) }) + [("perbandingan", Sheet().draw())] {
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("\(name).png"))
}
