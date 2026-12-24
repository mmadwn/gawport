import AppKit
import GawportCore
import SwiftUI

/// Gawport's home screen as `tools/gawport-home` draws it, for pictures of a device that is not there yet.
@MainActor
enum HomeScreen {
    /// Without an icon it is an app that could be any: those of the dock are Google's.
    struct App {
        var name = "", icon: NSImage?
    }

    private static var drawn: (key: String, image: NSImage)?

    /// With this many pixels on its long side. Only the latest one is kept: the clock goes on.
    static func image(for panel: CGSize, side: CGFloat = 960, now: Date = Date(), locale: Locale = .current, apps: [App] = [], dock: [App] = []) -> NSImage {
        let (time, date) = (clock(now, locale), day(now, locale)), key = "\(panel) \(side) \(time) \(date) \(apps.map(\.name)) \(dock.map(\.name))"
        if let drawn, drawn.key == key { return drawn.image }
        let wallpaper = ScreenPicture.wallpaper(for: panel, side: side), size = wallpaper.size
        let image = NSImage(size: size, flipped: true) { area in
            // Android shows it a tenth larger, from the middle.
            wallpaper.draw(in: area.insetBy(dx: -area.width / 20, dy: -area.height / 20), from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            Desk(size: size, dp: 2 * size.width / panel.width).draw(time, date, apps, dock.isEmpty ? Array(repeating: App(), count: 4) : dock)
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

    /// Where everything is, with the numbers of `Desk.java`. `dp` is Android's unit of length: two pixels on
    /// every screen that is offered in the first run.
    private struct Desk {
        let size: CGSize, dp: CGFloat
        var isTablet: Bool { min(size.width, size.height) >= 600 * dp }
        /// Wide and low, as a phone on its side.
        var isLow: Bool { size.width > size.height && size.height < 480 * dp }
        var icon: CGFloat { (isTablet ? 72 : 60) * dp }

        func draw(_ time: String, _ date: String, _ apps: [App], _ dock: [App]) {
            statusBar(time)
            // The time stands on the light, as a device does on its port.
            let light = size.height * 0.24, length = size.width * (size.width < size.height ? 0.44 : 0.28)
            let large = min(length * 0.36, (light - 24 * dp) * 0.62), face = NSFont.systemFont(ofSize: large, weight: .medium, width: .expanded)
            write(time, face, at: light - large * 0.36 - face.ascender)
            let day = NSFont.systemFont(ofSize: (isTablet ? 18 : 16) * dp), below = light + (isLow ? 12 : 22) * dp
            write(date, day, at: below)

            let margin = (isTablet ? 48 : 16) * dp, padding = (isLow ? 10 : 12) * dp, thick = icon + 2 * padding
            var room = size.width - 2 * margin, bottom = size.height - (isLow ? 24 : 36) * dp
            if isLow { room -= 2 * (thick + margin) }
            let columns = max(4, min(8, Int(room / (1.45 * icon)))), pitch = min(room / CGFloat(columns), 1.9 * icon)
            let step = isLow ? icon + 8 * dp : isTablet ? 1.4 * icon : pitch, long = CGFloat(dock.count - 1) * step + thick
            let tray = isLow ? CGRect(x: size.width - margin - thick, y: (size.height - long) / 2, width: thick, height: long)
                : CGRect(x: (size.width - long) / 2, y: bottom - thick, width: long, height: thick)
            fill(tray, icon * 14 / 60 + padding, NSColor(white: 1, alpha: 0.08))
            for (i, app) in dock.enumerated() {
                let along = padding + step * CGFloat(i)
                show(app, i, at: CGPoint(x: tray.minX + (isLow ? padding : along), y: tray.minY + (isLow ? along : padding)))
            }
            if !isLow { bottom -= thick + 8 * dp }

            var y = below + day.ascender - day.descender + (isLow ? 10 : 28) * dp
            let start = (size.width - CGFloat(min(apps.count, columns)) * pitch) / 2, isOneRow = apps.count <= columns
            for first in stride(from: 0, to: apps.count, by: columns) where y + icon < bottom {
                var row: CGFloat = 0
                for (i, app) in apps[first..<min(first + columns, apps.count)].enumerated() {
                    let x = (isOneRow ? start : (size.width - CGFloat(columns) * pitch) / 2) + pitch * CGFloat(i)
                    show(app, i, at: CGPoint(x: x + (pitch - icon) / 2, y: y + 4 * dp))
                    row = max(row, name(app.name, in: CGRect(x: x + dp, y: y + icon + 10 * dp, width: pitch - 2 * dp, height: 34 * dp)))
                }
                y += icon + row + (14 + (isLow ? 4 : 12)) * dp
            }
            NSColor(white: 1, alpha: 0.9).setFill()
            NSBezierPath(roundedRect: CGRect(x: size.width / 2 - 54 * dp, y: size.height - 14 * dp, width: 108 * dp, height: 4 * dp), xRadius: 2 * dp, yRadius: 2 * dp).fill()
        }

        /// Where Android 16 has it, which is close to the corners.
        private func statusBar(_ time: String) {
            NSAttributedString(string: time, attributes: [.font: NSFont.systemFont(ofSize: 14 * dp, weight: .medium), .foregroundColor: NSColor.white]).draw(at: CGPoint(x: 16 * dp, y: 3 * dp))
            NSColor(srgbRed: 0.106, green: 0.796, blue: 0.294, alpha: 1).setFill()
            NSBezierPath(roundedRect: CGRect(x: size.width - 58.5 * dp, y: 5.5 * dp, width: 30.5 * dp, height: 13 * dp), xRadius: 4 * dp, yRadius: 4 * dp).fill()
            NSColor.white.setFill()
            for i in 0..<4 {
                let i = CGFloat(i)
                NSBezierPath(roundedRect: CGRect(x: size.width - (82 - i * 4.5) * dp, y: (15 - i * 3) * dp, width: 3 * dp, height: (3 + i * 3) * dp), xRadius: dp, yRadius: dp).fill()
            }
        }

        /// In the middle.
        private func write(_ text: String, _ font: NSFont, at top: CGFloat) {
            let text = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
            text.draw(at: CGPoint(x: (size.width - text.size().width) / 2, y: top))
        }

        /// In two lines at most. Returns how high it is.
        private func name(_ text: String, in area: CGRect) -> CGFloat {
            let style = NSMutableParagraphStyle(), font = NSFont.systemFont(ofSize: (isTablet ? 14 : 12) * dp)
            style.alignment = .center
            let text = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white, .paragraphStyle: style])
            text.draw(with: area, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return min(text.boundingRect(with: area.size, options: .usesLineFragmentOrigin).height, area.height)
        }

        private func show(_ app: App, _ number: Int, at place: CGPoint) {
            let place = CGRect(x: place.x, y: place.y, width: icon, height: icon), corner = icon * 14 / 60
            guard let picture = app.icon else {
                fill(place, corner, NSColor(white: 1, alpha: 0.94))
                return HomeScreen.shape(number, in: place)
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.addPath(Path(roundedRect: place, cornerRadius: corner, style: .continuous).cgPath)
            NSGraphicsContext.current?.cgContext.clip()
            picture.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }

        private func fill(_ area: CGRect, _ radius: CGFloat, _ color: NSColor) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.addPath(Path(roundedRect: area, cornerRadius: radius, style: .continuous).cgPath)
            context.setFillColor(color.cgColor)
            context.fillPath()
        }
    }

    /// What is on the tile of an app that could be any.
    private nonisolated static func shape(_ number: Int, in place: CGRect) {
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
        NSColor(srgbRed: 0.16, green: 0.3, blue: 0.31, alpha: 1).setFill()
        shapes.forEach { $0.fill() }
    }
}
