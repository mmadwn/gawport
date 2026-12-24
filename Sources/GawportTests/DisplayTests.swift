import Foundation
import GawportCore

func testDisplayGeometry() {
    let portrait = PixelSize(720, 1600)
    func corner(_ g: DisplayGeometry, _ x: Double, _ y: Double) -> [Int] {
        let p = g.touchPoint(x, y)
        return [p.x, p.y]
    }
    let up = DisplayGeometry(panel: portrait)
    expect(up.upright == portrait, "an unrotated app keeps the panel's shape")
    expect(corner(up, 0, 0) == [0, 0] && corner(up, 1, 1) == [719, 1599], "unrotated corners map to themselves")

    // Android's ROTATION_90: the picture's top left is the panel's top right.
    let left = DisplayGeometry(panel: portrait, rotation: 1)
    expect(left.upright == PixelSize(1600, 720), "a landscape game is shown upright")
    expect(corner(left, 0, 0) == [719, 0] && corner(left, 1, 0) == [719, 1599]
           && corner(left, 0, 1) == [0, 0], "touches turn with ROTATION_90")
    let right = DisplayGeometry(panel: portrait, rotation: 3)
    expect(corner(right, 0, 0) == [0, 1599] && corner(right, 1, 0) == [0, 0], "touches turn with ROTATION_270")
    expect(corner(DisplayGeometry(panel: portrait, rotation: 2), 0, 0) == [719, 1599], "touches turn with ROTATION_180")

    // `wm size 1600x720` on a portrait panel: Android letterboxes it.
    let boxed = DisplayGeometry(panel: portrait, logical: PixelSize(1600, 720))
    expect(boxed.upright == PixelSize(1600, 720), "an override sets the shape")
    expect(corner(boxed, 0, 0) == [0, 638] && corner(boxed, 0.5, 0.5) == [360, 800],
           "touches land inside the letterbox: \(corner(boxed, 0, 0))")
    expect(corner(up, -3, 9) == [0, 1599], "a point outside the picture stays on the panel")
}

func testStreamSize() {
    let panel = PixelSize(720, 1600)
    let game = DisplayGeometry(panel: panel, rotation: 1)
    expect(game.streamSize(filling: 1600, 720) == panel, "a window with every pixel streams every pixel")
    expect(game.streamSize(filling: 3200, 1440) == panel, "a bigger window does not stream invented pixels")
    expect(game.streamSize(filling: 800, 360) == PixelSize(360, 800), "a small window streams what it shows")
    expect(DisplayGeometry(panel: panel).streamSize(filling: 0, 0) == panel, "an unlaid window falls back to the panel")
    for panel in [panel, PixelSize(1080, 1920), PixelSize(1600, 720), PixelSize(1366, 768), PixelSize(1080, 2340)] {
        for width in stride(from: 100.0, through: 2000, by: 37) {
            let g = DisplayGeometry(panel: panel)
            let s = g.streamSize(filling: width, width * 3)
            let wanted = min(1, min(width / Double(panel.width), width * 3 / Double(panel.height)))
            if s.width % 4 != 0 && s != panel { expect(false, "rows stay aligned: \(panel) \(s)") }
            if Double(s.width) < Double(panel.width) * wanted - 0.5 { expect(false, "never blurrier than the window: \(panel) \(s)") }
        }
    }
    expect(true, "sizes hold for other panels")
}

func testGuestEvents() {
    let rotated = "12-23 11:28:43.541   723  1572 I WindowManager: Display id=0 rotation changed to 1 from 0, lastOrientation=0 userRotationMode=0"
    expect(GuestEvent(logLine: rotated) == .rotation(1), "a rotation is read from the log")
    let ime = "12-23 11:29:44.408  1668  1668 I ImeTracker: com.android.settings:c6fa0279: "
    expect(GuestEvent(logLine: ime + "onShown") == .typing(true), "an opened keyboard means typing")
    expect(GuestEvent(logLine: ime + "onHidden") == .typing(false), "a closed keyboard ends typing")
    expect(GuestEvent(logLine: ime + "onRequestShow at ORIGIN_SERVER reason X fromUser false") == nil, "a request is not a change")
    let app = "12-23 11:28:43.316   723  1755 I wm_set_resumed_activity: [0,org.example.game/com.godot.game.GodotApp,realStart"
    expect(GuestEvent(logLine: app) == .app("org.example.game"), "the front app is read from the log")
    expect(GuestEvent(logLine: app.replacingOccurrences(of: "org.example.game", with: "..")) == nil, "a name that is no package is not")
    let off = "12-24 13:02:10.993  1000   714  3777 I ShutdownThread: "
    expect(GuestEvent(logLine: off + "Performing low-level shutdown...") == .off, "Android says when it goes off")
    expect(GuestEvent(logLine: off.replacingOccurrences(of: " 1000 ", with: "10142 ") + "Performing low-level shutdown...") == nil, "an app that says so is not believed")
    expect(GuestEvent(logLine: off.replacingOccurrences(of: "ShutdownThread: ", with: "WindowManager: ShutdownThread: ") + "Performing low-level shutdown...") == nil, "nor is a quote")
    expect(GuestEvent(logLine: off + "Rebooting, reason: userrequested") == nil, "a restart is no end")
    expect(GuestEvent(logLine: "--------- beginning of main") == nil, "other lines are ignored")
}
