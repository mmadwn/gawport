import AppKit
import GawportCore
import ImageIO

/// What the screen of a device showed, decoded once and in the sizes it is drawn at.
struct ScreenPicture: Equatable, @unchecked Sendable {
    let png: Data
    /// Neither is changed after it was made, so any thread may have them.
    let image: NSImage, small: NSImage

    init?(_ png: Data) {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = Self.decode(source, side: 1600), let small = Self.decode(source, side: 96) else { return nil }
        (self.png, self.image, self.small) = (png, image, small)
    }

    private static func decode(_ source: CGImageSource, side: Int) -> NSImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary).map { NSImage(cgImage: $0, size: CGSize(width: $0.width, height: $0.height)) }
    }

    static func == (a: ScreenPicture, b: ScreenPicture) -> Bool { a.png == b.png }

    /// The wallpaper that a new device gets, with this many pixels on its long side.
    @MainActor
    static func wallpaper(for panel: CGSize, side: CGFloat = 960) -> NSImage {
        let scale = side / max(panel.width, panel.height), size = CGSize(width: (panel.width * scale).rounded(), height: (panel.height * scale).rounded())
        if let drawn = wallpapers["\(size)"] { return drawn }
        let image = NSImage(cgImage: Wallpaper.image(width: Int(size.width), height: Int(size.height)), size: size)
        wallpapers["\(size)"] = image
        return image
    }

    @MainActor private static var wallpapers: [String: NSImage] = [:]
}

/// The icons of apps, read from the disk once. A new version of an app has a file of its own.
@MainActor
enum AppIcons {
    private static let cache = NSCache<NSURL, NSImage>()

    static func icon(of app: GuestApp, on instance: Instance) -> NSImage? {
        guard let file = GuestApps.icon(of: app, on: instance) else { return nil }
        if let known = cache.object(forKey: file as NSURL) { return known }
        guard let icon = NSImage(contentsOf: file) else { return nil }
        cache.setObject(icon, forKey: file as NSURL)
        return icon
    }
}
