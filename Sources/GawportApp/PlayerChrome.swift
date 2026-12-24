import AppKit
import GawportCore
import SwiftUI

/// An icon in the bar, with feedback for the pointer over it and for a press.
final class ChromeButton: NSButton {
    private var isUnderPointer = false { didSet { needsDisplay = true } }

    init(symbol: String, label: String) {
        super.init(frame: .zero)
        show(symbol: symbol, label: label)
        imagePosition = .imageOnly
        // What a symbol gets by itself is too faint on the bar in light mode.
        contentTintColor = .labelColor
        // Keys belong to the guest, also after a click here.
        refusesFirstResponder = true
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 28), heightAnchor.constraint(equalToConstant: 28)])
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(symbol: String, label: String, shortcut: String = "") {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        toolTip = shortcut.isEmpty ? label : "\(label) (\(shortcut))"
        setAccessibilityLabel(label)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isUnderPointer = true }
    override func mouseExited(with event: NSEvent) { isUnderPointer = false }
    override var isHighlighted: Bool { didSet { needsDisplay = true } }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let fill: NSColor = isHighlighted ? .tertiaryLabelColor : isUnderPointer ? .quaternaryLabelColor : .clear
        layer?.backgroundColor = fill.cgColor
    }
}

enum PlayerControl: Int, CaseIterable {
    case back, home, recents, gameControls, screenshot, record, rotate, volumeUp, volumeDown, power, shake, fullscreen

    var label: String {
        switch self {
        case .back: return tr("Back")
        case .home: return tr("Home")
        case .recents: return tr("Recents")
        case .volumeDown: return tr("Volume Down")
        case .volumeUp: return tr("Volume Up")
        case .screenshot: return tr("Screenshot")
        case .record: return tr("Record Screen")
        case .power: return tr("Power")
        case .rotate: return tr("Rotate")
        case .shake: return tr("Shake")
        case .gameControls: return tr("Game Controls")
        case .fullscreen: return tr("Full Screen")
        }
    }

    @MainActor
    func image(_ label: String) -> NSImage? {
        self == .gameControls ? .pencilOnKeycap : NSImage(systemSymbolName: symbol, accessibilityDescription: label)
    }

    /// `gameControls` has a drawing of its own.
    var symbol: String {
        switch self {
        case .back: return "arrow.left"
        case .home: return "house"
        case .recents: return "square.on.square"
        case .volumeDown: return "speaker.minus"
        case .volumeUp: return "speaker.plus"
        case .screenshot: return "camera"
        case .record: return "record.circle"
        case .power: return "power"
        case .rotate: return "rotate.right"
        case .shake: return "iphone.radiowaves.left.and.right"
        case .gameControls: return "dpad"
        case .fullscreen: return "arrow.up.left.and.arrow.down.right"
        }
    }

    /// Used now and then, so these are always in the menu.
    static let onlyInMenu: Set<PlayerControl> = [.volumeUp, .volumeDown, .power, .shake]
    /// What gives way to a narrow window, first to last.
    static let givesWay: [PlayerControl] = [.rotate, .screenshot, .record, .gameControls, .fullscreen]
    /// In the menu of an upright window, even where they would fit: eight symbols in a row are too many to tell apart.
    static let notUpright: [PlayerControl] = [.rotate, .gameControls]
}

private extension NSImage {
    /// Editing what the keys do. The system's cross of arrows looked too much like the game controller beside it.
    static let pencilOnKeycap: NSImage = {
        let image = NSImage(size: CGSize(width: 19, height: 17), flipped: false) { _ in
            NSColor.black.set()
            let cap = NSBezierPath(roundedRect: CGRect(x: 1.25, y: 1.75, width: 13.5, height: 13.5), xRadius: 3.5, yRadius: 3.5)
            cap.lineWidth = 1.3
            cap.stroke()
            guard let pencil = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .bold)) else { return true }
            let place = CGRect(x: 18.5 - pencil.size.width, y: 0.5, width: pencil.size.width, height: pencil.size.height)
            // Air around the pencil, so that both stay apart at this size.
            for (x, y) in [(-1.4, 0.0), (1.4, 0), (0, -1.4), (0, 1.4), (-1, -1), (1, 1), (-1, 1), (1, -1)] {
                pencil.draw(in: place.offsetBy(dx: x, dy: y), from: .zero, operation: .destinationOut, fraction: 1)
            }
            pencil.draw(in: place)
            return true
        }
        image.isTemplate = true
        return image
    }()
}

/// An edge of the picture or of the bar. A separator of the system's reaches past its own edges.
final class Hairline: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.ring.cgColor }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The bar under the picture, in which the device is docked: how the device is doing, the phone's
/// own buttons, where the keys go, and the tools. While game controls are edited, it holds the
/// editor's tools instead.
final class PlayerChrome: NSView {
    var onControl: ((PlayerControl) -> Void)?
    /// Whether keys are to play, or else to type.
    var onKeys: ((Bool) -> Void)?
    var onDone: (() -> Void)?
    /// What is in the menus.
    var addMenu: () -> NSMenu = { NSMenu() }, fileMenu: () -> NSMenu = { NSMenu() }, controlsMenu: () -> NSMenu = { NSMenu() }
    var moreItems: (NSMenu) -> Void = { _ in }
    /// A menu of the bar is open.
    private(set) var isMenuOpen = false

    let status = StatusMark()
    let keys = NSSegmentedControl()
    private var buttons: [PlayerControl: ChromeButton] = [:]
    private let more = ChromeButton(symbol: "ellipsis", label: tr("More controls"))
    private let hint = NSTextField(labelWithString: tr("Pick a control to change it, or drag it into place."))
    private let row = NSStackView(), line = Hairline()
    private var playerParts: [NSView] = [], editorParts: [NSView] = []
    private static let margin: CGFloat = 12

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.bar.cgColor }

    override func layout() {
        super.layout()
        // On whole pixels and never above the bar, whose height is what the picture leaves.
        let scale = window?.backingScaleFactor ?? 2
        line.frame = NSRect(x: 0, y: ((bounds.height - 1) * scale).rounded(.down) / scale, width: bounds.width, height: 1)
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true

        let buttons = PlayerControl.allCases.filter { !PlayerControl.onlyInMenu.contains($0) }.map { control in
            let button = ChromeButton(symbol: control.symbol, label: control.label)
            button.image = control.image(control.label)
            button.tag = control.rawValue
            (button.target, button.action) = (self, #selector(controlTapped))
            self.buttons[control] = button
            return button
        }
        (more.target, more.action) = (self, #selector(showMore))
        setFullscreen(false)
        status.onGrow = { [weak self] in self?.fit() }

        keys.segmentCount = 2
        keys.trackingMode = .selectOne
        keys.refusesFirstResponder = true
        (keys.target, keys.action) = (self, #selector(keysTapped))
        keys.setAccessibilityLabel(tr("Keys"))
        for (i, (symbol, help)) in [("keyboard", tr("Keys type")), ("gamecontroller", tr("Keys play"))].enumerated() {
            keys.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: help), forSegment: i)
            keys.setToolTip(help, forSegment: i)
        }
        setKeys(play: false)
        show(.stopped, detail: tr("Stopped"))

        let add = menuButton(tr("Add"), #selector(showAdd)), file = menuButton(tr("File"), #selector(showFile))
        let done = NSButton(title: tr("Done"), target: self, action: #selector(finish))
        done.keyEquivalent = "\r"
        done.bezelColor = .action
        if #available(macOS 26, *) { [add, file, done].forEach { $0.borderShape = .capsule } }
        hint.font = .preferredFont(forTextStyle: .callout)

        // Side by side without gaps, so that the pointer never falls between two of them.
        let phone = NSStackView(views: Array(buttons.prefix(3)))
        let tools = NSStackView(views: Array(buttons[3..<buttons.count - 1]) + [more, buttons.last!])
        for group in [phone, tools] { group.spacing = 0 }
        for group in [status, phone, tools] { group.setHuggingPriority(.defaultHigh, for: .horizontal) }
        (playerParts, editorParts) = ([phone, keys, tools], [add, file, hint, done])

        row.setViews([status, phone, add, file, hint], in: .leading)
        row.setViews([keys, tools, done], in: .trailing)
        row.spacing = 8
        // Never widens the window, not even for a moment before `fit`.
        row.setClippingResistancePriority(.defaultLow, for: .horizontal)
        row.translatesAutoresizingMaskIntoConstraints = false
        for view in [row, line] { addSubview(view) }
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.margin),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.margin),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        fit()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func menuButton(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        // Drawn from the symbol, because a symbol itself pushes the title off its line.
        let arrow = NSImage(systemSymbolName: "chevron.up", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
        button.image = arrow.map { arrow in NSImage(size: arrow.size, flipped: false) { arrow.draw(in: $0); return true } }
        button.image?.isTemplate = true
        button.imagePosition = .imageTrailing
        button.imageHugsTitle = true
        button.refusesFirstResponder = true
        return button
    }

    // MARK: Fitting

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        fit()
        super.resizeSubviews(withOldSize: oldSize)
    }

    /// A portrait phone is narrow. What does not fit moves into the menu, what matters least first,
    /// and comes back with the room.
    func fit() {
        func fits() -> Bool {
            let shown = row.views.filter { !$0.isHidden }.map(\.fittingSize.width)
            return shown.reduce(row.spacing * CGFloat(shown.count - 1), +) <= bounds.width - 2 * Self.margin
        }
        playerParts.forEach { $0.isHidden = isEditing }
        editorParts.forEach { $0.isHidden = !isEditing }
        if isEditing {
            if !hasControls || !fits() { hint.isHidden = true }
            return
        }
        buttons.values.forEach { $0.isHidden = false }
        if isUpright { PlayerControl.notUpright.forEach { buttons[$0]?.isHidden = true } }
        nameKeys(true)
        if !fits() { nameKeys(false) }
        for control in PlayerControl.givesWay where !fits() { buttons[control]?.isHidden = true }
    }

    private func nameKeys(_ isNamed: Bool) {
        for (i, name) in [tr("Type"), tr("Play")].enumerated() { keys.setLabel(isNamed ? name : "", forSegment: i) }
    }

    /// The picture is higher than it is wide.
    var isUpright = false { didSet { if isUpright != oldValue { fit() } } }

    // MARK: What it shows

    /// How the device is doing, and in numbers or words what the port does not say.
    func show(_ state: PortState, detail: String) {
        status.show(state, detail: detail)
        // These need a device that is up.
        for control in [PlayerControl.back, .home, .recents, .screenshot, .record, .rotate] { buttons[control]?.isEnabled = state == .running }
    }

    /// The game controls are being edited.
    var isEditing = false { didSet { fit() } }
    /// There is one to pick; until then the picture itself says what to do.
    var hasControls = false { didSet { if hasControls != oldValue { fit() } } }

    func setKeys(play: Bool) {
        keys.selectedSegment = play ? 1 : 0
        // Teal while they play, and a plain segment while they do what keys always do.
        keys.selectedSegmentBezelColor = play ? .action : .chosen
    }

    func setFullscreen(_ isOn: Bool) {
        // In a window the picture has a line of its own.
        line.isHidden = !isOn
        buttons[.fullscreen]?.show(symbol: isOn ? "arrow.down.right.and.arrow.up.left" : PlayerControl.fullscreen.symbol,
                                   label: isOn ? tr("Exit Full Screen") : PlayerControl.fullscreen.label, shortcut: isOn ? "Esc" : "⌃⌘F")
    }

    /// Recording since then, or not at all.
    func setRecording(since start: Date?) {
        status.recordingSince = start
        buttons[.record]?.show(symbol: start == nil ? PlayerControl.record.symbol : "stop.circle.fill",
                               label: start == nil ? PlayerControl.record.label : tr("Stop Recording"))
        fit()
    }

    // MARK: Actions

    @objc private func controlTapped(_ sender: NSButton) { PlayerControl(rawValue: sender.tag).map { onControl?($0) } }
    @objc private func keysTapped() { onKeys?(keys.selectedSegment == 1) }
    @objc private func finish() { onDone?() }
    @objc private func showMore() { open(moreMenu(), above: more) }
    @objc private func showAdd(_ sender: NSButton) { open(addMenu(), above: sender) }
    @objc private func showFile(_ sender: NSButton) { open(fileMenu(), above: sender) }

    /// What a click on it does now.
    func title(of control: PlayerControl) -> String { buttons[control]?.accessibilityLabel() ?? control.label }

    /// What the bar has no room for, and what is only used now and then.
    func moreMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ controls: [PlayerControl]) {
            if menu.numberOfItems > 0, !controls.isEmpty { menu.addItem(.separator()) }
            for control in controls {
                menu.add(title(of: control)) { [weak self] in self?.onControl?(control) }
                menu.items.last?.image = buttons[control]?.image ?? control.image(control.label)
                // Its button opens a menu, so here it is one.
                if control == .gameControls { menu.items.last?.submenu = controlsMenu() }
            }
        }
        add(PlayerControl.allCases.filter { buttons[$0]?.isHidden == true })
        add([.volumeUp, .volumeDown])
        add([.power, .shake])
        moreItems(menu)
        return menu
    }

    /// Opens a menu above one of the buttons, or above More if it is in there.
    func open(_ menu: NSMenu, at control: PlayerControl) {
        guard let button = buttons[control] else { return }
        open(menu, above: button.isHidden ? more : button)
    }

    private func open(_ menu: NSMenu, above button: NSView) {
        isMenuOpen = true
        defer { isMenuOpen = false }
        menu.popUp(positioning: nil, at: Self.place(of: menu.size, above: button), in: button)
    }

    /// The top left corner of a menu whose last item ends just above `view`. Buttons count from the top.
    static func place(of menu: NSSize, above view: NSView) -> NSPoint {
        let distance = menu.height + 6
        return NSPoint(x: 0, y: view.isFlipped ? -distance : view.bounds.height + distance)
    }
}

/// The port mark: lit while there is a picture, filling while the device starts, red while recording,
/// with the time that has passed. Pointing at it gives the picture's size and frame rate.
final class StatusMark: NSStackView, NSViewToolTipOwner {
    private let mark = NSHostingView(rootView: Port(state: .stopped))
    private let time = NSTextField(labelWithString: "")
    private var clock: Timer?
    /// The time got longer.
    var onGrow: (() -> Void)?
    private(set) var state = PortState.stopped
    private var detail = ""

    init() {
        super.init(frame: .zero)
        spacing = 6
        setViews([mark, time], in: .leading)
        time.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        time.isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityChildren([])
        heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `detail` says more than the mark does: numbers, or a reason.
    func show(_ state: PortState, detail: String) {
        let isNew = state != self.state
        (self.state, self.detail) = (state, detail)
        setAccessibilityLabel(words)
        if isNew { draw() }
    }

    private var words: String {
        guard state == .running else { return detail }
        return (recordingSince == nil ? tr("Running") : tr("Recording")) + " · " + detail
    }

    var recordingSince: Date? {
        didSet {
            clock?.invalidate()
            clock = nil
            if recordingSince != nil {
                let clock = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tellTime() } }
                // Also while a menu is open or the window is being resized.
                RunLoop.main.add(clock, forMode: .common)
                self.clock = clock
            }
            time.isHidden = recordingSince == nil
            setAccessibilityLabel(words)
            tellTime()
            draw()
        }
    }

    private func draw() { mark.rootView = Port(state: recordingSince == nil ? state : .running, light: recordingSince == nil ? .liveFill : .alarm) }

    private func tellTime() {
        guard let recordingSince else { return setAccessibilityValue(nil) }
        let old = time.stringValue
        time.stringValue = Self.clock(-recordingSince.timeIntervalSinceNow)
        setAccessibilityValue(time.stringValue)
        if old.count != time.stringValue.count { onGrow?() }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let passed = Duration.seconds(max(seconds, 0).rounded())
        return passed.formatted(.time(pattern: passed < .seconds(3600) ? .minuteSecond : .hourMinuteSecond))
    }

    override func layout() {
        super.layout()
        removeAllToolTips()
        addToolTip(bounds, owner: self, userData: nil)
    }

    /// Asked for when it is shown, so that numbers that change every second do not close it.
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String { words }
}
