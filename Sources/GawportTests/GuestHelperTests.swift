import CoreGraphics
import Foundation
import GawportCore

/// What the helper in the guest sends for these apps.
private func appList(_ apps: [(package: String, name: String, version: String, icon: String)], kind: String = "user") -> Data {
    func field(_ text: String) -> Data { withUnsafeBytes(of: UInt32(text.utf8.count).bigEndian) { Data($0) } + Data(text.utf8) }
    return apps.reduce(Data("gawport-apps".utf8)) { list, app in
        list + field(app.package) + field(app.name) + field(app.version) + field(kind) + field(app.icon)
    } + field("")
}

private extension Sandbox {
    /// An instance whose stand-in adb has the helper to run.
    static func withHelper() -> Sandbox {
        let box = Sandbox()
        box.addInstance(1, name: "One")
        box.env = ["GAWPORT_GUEST_HELPER": box.file("guest-helper.dex").path]
        return box
    }

    func read(_ path: String) -> String { (try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)) ?? "" }
    var log: String { read("Library/Logs/Gawport/gawport_1.log") }
    /// How often the helper was asked for this.
    func asked(_ job: String) -> Int { read("adb-log").components(separatedBy: "Helper \(job);").count - 1 }
    func setApps(_ list: Data, state: String) {
        try? list.write(to: home.appendingPathComponent("app-list"))
        file("app-state", state)
    }
}

func testGuestApps() {
    let box = Sandbox.withHelper(), folder = "Library/Application Support/Gawport/apps/gawport_1"
    let clock = (package: "com.android.clock", name: "Jam", version: "7-100", icon: "clock 7")
    box.setApps(appList([("com.ex.game", "Perang\t Bintang 🚀\n", "3-200", "game 3"), clock]), state: "first")
    expect(box.ctl("apps", "One").out == "Jam\tcom.android.clock\nPerang Bintang 🚀\tcom.ex.game", "apps have names: \(box.ctl("apps", "One").combined)")
    expect(box.read("\(folder)/com.ex.game-3-200.png") == "game 3" && box.read("\(folder)/com.android.clock-7-100.png") == "clock 7", "and icons")
    expect(box.asked("apps") == 1, "nothing is asked again while nothing changed: \(box.asked("apps"))")

    box.setApps(appList([("com.ex.game", "Perang Bintang 2", "4-300", "game 4"), clock]), state: "second")
    expect(box.ctl("apps", "One").out.contains("Perang Bintang 2\t"), "a changed app shows at once")
    expect(box.read("\(folder)/com.ex.game-4-300.png") == "game 4" && !box.exists("\(folder)/com.ex.game-3-200.png"), "a new version replaces the old icon")
    expect(box.read("\(folder)/com.android.clock-7-100.png") == "clock 7", "the others stay")
    /// What is kept about an app that the helper describes with these words.
    func kept(_ kind: String) -> String {
        box.setApps(appList([clock], kind: kind), state: kind)
        box.ctl("apps", "One")
        return box.read("\(folder)/apps.json")
    }
    let game = kept("system game"), other = kept("user other"), unknown = kept("user")
    expect(game.contains(#""isSystem":true"#) && game.contains(#""isGame":true"#), "it is known what came with Android and what is a game: \(game)")
    expect(other.contains(#""isSystem":false"#) && other.contains(#""isGame":false"#), "and what is neither: \(other)")
    expect(unknown.contains(clock.package) && !unknown.contains("isGame"), "a helper that does not say is not taken for a no: \(unknown)")
    box.setApps(appList([clock]), state: "third")
    expect(box.ctl("apps", "One").out == "Jam\tcom.android.clock" && !box.exists("\(folder)/com.ex.game-4-300.png"), "an uninstalled one goes")

    box.ctl("delete", "One")
    expect(!box.exists(folder), "the next gawport_1 starts without them")
}

func testGuestAppsWithoutHelper() {
    let good = appList([("com.ex.game", "Game", "3-200", "game 3")])
    let bad: [(String, Data)] = [
        ("cut short", good.dropLast(9)), ("empty", Data()), ("no apps", appList([])), ("something else", Data("Killed\n".utf8)),
        ("a path as a package", appList([("../../../../../escaped", "Game", "3-200", "x")])),
        ("a path as a version", appList([("com.ex.game", "Game", "/../../../../../escaped", "x")])),
        ("a wrong length", Data("gawport-apps".utf8) + Data(repeating: 0xFF, count: 40)),
    ]
    for (what, list) in bad {
        let box = Sandbox.withHelper()
        box.file("user-packages", "package:com.ex.game\n")
        box.setApps(list, state: "first")
        let result = box.ctl("apps", "One")
        expect(result.ok && result.out == "com.ex.game\tcom.ex.game", "\(what): the packages are listed: \(result.combined)")
        expect(!box.exists("Library/Application Support/Gawport/apps/gawport_1/apps.json") && !box.exists("escaped-3-200.png"), "\(what): nothing is kept")
        box.setApps(good, state: "first")
        expect(box.ctl("apps", "One").out == "Game\tcom.ex.game", "\(what): the next try counts")
    }

    let box = Sandbox.withHelper()
    box.file("user-packages", "package:com.ex.game\n")
    box.file("app-state", "first")
    box.file("helper-breaks", "java.lang.NoSuchMethodException: systemMain")
    let booted = box.ctl("boot", "One", "--wait")
    expect(booted.out.hasSuffix("ready"), "a helper that fails does not hold up a boot: \(booted.combined)")
    box.ctl("apps", "One")
    expect(box.ctl("apps", "One").out == "com.ex.game\tcom.ex.game", "nor the list")
    let reasons = box.log.components(separatedBy: "\n").filter { $0.contains("NoSuchMethodException") }
    expect(reasons.count == 2 && reasons[0].contains("wallpaper") && reasons[1].contains("names"), "the log says why, once each: \(reasons)")
    box.ctl("stop", "One")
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
    for (width, height, length) in [(720, 1600, 0.44), (1600, 720, 0.28)] {
        let image = Wallpaper.image(width: width, height: height)
        guard image.width == width, image.height == height, let data = image.dataProvider?.data as Data? else { return expect(false, "it has the screen's size") }
        expect(data == Wallpaper.image(width: width, height: height).dataProvider?.data as Data?, "it is the same every time")
        /// The contrast of white text on what the home screen shows at this
        /// place. It shows the picture a tenth larger.
        func contrast(_ x: Double, _ y: Double) -> Double {
            func pixel(_ part: Double, of side: Int) -> Int { min(Int((0.5 + (part - 0.5) / 1.1) * Double(side)), side - 1) }
            let i = (pixel(y, of: height) * width + pixel(x, of: width)) * 4
            let c = (0..<3).map { pow(Double(data[i + $0]) / 255, 2.2) }
            return 1.05 / (0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2] + 0.05)
        }
        func lowest(_ rows: ClosedRange<Double>) -> Double {
            stride(from: rows.lowerBound, through: rows.upperBound, by: 0.002).flatMap { y in stride(from: 0.0, through: 1, by: 0.01).map { contrast($0, y) } }.min()!
        }
        let size = "\(width)x\(height)"
        expect(lowest(0...0.14) > 10 && lowest(0.31...1) > 10, "the date, the clock and the names of apps are readable on \(size): \(lowest(0...0.14)) \(lowest(0.31...1))")
        expect(lowest(0.14...0.21) > 4.5, "also in the light of the port: \(lowest(0.14...0.21))")
        expect(contrast(0.5, 0.24) < 2 && contrast(0.5 - length * 0.48, 0.24) < 2 && contrast(0.5 + length * 0.48, 0.24) < 2, "the port is lit")
        expect(contrast(0.5 - length * 0.6, 0.24) > 7 && contrast(0.5 + length * 0.6, 0.24) > 7, "and whole")
    }
}
