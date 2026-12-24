import AppKit
import SwiftUI

/// One picture: a name, and the window that is photographed.
@MainActor
struct GalleryScene {
    let name: String
    let make: () -> NSWindow
    /// What someone would have clicked before the picture was taken.
    var then: (NSWindow) -> Void = { _ in }
    /// It has a popover, which only opens on a screen, so the screen takes the picture.
    var isOnScreen = false

    /// A window with a title bar and a toolbar, like the main window.
    static func window(_ name: String, _ size: CGSize = CGSize(width: 1020, height: 680), isInFront: Bool = true, then: @escaping (NSWindow) -> Void = { _ in },
                       @ViewBuilder _ view: @escaping () -> some View) -> GalleryScene {
        GalleryScene(name: name, make: {
            let host = NSHostingController(rootView: view().environment(\.controlActiveState, isInFront ? .key : .inactive))
            if #available(macOS 14, *) { host.sceneBridgingOptions = .all }
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.contentViewController = host
            window.setContentSize(size)
            return window
        }, then: then)
    }

    /// Something of its own size without a title bar: a sheet, or a board of parts.
    static func sheet(_ name: String, @ViewBuilder _ view: @escaping () -> some View) -> GalleryScene {
        GalleryScene(name: name, make: {
            let host = NSHostingView(rootView: view().environment(\.controlActiveState, .key))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            return window
        })
    }
}

extension NSView {
    /// This view and everything in it, back to front.
    var tree: [NSView] { [self] + subviews.flatMap(\.tree) }

    func find<V: NSView>(_ type: V.Type, where matches: (V) -> Bool = { _ in true }) -> V? {
        tree.lazy.compactMap { $0 as? V }.first(where: matches)
    }
}

extension NSWindow {
    var frameView: NSView { contentView?.superview ?? contentView! }

    /// Types into a field the way a keyboard does.
    func type(_ text: String, into kind: (some NSTextField).Type) {
        guard let field = frameView.find(kind) else { return }
        field.stringValue = text
        field.sendAction(field.action, to: field.target)
    }

    /// Down to the last row. The heights of rows further down are only a guess until they were seen.
    func scrollListToEnd() {
        for _ in 0..<8 {
            frameView.find(NSTableView.self)?.scrollToEndOfDocument(nil)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    /// Picks a segment the way a click does.
    func pick(segment: Int) {
        guard let tabs = frameView.find(NSSegmentedControl.self) else { return }
        tabs.selectedSegment = segment
        tabs.sendAction(tabs.action, to: tabs.target)
    }
}
