import AppKit

/// What a player's window holds: the picture, and the bar under it. In full screen the picture has
/// the whole screen, and the bar lies over its lower edge while the pointer is near.
final class PlayerView: NSView {
    let surface: PlayerSurface, chrome: PlayerChrome
    /// Above and below the picture, on it as on every picture. Android may be as white as the title bar and the bar.
    let edges = [Hairline(), Hairline()]
    var isFullscreen = false { didSet { if isFullscreen != oldValue { changedMode() } } }
    /// Keeps the bar in sight in full screen too: there is no picture yet, or the bar is needed.
    var keepsBar = true { didSet { if keepsBar != oldValue { pointerMoved(to: nil) } } }

    /// Whether the device takes files now, and what becomes of those that are dropped here.
    var takesFiles: () -> Bool = { false }
    var onFiles: ([URL]) -> Void = { _ in }
    /// Says over the picture what letting go of a file does.
    let dropHint = PassiveHost(rootView: DropHint())

    private var hiding: DispatchWorkItem?
    private var note: NSView?
    /// How close to the lower edge the pointer has to come.
    private static let near: CGFloat = 24

    init(surface: PlayerSurface, chrome: PlayerChrome) {
        (self.surface, self.chrome) = (surface, chrome)
        super.init(frame: .zero)
        ([surface] + edges + [chrome, dropHint]).forEach(addSubview)
        dropHint.sizingOptions = []
        dropHint.isHidden = true
        // It lies on a picture, where the deep teal of light mode is lost.
        dropHint.appearance = NSAppearance(named: .darkAqua)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    override func resizeSubviews(withOldSize oldSize: NSSize) { arrange() }

    /// The guest turned: its picture has another shape.
    func arrange() {
        let shape = surface.geometry.upright, scale = window?.backingScaleFactor ?? 2
        chrome.isUpright = shape.height > shape.width
        var picture = PlayerLayout(shape: CGSize(width: shape.width, height: shape.height)).picture(in: bounds.size)
        picture.height = isFullscreen ? bounds.height : (picture.height * scale).rounded() / scale
        surface.frame = CGRect(x: 0, y: bounds.height - picture.height, width: bounds.width, height: picture.height)
        dropHint.frame = surface.frame
        for (edge, y) in zip(edges, [surface.frame.maxY - 1, surface.frame.minY]) {
            edge.frame = CGRect(x: 0, y: y, width: bounds.width, height: 1)
            edge.isHidden = isFullscreen
        }
        chrome.frame = CGRect(x: 0, y: 0, width: bounds.width, height: isFullscreen ? PlayerLayout.bar : bounds.height - picture.height)
    }

    private func changedMode() {
        chrome.setFullscreen(isFullscreen)
        // There it lies on the picture or on black, and a pale bar would be the brightest thing on the screen.
        let look = isFullscreen ? NSAppearance(named: .darkAqua) : nil
        (chrome.appearance, surface.cover.appearance) = (look, look)
        arrange()
        showBar(true)
        pointerMoved(to: nil)
    }

    // MARK: The bar in full screen

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { pointerMoved(to: convert(event.locationInWindow, from: nil)) }

    /// Shows the bar when the pointer comes near, and hides it a while after it left.
    func pointerMoved(to point: NSPoint?) {
        guard isFullscreen, !mustShowBar else { return showBar(true) }
        if let point, point.y < (chrome.isHidden ? Self.near : PlayerLayout.bar) { return showBar(true) }
        guard hiding == nil, !chrome.isHidden else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            hiding = nil
            // A menu may have opened meanwhile, or the bar be needed.
            if isFullscreen, !mustShowBar { showBar(false) }
        }
        hiding = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private var mustShowBar: Bool { keepsBar || chrome.isMenuOpen || isPointerless() }

    /// Who does not point at things finds the bar where it is.
    var isPointerless = { NSWorkspace.shared.isVoiceOverEnabled }

    private func showBar(_ isShown: Bool) {
        hiding?.cancel()
        hiding = nil
        guard isShown == chrome.isHidden || chrome.alphaValue != (isShown ? 1 : 0) else { return }
        if isShown { chrome.isHidden = false }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            chrome.animator().alphaValue = isShown ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // Out of the way of clicks too, unless it is back already.
                if let chrome = self?.chrome, chrome.alphaValue == 0 { chrome.isHidden = true }
            }
        }
    }

    // MARK: Files

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    /// Asked again while the pointer rests here: the device may become ready under it.
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let files = sender.draggingPasteboard.files, isWelcome = takesFiles() && !files.isEmpty
        if isWelcome, dropHint.rootView.files != files { dropHint.rootView = DropHint(files: files) }
        dropHint.isHidden = !isWelcome
        return isWelcome ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { dropHint.isHidden = true }
    override func draggingEnded(_ sender: NSDraggingInfo) { dropHint.isHidden = true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropHint.isHidden = true
        let files = sender.draggingPasteboard.files
        guard takesFiles(), !files.isEmpty else { return false }
        onFiles(files)
        return true
    }

    // MARK: Notes

    /// Says something just above the bar, for a few seconds or until there is more to say.
    /// Without words it only takes back what it said. A button does something about it, and stays a while longer.
    func say(_ text: String?, untilNext: Bool = false, button: String? = nil, run: @escaping () -> Void = {}) {
        note?.removeFromSuperview()
        guard let text else { return }
        let label = NSTextField(wrappingLabelWithString: text), cap = NSBox()
        label.isSelectable = false
        label.textColor = .white
        label.alignment = .center
        cap.boxType = .custom
        cap.titlePosition = .noTitle
        cap.cornerRadius = 14
        // Darker than on a key: there is more to read, and nothing below that has to be seen.
        cap.fillColor = .cap.withAlphaComponent(0.92)
        cap.borderColor = .capRing
        let row = NSStackView(views: [label])
        row.spacing = 12
        if let button {
            row.addArrangedSubview(NoteButton(button) { [weak self] in
                self?.say(nil)
                run()
            })
        }
        for (view, parent) in [(row, cap), (cap, self)] {
            view.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(view)
        }
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -14),
            row.topAnchor.constraint(equalTo: cap.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: cap.bottomAnchor, constant: -6),
            cap.centerXAnchor.constraint(equalTo: centerXAnchor),
            cap.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24),
            cap.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            cap.bottomAnchor.constraint(equalTo: chrome.topAnchor, constant: -10),
        ])
        note = cap
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        guard !untilNext else { return }
        // Long enough to read it.
        DispatchQueue.main.asyncAfter(deadline: .now() + max(button == nil ? 2.5 : 8, Double(text.count) / 15)) { [weak cap] in cap?.removeFromSuperview() }
    }
}

/// The way on from a note. Keys stay with the guest, also after a click.
private final class NoteButton: NSButton {
    private var run: () -> Void = {}

    convenience init(_ title: String, run: @escaping () -> Void) {
        self.init(title: title, target: nil, action: #selector(tapped))
        (self.run, target) = (run, self)
        isBordered = false
        refusesFirstResponder = true
        // On the dark note in light mode too.
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), .foregroundColor: NSColor.white,
            .underlineStyle: NSUnderlineStyle.single.rawValue])
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
    }

    @objc private func tapped() { run() }
}
