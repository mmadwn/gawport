import AppKit
import CoreImage
import SwiftUI

/// Draws a window that is never shown, unless it has a popover, which needs a screen. macOS draws
/// most of it by itself; glass has nothing to look through without a screen, so its panes are put
/// together by hand from a flat fill and their content.
@MainActor
enum Camera {
    static func prepare(isDark: Bool) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        // A window that is not in front is drawn grey. macOS asks these before it draws; the ones
        // with an underscore are private, which is fine for a tool that nobody is given.
        for question in ["isKeyWindow", "isMainWindow", "hasKeyAppearance", "hasMainAppearance",
                         "_hasActiveAppearance", "_hasKeyAppearance", "_hasMainAppearance", "_hasActiveControls"] {
            let yes: @convention(block) (NSWindow) -> Bool = { _ in true }
            class_replaceMethod(NSWindow.self, NSSelectorFromString(question), imp_implementationWithBlock(yes), "B@:")
        }
        let yes: @convention(block) (NSApplication) -> Bool = { _ in true }
        class_replaceMethod(NSApplication.self, #selector(getter: NSApplication.isActive), imp_implementationWithBlock(yes), "B@:")
    }

    static func shoot(_ scene: GalleryScene) -> Data {
        let window = scene.make()
        window.isReleasedWhenClosed = false
        for note in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] { NotificationCenter.default.post(name: note, object: window) }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        if scene.isOnScreen {
            // Behind the desktop, where nobody sees it.
            window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
            window.center()
            window.orderFrontRegardless()
        }
        window.layoutIfNeeded()
        settle(0.4)
        // As when the app opens: the list of devices has the keyboard.
        if let list = panes(in: window.frameView).lazy.compactMap({ $0.find(NSTableView.self) }).first { window.makeFirstResponder(list) }
        scene.then(window)
        settle(0.8)
        let picture = scene.isOnScreen ? photograph(window) : draw(window)
        window.close()
        return picture.representation(using: .png, properties: [:])!
    }

    /// Lets views appear, load and lay themselves out.
    private static func settle(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    /// The window and what is attached to it, as they are on the screen. The locked screen does not
    /// mind, and a program may always look at its own windows.
    private static func photograph(_ window: NSWindow) -> NSBitmapImageRep {
        typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"), to: Capture.self)
        let windows = ([window] + (window.childWindows ?? []) + window.sheets).reversed().map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        var numbers = windows
        let list = CFArrayCreate(nil, &numbers, numbers.count, nil)!
        let picture = NSBitmapImageRep(cgImage: capture(.null, list, 0)!.takeRetainedValue())
        picture.size = CGSize(width: picture.pixelsWide / 2, height: picture.pixelsHigh / 2)
        return picture
    }

    private static func draw(_ window: NSWindow) -> NSBitmapImageRep {
        let view = window.frameView, look = window.effectiveAppearance
        let glass = panes(in: view), titlebar = view.tree.first { $0.className == "NSTitlebarContainerView" }
        settle(0.1)
        view.layoutSubtreeIfNeeded()
        // Whatever samples what is behind it is black or white here.
        let blind = view.tree.filter { $0.layer.map { $0.className.contains("CABackdropLayer") } == true || $0.className.contains("NSGlassEffectContainerView") }
        (glass + blind).forEach { $0.alphaValue = 0 }
        // Content fades out under a toolbar, by way of a copy that only a screen has.
        view.tree.filter { $0.className == "NSScrollPocket" }.forEach { $0.removeFromSuperview() }

        view.layer.map(desaturate)
        let picture = bitmap(view.bounds.size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        look.performAsCurrentDrawingAppearance {
            NSBezierPath(roundedRect: view.bounds, xRadius: 16, yRadius: 16).addClip()
            window.backgroundColor.setFill()
            view.bounds.fill()
            draw(view, in: view)
            for pane in glass {
                let area = pane.convert(pane.bounds, to: view), radius = min(18, area.height / 2)
                let shape = NSBezierPath(roundedRect: area.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius)
                let fill = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.16 : 0.975
                NSColor(white: fill, alpha: 1).setFill()
                NSColor.separatorColor.setStroke()
                shape.fill()
                shape.lineWidth = 0.5
                shape.stroke()
                guard let content = content(of: pane) else { continue }
                content.layer.map { mix($0, over: Float(fill)) }
                draw(content, in: view)
            }
            // The window's buttons lie on top of the sidebar's pane.
            if let titlebar, !glass.isEmpty { draw(titlebar, in: view) }
        }
        NSGraphicsContext.restoreGraphicsState()
        return picture
    }

    private static func draw(_ part: NSView, in view: NSView) {
        let picture = bitmap(part.bounds.size)
        part.cacheDisplay(in: part.bounds, to: picture)
        picture.draw(in: part.convert(part.bounds, to: view), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// Text and colours in a pane are recipes: the screen mixes them from what lies behind. That is
    /// one flat grey here, so the result can be worked out and put in place of the recipe.
    private static func mix(_ layer: CALayer, over grey: Float) {
        layer.sublayers?.forEach { mix($0, over: grey) }
        guard let filter = layer.filters?.first(where: { "\($0)" == "vibrantColorMatrix" }) as? NSObject,
              let recipe = filter.value(forKey: "inputColorMatrix") as? NSValue else { return }
        var m = [Float](repeating: 0, count: 20)
        recipe.getValue(&m, size: m.count * MemoryLayout<Float>.size)
        let parts = stride(from: 0, to: 20, by: 5).map { row -> CGFloat in
            let part = (m[row] + m[row + 1] + m[row + 2]) * grey + m[row + 3] + m[row + 4]
            return CGFloat(min(max(part, 0), 1))
        }
        let colour = NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: parts[3])
        layer.filters = nil
        if layer.backgroundColor != nil { layer.backgroundColor = colour.cgColor }
        guard layer.contents != nil, layer.bounds.width >= 1, layer.bounds.height >= 1 else { return }
        let picture = bitmap(layer.bounds.size), context = NSGraphicsContext(bitmapImageRep: picture)!.cgContext
        // Layers count from the top, pictures from the bottom.
        context.translateBy(x: 0, y: layer.bounds.height)
        context.scaleBy(x: 1, y: -1)
        layer.render(in: context)
        context.setBlendMode(.sourceIn)
        context.setFillColor(colour.cgColor)
        context.fill(layer.bounds)
        layer.contents = picture.cgImage
    }

    /// `saturation` on a picture is work for the screen as well. The filter is on the picture or around it.
    private static func desaturate(_ layer: CALayer) {
        guard let filter = layer.filters?.first(where: { "\($0)" == "colorSaturate" }) as? NSObject, let amount = filter.value(forKey: "inputAmount") else {
            layer.sublayers?.forEach(desaturate)
            return
        }
        layer.filters = nil
        func fade(_ layer: CALayer) {
            layer.sublayers?.forEach(fade)
            guard let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return }
            let picture = CIImage(cgImage: contents as! CGImage)
            layer.contents = CIContext().createCGImage(picture.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: amount]), from: picture.extent)
        }
        fade(layer)
    }

    private static func panes(in view: NSView) -> [NSView] {
        guard #available(macOS 26, *) else { return [] }
        return view.tree.filter { $0 is NSGlassEffectView }
    }

    private static func content(of pane: NSView) -> NSView? {
        guard #available(macOS 26, *) else { return nil }
        return (pane as? NSGlassEffectView)?.contentView
    }

    /// Two pixels per point, whatever screen this Mac has.
    static func bitmap(_ size: CGSize) -> NSBitmapImageRep {
        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        picture.size = size
        return picture
    }
}
