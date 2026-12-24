import AppKit

/// All pictures of one look on one sheet, each with its name.
@MainActor
enum ContactSheet {
    private static let cell = CGSize(width: 480, height: 330), gap: CGFloat = 24, title: CGFloat = 26, columns = 4

    static func make(_ files: [URL], isDark: Bool) -> Data {
        let pictures = files.compactMap { file in NSImage(contentsOf: file).map { (file.deletingPathExtension().lastPathComponent, $0) } }
        /// Never larger than it is, so that small sheets stay small.
        func size(_ picture: NSImage) -> CGSize {
            let scale = min(cell.width / picture.size.width, cell.height / picture.size.height, 0.6)
            return CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        }
        let rows = stride(from: 0, to: pictures.count, by: columns).map { Array(pictures[$0..<min($0 + columns, pictures.count)]) }
        let heights = rows.map { row in row.map { size($0.1).height }.max() ?? 0 }
        let width = gap + CGFloat(min(columns, pictures.count)) * (cell.width + gap)
        let height = gap + heights.reduce(0) { $0 + $1 + title + gap }

        let sheet = Camera.bitmap(CGSize(width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
        NSColor(white: isDark ? 0.32 : 0.8, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: width, height: height).fill()
        var top = height - gap
        for (row, rowHeight) in zip(rows, heights) {
            for (column, (name, picture)) in row.enumerated() {
                let x = gap + CGFloat(column) * (cell.width + gap), size = size(picture)
                name.draw(at: CGPoint(x: x, y: top - 18), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: isDark ? NSColor.white : .black,
                ])
                picture.draw(in: CGRect(origin: CGPoint(x: x, y: top - title - size.height), size: size))
            }
            top -= rowHeight + title + gap
        }
        NSGraphicsContext.restoreGraphicsState()
        return sheet.representation(using: .png, properties: [:])!
    }
}
