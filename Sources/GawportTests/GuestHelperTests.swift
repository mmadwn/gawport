import CoreGraphics
import Foundation
import GawportCore

private extension Sandbox {
    /// An instance whose stand-in adb has the helper to run.
    static func withHelper() -> Sandbox {
        let box = Sandbox()
        box.addInstance(1, name: "One")
        box.env = ["GAWPORT_GUEST_HELPER": box.file("guest-helper.dex").path]
        return box
    }

    func read(_ path: String) -> String { (try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)) ?? "" }
    /// How often the helper was asked for this.
    func asked(_ job: String) -> Int { read("adb-log").components(separatedBy: "Helper \(job);").count - 1 }
}

func testWallpaperIsGivenOnce() {
    let box = Sandbox.withHelper()
    func boot() { box.ctl("boot", "One", "--wait"); box.ctl("stop", "One") }
    box.file("helper-breaks", "broken")
    boot()
    expect(!box.exists("wallpaper.png"), "nothing is set by a helper that fails")
    try? FileManager.default.removeItem(at: box.home.appendingPathComponent("helper-breaks"))
    boot()
    let picture = CGDataProvider(url: box.home.appendingPathComponent("wallpaper.png") as CFURL)
        .flatMap { CGImage(pngDataProviderSource: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent) }
    expect(picture?.width == 720 && picture?.height == 1600, "the next boot sets a picture as large as the screen")
    // Back to Android's own picture is a choice too.
    box.file("wallpaper-id", "0\n")
    boot()
    expect(box.asked("set-wallpaper") == 1, "and later boots leave the wallpaper alone: \(box.asked("set-wallpaper"))")

    let chosen = Sandbox.withHelper()
    chosen.file("wallpaper-id", "3\n")
    chosen.ctl("boot", "One")
    for _ in 0..<100 where !chosen.read("Library/Application Support/Gawport/instances.json").contains("hasWallpaper") { usleep(100_000) }
    chosen.ctl("stop", "One")
    chosen.ctl("boot", "One", "--wait")
    expect(chosen.asked("wallpaper") == 1 && chosen.asked("set-wallpaper") == 0, "a picture that somebody chose stays: \(chosen.read("adb-log"))")
    chosen.ctl("stop", "One")
}

func testWallpaperPicture() {
    for (width, height) in [(720, 1600), (1600, 720)] {
        let image = Wallpaper.image(width: width, height: height)
        guard image.width == width, image.height == height, let data = image.dataProvider?.data as Data? else { return expect(false, "it has the screen's size") }
        expect(data == Wallpaper.image(width: width, height: height).dataProvider?.data as Data?, "it is the same every time")
        /// The brightest pixel of a band, as the contrast of white text on it.
        func contrast(_ rows: ClosedRange<Double>) -> Double {
            var brightest = 0.0
            for y in Int(rows.lowerBound * Double(height))..<Int(rows.upperBound * Double(height)) {
                for x in stride(from: 0, to: width, by: 7) {
                    let i = (y * width + x) * 4
                    let c = (0..<3).map { pow(Double(data[i + $0]) / 255, 2.2) }
                    brightest = max(brightest, 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2])
                }
            }
            return 1.05 / (brightest + 0.05)
        }
        expect(contrast(0...0.12) > 10 && contrast(0.66...1) > 10, "the clock and the names of apps are readable on \(width)x\(height)")
        expect(contrast(0.38...0.42) < 3, "the port is lit")
    }
}
