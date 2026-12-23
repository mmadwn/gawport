// Draws the app icon: swift scripts/make-icon.swift <out.icns>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appendingPathComponent("Gawport.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func draw(_ side: CGFloat) -> Data {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    let u = side / 1024
    func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x * u, y: y * u, width: w * u, height: h * u), xRadius: r * u, yRadius: r * u)
    }
    // Apple's grid: an 824 square with 100 around it.
    let plate = rounded(100, 100, 824, 824, 185)
    NSGradient(starting: NSColor(red: 0.13, green: 0.16, blue: 0.24, alpha: 1),
               ending: NSColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1))!.draw(in: plate, angle: -90)
    // A phone lying on its side, the way games are played.
    let phone = rounded(212, 347, 600, 330, 62)
    NSColor(red: 0.93, green: 0.95, blue: 0.99, alpha: 1).setFill()
    phone.fill()
    let screen = rounded(240, 375, 544, 274, 38)
    NSGradient(starting: NSColor(red: 0.20, green: 0.80, blue: 0.62, alpha: 1),
               ending: NSColor(red: 0.10, green: 0.47, blue: 0.86, alpha: 1))!.draw(in: screen, angle: -45)
    let play = NSBezierPath()
    play.move(to: NSPoint(x: 462 * u, y: 432 * u))
    play.line(to: NSPoint(x: 462 * u, y: 592 * u))
    play.line(to: NSPoint(x: 602 * u, y: 512 * u))
    play.close()
    play.lineJoinStyle = .round
    play.lineWidth = 26 * u
    NSColor.white.setFill()
    NSColor.white.setStroke()
    play.fill()
    play.stroke()
    return image.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(CGFloat(size)).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(CGFloat(size * 2)).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", out.path]
try tool.run()
tool.waitUntilExit()
try? FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
