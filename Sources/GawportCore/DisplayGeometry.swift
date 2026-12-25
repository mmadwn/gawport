import Foundation

public struct PixelSize: Equatable, Sendable, CustomStringConvertible {
    public var width: Int
    public var height: Int

    public init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
    }

    public var description: String { "\(width)×\(height)" }
    public var aspect: Double { Double(width) / Double(height) }
    var turned: PixelSize { PixelSize(height, width) }
}

/// Where the guest's picture sits on its panel.
///
/// The engine streams the panel the way it is mounted, so an app that asked for
/// landscape arrives lying on its side. Drawing and touch both go through this
/// mapping, which keeps a tap under the pixel that was tapped.
public struct DisplayGeometry: Equatable, Sendable {
    /// `hw.lcd.*`: what the engine streams and what touch coordinates mean.
    public var panel: PixelSize
    /// `wm size`, before rotation. Differs from the panel only under an override.
    public var logical: PixelSize
    /// Android's display rotation in quarter turns, 0 to 3.
    public var rotation: Int

    public init(panel: PixelSize, logical: PixelSize? = nil, rotation: Int = 0) {
        self.panel = panel
        self.logical = logical ?? panel
        self.rotation = rotation
    }

    /// The picture as the user sees it.
    public var upright: PixelSize { rotation % 2 == 1 ? logical.turned : logical }

    /// Android fits an overridden size into the panel and centers it.
    private var inset: (scale: Double, x: Double, y: Double, width: Double, height: Double) {
        let frame = rotation % 2 == 1 ? panel.turned : panel
        let scale = min(Double(frame.width) / Double(upright.width), Double(frame.height) / Double(upright.height))
        let width = Double(upright.width) * scale / Double(frame.width)
        let height = Double(upright.height) * scale / Double(frame.height)
        return (scale, (1 - width) / 2, (1 - height) / 2, width, height)
    }

    /// Maps a point of the upright picture to the panel. Both run 0...1 from
    /// the top left.
    public func panelPoint(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        let inset = inset
        let u = inset.x + x * inset.width, v = inset.y + y * inset.height
        switch rotation {
        case 1: return (1 - v, u)
        case 2: return (1 - u, 1 - v)
        case 3: return (v, 1 - u)
        default: return (u, v)
        }
    }

    /// The panel pixel to touch for a point of the upright picture.
    public func touchPoint(_ x: Double, _ y: Double) -> (x: Int, y: Int) {
        let p = panelPoint(min(max(x, 0), 1), min(max(y, 0), 1))
        return (min(Int(p.x * Double(panel.width)), panel.width - 1),
                min(Int(p.y * Double(panel.height)), panel.height - 1))
    }

    /// The smallest stream that still fills a view of this many pixels, never
    /// more than the panel has. Metal can only read the shared memory in place
    /// when a row is a multiple of 16 bytes, hence the steps of 4 pixels; the
    /// height stays exact so the engine does not round it.
    public func streamSize(filling width: Double, _ height: Double) -> PixelSize {
        guard width > 0, height > 0 else { return panel }
        let shown = min(width / Double(upright.width), height / Double(upright.height))
        let scale = min(1, shown / inset.scale)
        var a = panel.width, b = panel.height
        while b != 0 { (a, b) = (b, a % b) }
        let exact = panel.width / a
        var step = exact
        while step % 4 != 0 { step += exact }
        if step > panel.width / 4 { step = 4 }
        let streamed = min(Int((Double(panel.width) * scale / Double(step)).rounded(.up)) * step, panel.width)
        return PixelSize(streamed, Int((Double(panel.height) * Double(streamed) / Double(panel.width)).rounded()))
    }
}
