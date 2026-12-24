import AppKit
import GawportCore
import SwiftUI

/// What a new device looks like once it is there, for the first run: Gawport's home screen, with apps that
/// could be any, because the icons of the real ones are Google's.
@MainActor
enum HomeScreen {
    private static var drawn: (key: String, image: NSImage)?

    /// With this many pixels on its long side. Only the latest one is kept: the clock goes on.
    static func image(for panel: CGSize, side: CGFloat = 960, now: Date = Date(), locale: Locale = .current) -> NSImage {
        let (time, date) = (clock(now, locale), day(now, locale)), key = "\(panel) \(side) \(time) \(date)"
        if let drawn, drawn.key == key { return drawn.image }
        let wallpaper = ScreenPicture.wallpaper(for: panel, side: side), size = wallpaper.size
        let image = NSImage(size: size, flipped: true) { area in
            // Android shows it a tenth larger, from the middle.
            wallpaper.draw(in: area.insetBy(dx: -area.width / 20, dy: -area.height / 20), from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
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
        formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        return formatter.string(from: now)
    }

    /// In the proportions of `tools/gawport-home`, where a phone 720 pixels wide has two of them to a point.
    private static func draw(_ time: String, _ date: String, in size: CGSize) {
        let unit = min(size.width, size.height) / 720, isWide = size.width > size.height
        // Wide and low, as a phone on its side. A tablet has room for the dock at the bottom.
        let isLow = size.width > size.height * 1.7, light = size.height * 0.24
        func write(_ text: String, _ font: NSFont, _ place: (CGSize) -> CGPoint) {
            let text = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
            text.draw(at: place(text.size()))
        }
        write(time, .systemFont(ofSize: 27 * unit, weight: .medium)) { _ in CGPoint(x: 34 * unit, y: 8 * unit) }
        NSColor.white.setFill()
        let battery = CGRect(x: size.width - 84 * unit, y: 12 * unit, width: 48 * unit, height: 24 * unit)
        NSBezierPath(roundedRect: battery, xRadius: 8 * unit, yRadius: 8 * unit).fill()

        // The time stands on the light, as a device does on its port.
        let large = min(size.width * (isWide ? 0.28 : 0.44) * 0.36, (light - 48 * unit) * 0.62), face = NSFont.systemFont(ofSize: large, weight: .medium, width: .expanded)
        write(time, face) { CGPoint(x: (size.width - $0.width) / 2, y: light - large * 0.36 - face.ascender) }
        write(date, .systemFont(ofSize: 32 * unit)) { CGPoint(x: (size.width - $0.width) / 2, y: light + (isLow ? 24 : 44) * unit) }

        let side = 120 * unit, padding = (isLow ? 20 : 24) * unit, step = (isLow ? 136 : isWide ? 168 : 164) * unit, long = 3 * step + side + 2 * padding, short = side + 2 * padding
        let tray = isLow ? CGRect(x: size.width - 32 * unit - short, y: (size.height - long) / 2, width: short, height: long)
            : CGRect(x: (size.width - long) / 2, y: size.height - 72 * unit - short, width: long, height: short)
        fill(tray, side * 14 / 60 + padding, NSColor(white: 1, alpha: 0.08))
        for i in 0..<4 {
            let along = padding + step * CGFloat(i)
            app(i, in: CGRect(x: tray.minX + (isLow ? padding : along), y: tray.minY + (isLow ? along : padding), width: side, height: side))
        }
        NSColor(white: 1, alpha: 0.9).setFill()
        let gesture = CGRect(x: size.width / 2 - 108 * unit, y: size.height - 28 * unit, width: 216 * unit, height: 8 * unit)
        NSBezierPath(roundedRect: gesture, xRadius: 4 * unit, yRadius: 4 * unit).fill()
    }

    private static func fill(_ area: CGRect, _ radius: CGFloat, _ color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.addPath(Path(roundedRect: area, cornerRadius: radius, style: .continuous).cgPath)
        context.setFillColor(color.cgColor)
        context.fillPath()
    }

    private static let ink = NSColor(srgbRed: 0.16, green: 0.3, blue: 0.31, alpha: 1)

    /// An app that could be any: a white tile with a simple shape.
    private static func app(_ number: Int, in place: CGRect) {
        fill(place, place.width * 14 / 60, NSColor(white: 1, alpha: 0.94))
        func part(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> NSBezierPath {
            let side = place.width
            return NSBezierPath(roundedRect: CGRect(x: place.minX + x * side, y: place.minY + y * side, width: width * side, height: height * side), xRadius: radius * side, yRadius: radius * side)
        }
        let shapes: [NSBezierPath]
        switch number {
        case 0: shapes = [part(0.3, 0.3, 0.4, 0.4, 0.2)]
        case 1: shapes = [part(0.27, 0.33, 0.46, 0.34, 0.07)]
        case 2: shapes = [(0.29, 0.29), (0.53, 0.29), (0.29, 0.53), (0.53, 0.53)].map { part($0.0, $0.1, 0.18, 0.18, 0.05) }
        default: shapes = [0.32, 0.46, 0.6].map { part(0.28, $0, 0.44, 0.08, 0.04) }
        }
        ink.setFill()
        shapes.forEach { $0.fill() }
    }
}
