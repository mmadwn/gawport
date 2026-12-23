import CoreGraphics
import Foundation
import ImageIO

/// The picture a new device starts with: a huge crop of the lit port. Android
/// takes the colours of its own interface from it.
public enum Wallpaper {
    /// Sets it on an instance that has the one Android comes with. Done once:
    /// from then on the wallpaper is up to the person who uses it.
    static func giveOnce(to id: String, _ adb: Adb) {
        guard let instance = InstanceStore.shared.get(id), instance.hasWallpaper != true else { return }
        do {
            let answer = String(decoding: try GuestHelper.call("wallpaper", on: adb), as: UTF8.self)
            guard let chosen = Int(answer.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw GawportError.failed("the guest helper answered “\(answer)”")
            }
            if chosen == 0 {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("gawport-wallpaper-\(UUID().uuidString).png")
                defer { try? FileManager.default.removeItem(at: file) }
                try png(width: instance.width, height: instance.height).write(to: file)
                _ = try GuestHelper.call("set-wallpaper", input: file, on: adb)
            }
            InstanceStore.shared.update(id) { $0.hasWallpaper = true }
        } catch {
            // It is tried again after the next boot.
            GuestHelper.note("the wallpaper was not set: \(error.localizedDescription)", in: instance.logFile)
        }
    }

    /// Draws it at the exact size of a screen, the same every time. In floating
    /// point and with grain, because long dark gradients show steps otherwise.
    public static func image(width: Int, height: Int) -> CGImage {
        typealias Color = SIMD3<Float>
        // Light adds up the way it does in a room once the values are squared.
        func color(_ hex: Int) -> Color {
            let c = Color(Float(hex >> 16), Float(hex >> 8 & 255), Float(hex & 255)) / 255
            return c * c
        }
        func mix(_ a: Color, _ b: Color, _ t: Float) -> Color { a + (b - a) * t }
        let top = color(0x0B1F22), bottom = color(0x0E3A3C), bright = color(0x32D8CD), deep = color(0x129A92)
        let w = Float(width), h = Float(height)

        // The slot is a capsule at 40% of the height. Both edges cut off its
        // rounded ends, and more of them on the home screen, which shows the
        // picture a tenth larger.
        let middle = h * 0.4, radius = min(w * 0.17, h * 0.14), straight = w / 2 - radius * 0.9

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        var noise: UInt32 = 1
        pixels.withUnsafeMutableBufferPointer { pixels in
            for row in 0..<height {
                let y = Float(row) + 0.5 - middle
                let ground = mix(top, bottom, Float(row) / h)
                // Light rises from the slot, narrows, and is gone before the top.
                let rise = min(max(1 + (y + radius) / (middle * 0.94 - radius), 0), 1)
                let beam = y < 0 ? rise * rise * (0.10 + 0.14 * rise) : 0, narrow = 0.25 + 1.1 * (1 - rise)
                let fill = mix(bright, deep, min(max((y + radius) / (2 * radius), 0), 1))
                for column in 0..<width {
                    let x = Float(column) + 0.5 - w / 2, side = 2 * x / w, across = max(abs(x) - straight, 0)
                    let edge = (across * across + y * y).squareRoot() - radius, away = max(edge, 0) / radius
                    // At the upper edge it is nearly as bright as the slot, so that
                    // edge dissolves; the lower one stays sharp.
                    let up = min(max(0.5 - y / radius, 0), 1), glow = 0.05 * expf(-away * 2.5) + up * 0.45 * expf(-away * 4.5)
                    var c = ground + bright * (beam * expf(-narrow * side * side) + glow)
                    // The lower lip catches a line of it.
                    c += bright * 0.16 * (1 - up) * max(1 - abs(edge - radius * 0.05) / (radius * 0.012), 0)
                    c = mix(c, fill * (1 - 0.14 * side * side), min(max(0.5 - edge, 0), 1))
                    noise = noise &* 1_664_525 &+ 1_013_904_223
                    let grain = Float(noise >> 16 & 0xFF) + Float(noise >> 24) - 255
                    c = (c.squareRoot() * 255 + grain / 150 + 0.5).clamped(lowerBound: Color(repeating: 0), upperBound: Color(repeating: 255))
                    let i = (row * width + column) * 4
                    (pixels[i], pixels[i + 1], pixels[i + 2]) = (UInt8(c.x), UInt8(c.y), UInt8(c.z))
                }
            }
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    static func png(width: Int, height: Int) throws -> Data {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw GawportError.failed("the picture could not be written")
        }
        CGImageDestinationAddImage(target, image(width: width, height: height), nil)
        guard CGImageDestinationFinalize(target) else { throw GawportError.failed("the picture could not be written") }
        return data as Data
    }
}
