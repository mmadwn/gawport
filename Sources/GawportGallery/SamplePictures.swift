import AppKit
import GawportCore

/// What Android would show, drawn here: no picture of Google's or of a game is in this repo.
extension Samples {
    static let home720 = homeScreen(CGSize(width: 720, height: 1600)), homeLandscape = homeScreen(CGSize(width: 1600, height: 720))
    static let homeTablet = homeScreen(CGSize(width: 2560, height: 1600)), game = gameScreen(CGSize(width: 1600, height: 720))

    /// Drawn with the origin at the top left, in the pixels of the panel.
    private static func draw(_ size: CGSize, _ body: (CGContext) -> Void) -> NSImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        body(context)
        NSGraphicsContext.restoreGraphicsState()
        return NSImage(cgImage: context.makeImage()!, size: size)
    }

    private static func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    private static func write(_ text: String, _ size: CGFloat, at point: CGPoint, centred: Bool = false, _ alpha: CGFloat = 1) {
        let line = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: alpha)])
        line.draw(at: CGPoint(x: point.x - (centred ? line.size().width / 2 : 0), y: point.y))
    }

    /// Fills its square, as the ones from the guest do. The same name has the same picture everywhere.
    static func icon(of app: GuestApp) -> Data { NSBitmapImageRep(cgImage: iconPicture(app.name)).representation(using: .png, properties: [:])! }

    private static func iconPicture(_ name: String) -> CGImage {
        let number = name.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) % 9973 }
        let hue = CGFloat(number % 12) / 12, isPale = number % 5 == 0, size = CGSize(width: 192, height: 192)
        let picture = draw(size) { _ in
            NSGradient(starting: NSColor(hue: hue, saturation: isPale ? 0.08 : 0.6, brightness: 0.95, alpha: 1),
                       ending: NSColor(hue: hue, saturation: isPale ? 0.14 : 0.75, brightness: isPale ? 0.88 : 0.7, alpha: 1))!.draw(in: CGRect(origin: .zero, size: size), angle: 90)
            (isPale ? NSColor(hue: hue, saturation: 0.7, brightness: 0.5, alpha: 1) : .white).setFill()
            let shapes: [NSBezierPath]
            switch number % 6 {
            case 0: shapes = [NSBezierPath(ovalIn: CGRect(x: 56, y: 56, width: 80, height: 80))]
            case 1: shapes = [48, 82, 116].map { NSBezierPath(roundedRect: CGRect(x: $0, y: 160 - $0 * 0.8, width: 24, height: $0 * 0.8 - 20), xRadius: 8, yRadius: 8) }
            case 2: shapes = [NSBezierPath(roundedRect: CGRect(x: 52, y: 64, width: 88, height: 64), xRadius: 18, yRadius: 18)]
            case 3: shapes = [(56, 56), (100, 56), (56, 100), (100, 100)].map { NSBezierPath(roundedRect: CGRect(x: $0.0, y: $0.1, width: 36, height: 36), xRadius: 9, yRadius: 9) }
            case 4:
                let diamond = NSBezierPath()
                [(96.0, 44.0), (148, 96), (96, 148), (44, 96)].forEach { diamond.isEmpty ? diamond.move(to: CGPoint(x: $0.0, y: $0.1)) : diamond.line(to: CGPoint(x: $0.0, y: $0.1)) }
                shapes = [diamond]
            default: shapes = [64, 90, 116].map { NSBezierPath(roundedRect: CGRect(x: 52, y: $0, width: 88, height: 14), xRadius: 7, yRadius: 7) }
            }
            shapes.forEach { $0.fill() }
        }
        return picture.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }

    /// Exactly where Android 16 has them at 320 dpi, which is close to the corners.
    private static func statusBar(_ size: CGSize) {
        write("10:24", 30, at: CGPoint(x: size.width > size.height ? 31 : 8, y: 4))
        color(0x1BCB4B).setFill()
        NSBezierPath(roundedRect: CGRect(x: size.width - 117, y: 11, width: 61, height: 26), xRadius: 8, yRadius: 8).fill()
        NSColor.white.setFill()
        for i in 0..<4 { NSBezierPath(roundedRect: CGRect(x: size.width - 164 + CGFloat(i) * 9, y: 30 - CGFloat(i) * 6, width: 6, height: 6 + CGFloat(i) * 6), xRadius: 2, yRadius: 2).fill() }
    }

    /// Our own wallpaper with a clock and the sample apps on it.
    private static func homeScreen(_ size: CGSize) -> NSImage {
        let wallpaper = NSImage(cgImage: Wallpaper.image(width: Int(size.width), height: Int(size.height)), size: size)
        return draw(size) { _ in
            let unit = min(size.width, size.height) / 720
            wallpaper.draw(in: CGRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            statusBar(size)
            write("Thu, Dec 24", 28 * unit, at: CGPoint(x: 44 * unit, y: 130 * unit), 0.9)
            let columns = size.width > size.height ? 8 : 4, step = size.width / CGFloat(columns), side = 104 * unit
            for (i, app) in apps.prefix(8).enumerated() {
                let x = step * (CGFloat(i % columns) + 0.5), y = size.height - (columns == 8 ? 210 : 430 - 190 * CGFloat(i / 4)) * unit
                let place = CGRect(x: x - side / 2, y: y, width: side, height: side)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(ovalIn: place).addClip()
                NSImage(cgImage: iconPicture(app.name), size: place.size).draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
                write(app.name, 22 * unit, at: CGPoint(x: x, y: y + side + 8 * unit), centred: true)
            }
            NSColor(white: 1, alpha: 0.9).setFill()
            NSBezierPath(roundedRect: CGRect(x: size.width / 2 - 108, y: size.height - 28, width: 216, height: 8), xRadius: 4, yRadius: 4).fill()
        }
    }

    /// An app with a white ground.
    static let page = draw(CGSize(width: 720, height: 1600)) { _ in
        NSColor.white.setFill()
        CGRect(x: 0, y: 0, width: 720, height: 1600).fill()
        NSColor(white: 0.9, alpha: 1).setFill()
        for y in stride(from: 160, to: 1500, by: 150) { NSBezierPath(roundedRect: CGRect(x: 40, y: y, width: 640, height: 110), xRadius: 24, yRadius: 24).fill() }
    }

    /// A racing game with buttons at its edges, bright where the controls lie.
    private static func gameScreen(_ size: CGSize) -> NSImage {
        draw(size) { _ in
            NSGradient(starting: color(0x3E9BD6), ending: color(0xBFE6F2))!.draw(in: CGRect(x: 0, y: 0, width: 1600, height: 380), angle: 90)
            color(0x6FAE5A).setFill()
            CGRect(x: 0, y: 360, width: 1600, height: 360).fill()
            color(0x4C8D77).setFill()
            for (x, r) in [(180.0, 150.0), (420, 110), (1180, 170), (1450, 120)] { NSBezierPath(ovalIn: CGRect(x: x - r, y: 370 - r * 0.7, width: 2 * r, height: r * 1.2)).fill() }
            color(0x6FAE5A).setFill()
            CGRect(x: 0, y: 372, width: 1600, height: 348).fill()
            let road = NSBezierPath()
            road.move(to: CGPoint(x: 760, y: 372)); road.line(to: CGPoint(x: 840, y: 372)); road.line(to: CGPoint(x: 1330, y: 720)); road.line(to: CGPoint(x: 270, y: 720))
            color(0xE9D7A6).setFill()
            road.fill()
            color(0xD6493E).setFill()
            NSBezierPath(roundedRect: CGRect(x: 700, y: 520, width: 200, height: 96), xRadius: 26, yRadius: 26).fill()
            color(0x23282E).setFill()
            for x in [676.0, 868] { NSBezierPath(roundedRect: CGRect(x: x, y: 556, width: 56, height: 80), xRadius: 14, yRadius: 14).fill() }
            NSColor(white: 1, alpha: 0.75).setStroke()
            for (x, y, r) in [(170.0, 540.0, 110.0), (1430, 560, 78), (1270, 620, 58), (1450, 380, 58)] {
                let ring = NSBezierPath(ovalIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                ring.lineWidth = 7
                NSColor(white: 0, alpha: 0.18).setFill()
                ring.fill()
                ring.stroke()
            }
            write("Lap 2 / 3", 40, at: CGPoint(x: 1370, y: 30))
            write("01:12.480", 40, at: CGPoint(x: 700, y: 30))
        }
    }
}
