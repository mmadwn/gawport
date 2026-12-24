import AppKit
import GawportCore
import SwiftUI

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
        text.textColor = .labelColor
        text.backgroundColor = .stage
        text.textContainerInset = NSSize(width: 15, height: 12)
        text.setAccessibilityLabel(tr("Log for \(instance.name)"))
        scroll.drawsBackground = false
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = tr("Log for \(instance.name)")
        // It stands large above the text, and the menu Window has it too.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .stage
        window.contentMinSize = NSSize(width: 420, height: 280)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.center()
        super.init(window: window)
        window.delegate = self
        let content = NSHostingView(rootView: LogView(name: instance.name, text: scroll) { [weak self] in self?.showInFinder() })
        // The user says how large it is, not its text.
        content.sizingOptions = []
        window.contentView = content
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

    /// Before the first start there is only the folder.
    private func showInFinder() {
        let hasLog = FileManager.default.fileExists(atPath: log.path)
        NSWorkspace.shared.activateFileViewerSelecting([hasLog ? log : log.deletingLastPathComponent()])
    }

    /// Shows the end of the log, and stays at the end if the reader is there.
    private func load() {
        let tail = (try? Data(contentsOf: log, options: .mappedIfSafe))?.suffix(256 * 1024) ?? Data()
        guard tail != shown else { return }
        shown = tail
        let isAtEnd = text.visibleRect.maxY >= text.bounds.maxY - 24
        text.string = tail.isEmpty ? tr("Nothing here yet. The log begins when the device starts.")
                                   : String(decoding: tail, as: UTF8.self)
        if isAtEnd { text.scrollToEndOfDocument(nil) }
    }
}

private struct LogView: View {
    let name: String
    let text: NSScrollView
    let reveal: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Log for \(name)").font(.screenTitle).lineLimit(2).truncationMode(.middle).help(name).accessibilityAddTraits(.isHeader)
                    FormNote(tr("What Android Emulator reports about this device. When a start fails, the last lines often say why."))
                }
                Button("Show in Finder", action: reveal)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20).padding(.bottom, 12)
            Embedded(view: text)
        }
        .capsuleButtons()
        .background(.stage)
    }
}

/// A view that somebody else keeps.
private struct Embedded: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}
