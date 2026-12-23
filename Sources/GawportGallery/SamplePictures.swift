import AppKit
@testable import GawportApp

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

    /// Our wallpaper as DECISIONS.md words it, until the real one is drawn by the app itself.
    private static func homeScreen(_ size: CGSize) -> NSImage {
        draw(size) { context in
            let short = min(size.width, size.height), unit = short / 720, slot = size.height * 0.4
            NSGradient(colors: [color(0x0E2A2D), color(0x14494A), color(0x0A1A1D), color(0x090F12)], atLocations: [0, 0.38, 0.62, 1], colorSpace: .sRGB)!
                .draw(in: CGRect(origin: .zero, size: size), angle: 90)
            let glow = [color(0x32D8CD, 0.45).cgColor, color(0x32D8CD, 0).cgColor] as CFArray
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: 0, width: size.width, height: slot))
            context.translateBy(x: size.width / 2, y: slot)
            context.scaleBy(x: size.width / 900 / unit, y: 1)
            context.drawRadialGradient(CGGradient(colorsSpace: nil, colors: glow, locations: nil)!, startCenter: .zero, startRadius: 0,
                                       endCenter: .zero, endRadius: 560 * unit, options: [])
            context.restoreGState()
            context.setShadow(offset: .zero, blur: 60 * unit, color: color(0x32D8CD).cgColor)
            color(0x9FF3EC).setFill()
            NSBezierPath(roundedRect: CGRect(x: -80 * unit, y: slot - 13 * unit, width: size.width + 160 * unit, height: 26 * unit), xRadius: 13 * unit, yRadius: 13 * unit).fill()
            context.setShadow(offset: .zero, blur: 0, color: nil)

            write("10:24", 26 * unit, at: CGPoint(x: 40 * unit, y: 20 * unit))
            write("Thu, Dec 24", 28 * unit, at: CGPoint(x: 44 * unit, y: 130 * unit), 0.9)
            let names = ["Notes", "Maps", "Music", "Chess", "Phone", "Mail", "Camera", "Racing"], tints = [0xF2C14E, 0x5FB0E8, 0xE86A92, 0xEDEFF2, 0x62C98B, 0x8C9BF0, 0xB9C2CC, 0xE4704F]
            let columns = size.width > size.height ? 8 : 4, step = size.width / CGFloat(columns), side = 104 * unit
            for (i, name) in names.enumerated() {
                let x = step * (CGFloat(i % columns) + 0.5), y = size.height - (columns == 8 ? 210 : 430 - 190 * CGFloat(i / 4)) * unit
                color(tints[i]).setFill()
                NSBezierPath(ovalIn: CGRect(x: x - side / 2, y: y, width: side, height: side)).fill()
                color(0x0B1417, 0.75).setFill()
                NSBezierPath(roundedRect: CGRect(x: x - side * 0.2, y: y + side * (i % 2 == 0 ? 0.28 : 0.36), width: side * 0.4, height: side * (i % 2 == 0 ? 0.44 : 0.28)),
                             xRadius: side * 0.08, yRadius: side * 0.08).fill()
                write(name, 22 * unit, at: CGPoint(x: x, y: y + side + 8 * unit), centred: true)
            }
        }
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
