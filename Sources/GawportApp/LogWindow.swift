import AppKit
import GawportCore

/// Follows the engine log of one instance.
final class LogWindowController: NSWindowController, NSWindowDelegate {
    private let log: URL
    private let text: NSTextView
    private var timer: Timer?
    private var shown: Data?
    var onClose: (() -> Void)?

    init(instance: Instance) {
        log = instance.logFile
        let scroll = NSTextView.scrollableTextView()
        text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.textContainerInset = NSSize(width: 8, height: 8)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 460),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tr("Log of \(instance.name)")
        window.contentView = scroll
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        let reveal = NSButton(title: tr("Show in Finder"), target: self, action: #selector(showInFinder))
        reveal.bezelStyle = .accessoryBarAction
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .trailing
        accessory.view = reveal
        window.addTitlebarAccessoryViewController(accessory)
        load()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.load() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        onClose?()
    }

    /// Before the first boot there is only the folder.
    @objc private func showInFinder() {
        let hasLog = FileManager.default.fileExists(atPath: log.path)
        NSWorkspace.shared.activateFileViewerSelecting([hasLog ? log : log.deletingLastPathComponent()])
    }

    /// Shows the end of the log, and stays at the end if the reader is there.
    private func load() {
        let tail = (try? Data(contentsOf: log, options: .mappedIfSafe))?.suffix(256 * 1024) ?? Data()
        guard tail != shown else { return }
        shown = tail
        let isAtEnd = text.visibleRect.maxY >= text.bounds.maxY - 24
        text.string = tail.isEmpty ? tr("Nothing logged yet. The log starts with the next boot.")
                                   : String(decoding: tail, as: UTF8.self)
        if isAtEnd { text.scrollToEndOfDocument(nil) }
    }
}
