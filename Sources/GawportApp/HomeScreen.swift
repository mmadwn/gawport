import AppKit
import GawportCore

/// What a new device looks like once it is there: a plain home screen over our wallpaper, for the first
/// run. It says "Android" by its clock, its date and its places, and has nothing of Google's on it.
@MainActor
enum HomeScreen {
    private static var drawn: (key: String, image: NSImage)?

    /// With this many pixels on its long side. Only the latest one is kept: the clock goes on.
    static func image(for panel: CGSize, side: CGFloat = 960, now: Date = Date(), locale: Locale = .current) -> NSImage {
        let (time, date) = (clock(now, locale), day(now, locale)), key = "\(panel) \(side) \(time) \(date)"
        if let drawn, drawn.key == key { return drawn.image }
        let wallpaper = ScreenPicture.wallpaper(for: panel, side: side), size = wallpaper.size
        let image = NSImage(size: size, flipped: true) { area in
            wallpaper.draw(in: area, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            draw(time, date, in: size)
            return true
        }
        drawn = (key, image)
        return image
    }

    /// As Android writes it: without AM or PM.
    static func clock(_ now: Date, _ locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        let format = DateFormatter.dateFormat(fromTemplate: "jmm", options: 0, locale: locale) ?? "H:mm"
        formatter.dateFormat = format.filter { !"abB".contains($0) }.trimmingCharacters(in: .whitespaces)
        return formatter.string(from: now)
    }

    static func day(_ now: Date, _ locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return formatter.string(from: now)
    }

    /// In the proportions of Android's own launcher, on a phone 720 pixels wide.
    private static func draw(_ time: String, _ date: String, in size: CGSize) {
        let unit = min(size.width, size.height) / 720, isWide = size.width > size.height
        func write(_ text: String, _ points: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: points * unit, weight: .medium), .foregroundColor: NSColor.white])
                .draw(at: CGPoint(x: x * unit, y: y * unit))
        }
        write(time, 27, 34, 8)
        write(date, 30, 60, 132)
        NSColor.white.setFill()
        let battery = CGRect(x: size.width - 84 * unit, y: 12 * unit, width: 48 * unit, height: 24 * unit)
        NSBezierPath(roundedRect: battery, xRadius: 8 * unit, yRadius: 8 * unit).fill()

        let columns = isWide ? 6 : 4, rows = isWide ? 1 : 2, side = 116 * unit, margin = (isWide ? 120 : 47) * unit
        let step = (size.width - 2 * margin - side) / CGFloat(columns - 1), pill = CGRect(x: margin, y: size.height - 220 * unit, width: size.width - 2 * margin, height: 100 * unit)
        for i in 0..<columns * rows {
            let row = CGFloat(i / columns), top = pill.minY - (isWide ? 170 : 160 + 212 * (1 - row)) * unit
            app(i, in: CGRect(x: margin + step * CGFloat(i % columns), y: top, width: side, height: side))
        }
        NSColor(white: 1, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        ink.setStroke()
        let lens = NSBezierPath(ovalIn: CGRect(x: pill.minX + 38 * unit, y: pill.minY + 32 * unit, width: 28 * unit, height: 28 * unit))
        lens.move(to: CGPoint(x: pill.minX + 62 * unit, y: pill.minY + 56 * unit))
        lens.line(to: CGPoint(x: pill.minX + 74 * unit, y: pill.minY + 68 * unit))
        (lens.lineWidth, lens.lineCapStyle) = (5 * unit, .round)
        lens.stroke()
        NSColor(white: 1, alpha: 0.9).setFill()
        let gesture = CGRect(x: size.width / 2 - 108 * unit, y: size.height - 28 * unit, width: 216 * unit, height: 8 * unit)
        NSBezierPath(roundedRect: gesture, xRadius: 4 * unit, yRadius: 4 * unit).fill()
    }

    private static let ink = NSColor(srgbRed: 0.16, green: 0.3, blue: 0.31, alpha: 1)

    /// An app that could be any: a white disc with a simple shape.
    private static func app(_ number: Int, in place: CGRect) {
        NSColor(white: 1, alpha: 0.94).setFill()
        NSBezierPath(ovalIn: place).fill()
        func part(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> NSBezierPath {
            let side = place.width
            return NSBezierPath(roundedRect: CGRect(x: place.minX + x * side, y: place.minY + y * side, width: width * side, height: height * side), xRadius: radius * side, yRadius: radius * side)
        }
        let shapes: [NSBezierPath]
        switch number % 8 {
        case 0: shapes = [part(0.3, 0.3, 0.4, 0.4, 0.2)]
        case 1: shapes = [part(0.27, 0.33, 0.46, 0.34, 0.07)]
        case 2: shapes = [(0.29, 0.29), (0.53, 0.29), (0.29, 0.53), (0.53, 0.53)].map { part($0.0, $0.1, 0.18, 0.18, 0.05) }
        case 3: shapes = [part(0.3, 0.5, 0.1, 0.2, 0.04), part(0.45, 0.4, 0.1, 0.3, 0.04), part(0.6, 0.3, 0.1, 0.4, 0.04)]
        case 4: shapes = [part(0.36, 0.26, 0.28, 0.48, 0.08)]
        case 5: shapes = [0.32, 0.46, 0.6].map { part(0.28, $0, 0.44, 0.08, 0.04) }
        case 6: shapes = [part(0.28, 0.28, 0.44, 0.44, 0.1)]
        default: shapes = [part(0.28, 0.42, 0.44, 0.16, 0.08), part(0.42, 0.28, 0.16, 0.44, 0.08)]
        }
        ink.setFill()
        shapes.forEach { $0.fill() }
    }
}
