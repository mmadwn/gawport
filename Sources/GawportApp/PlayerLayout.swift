import CoreGraphics

/// How large a player's window is: the picture in its exact shape, and the bar under it.
struct PlayerLayout {
    static let bar: CGFloat = 44
    /// Below this the bar cannot hold what always has to be in it, or a game its controls.
    static let narrowest: CGFloat = 280, lowest: CGFloat = 240

    /// The upright picture. Only its proportions count.
    let shape: CGSize

    /// Which side of the window decides about the other one.
    enum Lead {
        /// An edge is dragged, and that side leads.
        case width, height
        /// A corner is dragged. The window reaches the pointer in both directions.
        case corner
        /// The window has to fit into a room.
        case room
    }

    /// The content of the window with a picture this wide.
    func content(width: CGFloat) -> CGSize {
        let width = width.rounded()
        return CGSize(width: width, height: (width * shape.height / shape.width + Self.bar).rounded())
    }

    /// And back: the picture in a window's content. Windows come in whole points and pictures do
    /// not, so the bar takes what is left over. A window with another shape gives all its room.
    func picture(in content: CGSize) -> CGSize {
        let exact = content.width * shape.height / shape.width, room = max(content.height - Self.bar, 0)
        return CGSize(width: content.width, height: abs(exact - room) <= 1 ? exact : room)
    }

    /// The content closest to `wanted` that has the picture's shape and fits into `most`. Where not even the
    /// smallest one fits, it is lower than its shape, and the picture has dark sides: the bar has to be seen.
    func content(for wanted: CGSize, lead: Lead, most: CGSize) -> CGSize {
        func width(_ size: CGSize) -> (byWidth: CGFloat, byHeight: CGFloat) {
            (size.width, (size.height - Self.bar) * shape.width / shape.height)
        }
        let sides = width(wanted), room = width(most), chosen: CGFloat
        switch lead {
        case .width: chosen = sides.byWidth
        case .height: chosen = sides.byHeight
        case .corner: chosen = max(sides.byWidth, sides.byHeight)
        case .room: chosen = min(sides.byWidth, sides.byHeight)
        }
        let size = content(width: max(min(chosen, room.byWidth.rounded(.down), room.byHeight.rounded(.down)), smallest))
        return CGSize(width: size.width, height: min(size.height, most.height.rounded(.down)))
    }

    /// The width below which the window does not go.
    private var smallest: CGFloat { max(Self.narrowest, Self.lowest * shape.width / shape.height).rounded(.up) }

    var least: CGSize { content(width: smallest) }
}
