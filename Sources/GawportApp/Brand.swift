import AppKit
import SwiftUI

// The brand in one place: colours, type and measures. Screens use these names and never a value
// of their own, so the palette can change here alone. `testBrandContrast` measures what is here.

extension NSColor {
    /// Teal means live, and nothing else. This one is for text and thin marks.
    static let live = brand(light: 0x09736C, dark: 0x32D8CD)
    /// Teal for filled shapes. Too pale in light mode to carry text or to be text.
    static let liveFill = brand(light: 0x129A92, dark: 0x32D8CD, strong: (0x09736C, 0x6FEDE4))
    /// The brightest moment of a port that fills. Never as pale as the stage, or the fill would seem to shrink.
    static let liveGlint = brand(light: 0x32D8CD, dark: 0xD8FFFA)
    /// The one button that moves things on. macOS puts white or black on it, whichever reads better,
    /// but only since version 26. Before that it is white, which needs a deeper teal in dark mode.
    static let action: NSColor = {
        if #available(macOS 26, *) { return brand(light: 0x09736C, dark: 0x32D8CD) }
        return brand(light: 0x09736C, dark: 0x0B7D75)
    }()
    /// Failure and recording, and nothing else.
    static let alarm = brand(light: 0xBE2323, dark: 0xFB716C)
    /// Text that steps back. The system's own grey is only 4 to 1 on paper.
    static let quiet = brand(light: 0x6B675E, dark: 0x9AA0A8, strong: (0x4A473F, 0xC2C8D0))
    /// The chosen one of several tabs: a light segment, raised from the others, with ink on it. Before
    /// version 26, macOS writes on it in white, so there it has to be darker.
    static let chosen: NSColor = {
        if #available(macOS 26, *) { return brand(light: 0xFFFFFF, dark: 0x4B525B) }
        return brand(light: 0x746F66, dark: 0x5B6169)
    }()
    /// Around several tabs, so that the chosen one stands out of it.
    static let groove = named { isDark, isStrong in NSColor(white: isDark ? 1 : 0, alpha: (isDark ? 0.06 : 0.05) * (isStrong ? 3 : 1)) }
    /// Behind the chosen device in the list. Neutral, so that the port on it is what has colour.
    static let chosenRow = named { isDark, isStrong in
        isDark ? NSColor(white: 1, alpha: isStrong ? 0.22 : 0.1) : NSColor(srgbRed: 0.914, green: 0.898, blue: 0.863, alpha: 1)
    }
    /// What a device stands on: warm paper, or cool graphite.
    static let stage = brand(light: 0xFCFAF6, dark: 0x121417)
    /// The bar and the title bar around a device's picture. In the dark one step above the stage: the
    /// system's grey was the lightest thing in the window.
    static let bar = brand(light: 0xFFFFFF, dark: 0x1D2126)
    /// The outline of an empty port.
    static let portEdge = brand(light: 0x87837A, dark: 0x737981, strong: (0x55524B, 0xB4BAC2))
    /// A screen without a picture. Never black: that looks broken.
    static let screenOff = brand(light: 0xE9E5DC, dark: 0x22262B)
    /// The hairline around every picture, pure black or white so that it takes no side.
    static let ring = named { isDark, isStrong in NSColor(white: isDark ? 1 : 0, alpha: isStrong ? 0.45 : 0.1) }
    /// The body of a device, and the edge of it that catches the light. They stay as they are in light and dark,
    /// like a thing. In the dark, the edge is the ring that sets it apart.
    static let deviceBody = brand(light: 0x07090B, dark: 0x07090B)
    static let deviceRim = brand(light: 0x4A525B, dark: 0x4A525B, strong: (0x07090B, 0xA0A8B0))
    /// The whole body of a very small device.
    static let deviceLine = brand(light: 0x07090B, dark: 0x4A525B, strong: (0x07090B, 0xA0A8B0))
    /// The icon's G where most light falls on it. Further down it has the two greys of `quiet` in the dark.
    /// `make-icon.swift` has the same number.
    static let iconMetal = brand(light: 0xE6EAEE, dark: 0xE6EAEE)
    /// Under a device in light mode. In dark mode the ring does this work.
    static let deviceShadow = named { isDark, _ in NSColor(white: 0, alpha: isDark ? 0 : 0.14) }

    // On a game, which has colours of its own, so light and dark mode make no difference.

    /// A key cap: our graphite, thin enough to see the game's button through it.
    static let cap = named { _, isStrong in graphite.withAlphaComponent(isStrong ? 1 : 0.72) }
    /// The same while someone plays. Only the cap fades; its letter stays white.
    static let quietCap = named { _, isStrong in graphite.withAlphaComponent(isStrong ? 0.9 : 0.55) }
    static let capRing = named { _, isStrong in NSColor(white: 1, alpha: isStrong ? 0.9 : 0.35) }
    private static let graphite = NSColor(srgbRed: 18 / 255, green: 20 / 255, blue: 23 / 255, alpha: 1)
    /// Over the picture while its controls are edited.
    static let dim = NSColor(white: 0, alpha: 0.45)

    private static func brand(light: Int, dark: Int, strong: (light: Int, dark: Int)? = nil) -> NSColor {
        named { isDark, isStrong in
            let pair = isStrong ? strong ?? (light, dark) : (light, dark)
            let value = isDark ? pair.1 : pair.0
            return NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        }
    }

    /// For tests and pictures: macOS only hands out the stronger appearances while the setting is on.
    nonisolated(unsafe) static var isAlwaysStrong = false

    /// `isStrong` is Increase Contrast in System Settings.
    private static func named(_ pick: @escaping @Sendable (_ isDark: Bool, _ isStrong: Bool) -> NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let name = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            return pick(name == .darkAqua || name == .accessibilityHighContrastDarkAqua,
                        isAlwaysStrong || name == .accessibilityHighContrastAqua || name == .accessibilityHighContrastDarkAqua)
        }
    }
}

extension ShapeStyle where Self == Color {
    static var live: Color { Color(nsColor: .live) }
    static var liveFill: Color { Color(nsColor: .liveFill) }
    static var liveGlint: Color { Color(nsColor: .liveGlint) }
    static var action: Color { Color(nsColor: .action) }
    static var alarm: Color { Color(nsColor: .alarm) }
    static var quiet: Color { Color(nsColor: .quiet) }
    static var chosen: Color { Color(nsColor: .chosen) }
    static var groove: Color { Color(nsColor: .groove) }
    static var chosenRow: Color { Color(nsColor: .chosenRow) }
    static var stage: Color { Color(nsColor: .stage) }
    static var portEdge: Color { Color(nsColor: .portEdge) }
    static var screenOff: Color { Color(nsColor: .screenOff) }
    static var ring: Color { Color(nsColor: .ring) }
    static var deviceBody: Color { Color(nsColor: .deviceBody) }
    static var deviceRim: Color { Color(nsColor: .deviceRim) }
    static var deviceLine: Color { Color(nsColor: .deviceLine) }
    static var deviceShadow: Color { Color(nsColor: .deviceShadow) }
    static var cap: Color { Color(nsColor: .cap) }
    static var quietCap: Color { Color(nsColor: .quietCap) }
    static var capRing: Color { Color(nsColor: .capRing) }
    static var dim: Color { Color(nsColor: .dim) }
}

/// SF Pro Expanded speaks for the brand, in the first three places. All other text is the system's.
extension Font {
    /// The name of a device above its stage.
    static let deviceName = Font.system(.largeTitle, weight: .semibold).width(.expanded)
    /// The first words of the first run, beside a large device.
    static let welcome = Font.system(.title, weight: .semibold).width(.expanded)
    /// What a screen or a sheet says first.
    static let screenTitle = Font.system(.title2, weight: .semibold).width(.expanded)
    /// A number that is the point of a screen, like the size of a download.
    static let largeNumber = Font.system(.title, weight: .semibold).width(.expanded).monospacedDigit()
    /// A key on its cap. The one narrow face: caps are small and some keys have long names.
    static let keycap = Font.system(size: 13, weight: .semibold).width(.condensed)
}

enum Metrics {
    /// The port as a mark, beside a name.
    static let portMark = CGSize(width: 22, height: 9)
    /// The height of the port that a device stands on.
    static let portStage: CGFloat = 13
    /// How far that port reaches past the device on each side: a part of the device's width, and never more
    /// than this. Beside a small upright device, longer round ends make a shape that nobody wants to see.
    static let portOverhang = (part: CGFloat(0.1), most: CGFloat(26))
    /// An upright device that is narrower than this stands without a port, for the same reason. The words
    /// beside it and the mark in the bar say how it is doing.
    static let narrowestOnPort: CGFloat = 100
    /// The part of a stopped device that is down in its port.
    static let sunk = 0.16
    /// How thick the body of a device is, and how round the corners of its screen are, as parts of the
    /// screen's short side. Rounder corners cut into Android's clock: `testTheStatusBarIsWhole`.
    static let deviceEdge = 0.05, deviceCorner = 0.032
    /// How bright and how colourful the screen of a device is while it is off, and how much of the way
    /// from there to its full light it goes during a start.
    static let off = (brightness: 0.35, saturation: 0.5), waking = (from: 0.2, to: 0.85)
    /// The least a key cap measures in both directions, and its corners.
    static let cap: CGFloat = 26, capCorner: CGFloat = 6
}

extension Animation {
    /// The one move of the brand: a device rises from its port and sinks back.
    static let dock = Animation.spring(response: 0.4, dampingFraction: 1)
}

/// Switches and checkboxes in teal. A tint for a whole view would colour its plain buttons too.
struct BrandToggle<Style: ToggleStyle>: ToggleStyle {
    let style: Style
    func makeBody(configuration: Configuration) -> some View { Toggle(configuration).toggleStyle(style).tint(.action) }
}

extension ToggleStyle where Self == BrandToggle<SwitchToggleStyle> {
    static var brandSwitch: Self { .init(style: .switch) }
}

extension ToggleStyle where Self == BrandToggle<CheckboxToggleStyle> {
    static var brandCheckbox: Self { .init(style: .checkbox) }
}

extension View {
    /// The one button of a view that moves things on.
    func primaryAction() -> some View { buttonStyle(.borderedProminent).tint(.action) }

    /// For everything in a window or a sheet: one shape for all buttons, small ones too.
    @ViewBuilder
    func capsuleButtons() -> some View {
        if #available(macOS 14, *) { buttonBorderShape(.capsule) } else { self }
    }

    /// A button that opens something to read, inside of text.
    func textLink() -> some View { buttonStyle(.link).foregroundStyle(.live) }
}
