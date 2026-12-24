import CoreGraphics
import Foundation
import ImageIO

/// The picture a new device starts with: the lit port, and its light on a dark
/// surface. Android takes the colours of its own interface from it.
public enum Wallpaper {
    /// Sets it on a new instance while that has the one Android comes with. Done once: from then on
    /// the wallpaper is up to the person who uses it, as it is on instances from before there was ours.
    public static func giveOnce(to id: String) {
        guard let instance = InstanceStore.shared.get(id), instance.hasWallpaper == false, let adb = Engine.adb(instance) else { return }
        do {
            let answer = String(decoding: try GuestHelper.call("wallpaper", on: adb), as: UTF8.self)
            guard let chosen = Int(answer.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw GawportError.failed("the guest helper answered “\(answer)”")
            }
            if chosen == 0 { try send(to: instance, by: "set-wallpaper", adb) }
            InstanceStore.shared.update(id) { $0.hasWallpaper = true }
        } catch {
            // It is tried again after the next boot.
            GuestHelper.note("the wallpaper was not set: \(error.localizedDescription)", in: instance.logFile)
        }
    }

    /// Sets it because somebody asked for it, whatever is there now.
    public static func use(on instance: Instance) throws {
        guard Engine.refresh(instance).isRunning else { throw GawportError.failed(tr("\(instance.name) is not running.")) }
        do { try send(to: instance, by: "use-wallpaper", Actions.adb(for: instance)) } catch {
            GuestHelper.note("the wallpaper was not set: \(error.localizedDescription)", in: instance.logFile)
            throw GawportError.failed(tr("Android did not take the picture. You can still choose one in Android's own settings."))
        }
        InstanceStore.shared.update(instance.id) { $0.hasWallpaper = true }
    }

    /// Sets it along with our home screen, unless somebody has chosen a picture.
    static func offer(to instance: Instance, _ adb: Adb) {
        do { try send(to: instance, by: "set-wallpaper", adb) } catch {
            GuestHelper.note("the wallpaper was not set: \(error.localizedDescription)", in: instance.logFile)
        }
    }

    private static func send(to instance: Instance, by job: String, _ adb: Adb) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("gawport-wallpaper-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try png(width: instance.width, height: instance.height).write(to: file)
        _ = try GuestHelper.call(job, input: file, on: adb)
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
        func smooth(_ t: Float) -> Float { t * t * (3 - 2 * t) }
        let top = color(0x0B1F22), around = color(0x0C2A2C), bottom = color(0x0A1B1E), light = color(0x32D8CD)
        let w = Float(width), h = Float(height)

        // Android shows the picture a tenth larger, from the middle. On the
        // screen the port is at 24% of the height: under the date of the home
        // screen, above the clock of the lock screen.
        let zoom: Float = 1.1
        let middle = h * (0.5 - 0.26 / zoom), radius = min(w, h) * 0.009 / zoom
        let length = w * (w < h ? 0.44 : 0.28) / zoom, straight = length / 2 - radius
        let reach = length * 0.9, above = h * 0.22 / zoom, below = h * 0.14 / zoom

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        var noise: UInt32 = 1
        pixels.withUnsafeMutableBufferPointer { pixels in
            for row in 0..<height {
                let y = Float(row) + 0.5 - middle, v = 2 * Float(row) / h - 1
                let ground = y < 0 ? mix(around, top, smooth(-y / middle)) : mix(around, bottom, smooth(y / (h - middle)))
                let rise = y / (y < 0 ? above : below)
                for column in 0..<width {
                    let x = Float(column) + 0.5 - w / 2, u = 2 * x / w
                    let across = max(abs(x) - straight, 0), edge = (across * across + y * y).squareRoot() - radius
                    // Flatter than an ellipse: the light comes from a line, not from a point.
                    let wide = abs(x) / reach, far = min((wide * wide * wide.squareRoot() + rise * rise).squareRoot(), 1)
                    let fade = 1 - smooth(far), bloom = 0.13 * fade * fade, near = max(edge, 0) / (radius * 4)
                    var c = ground * (1 - 0.12 * (u * u + v * v)) + light * (bloom + 0.32 * expf(-near * 2.4))
                    let core = max(1 - x * x / (straight * straight), 0) * 0.1
                    c = mix(c, light + (Color(repeating: 1) - light) * core, min(max(0.5 - edge, 0), 1))
                    noise = noise &* 1_664_525 &+ 1_013_904_223
                    let grain = (Float(noise >> 16 & 0xFF) + Float(noise >> 24)) / 255 - 1
                    c = (c.squareRoot() * 255 + grain * 4 + 0.5).clamped(lowerBound: Color(repeating: 0), upperBound: Color(repeating: 255))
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
