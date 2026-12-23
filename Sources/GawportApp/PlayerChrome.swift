import AppKit
import GawportCore

/// Rounded icon button with hover and press feedback for the player chrome.
final class ChromeButton: NSButton {
    private var tracking: NSTrackingArea?
    private var hovering = false

    init(symbol: String, label: String) {
        super.init(frame: .zero)
        show(symbol: symbol, label: label)
        imagePosition = .imageOnly
        // Keys belong to the guest, also after a click here.
        refusesFirstResponder = true
        isBordered = false
        bezelStyle = .regularSquare
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 30),
            heightAnchor.constraint(equalToConstant: 30),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(symbol: String, label: String) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        toolTip = label
        setAccessibilityLabel(label)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updateBackground()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updateBackground()
    }

    override func mouseDown(with event: NSEvent) {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        super.mouseDown(with: event)
        updateBackground()
    }

    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.4 }
    }

    private func updateBackground() {
        layer?.backgroundColor = hovering
            ? NSColor.white.withAlphaComponent(0.10).cgColor
            : NSColor.clear.cgColor
    }
}

enum PlayerControl: Int, CaseIterable {
    case back, home, recents, volumeDown, volumeUp, screenshot, record, power, rotate, gameControls, fullscreen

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
        case .gameControls: return tr("Game Controls")
        case .fullscreen: return tr("Fullscreen (⌃⌘F)")
        }
    }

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
        case .gameControls: return "gamecontroller"
        case .fullscreen: return "arrow.up.left.and.arrow.down.right"
        }
    }
}

/// Floating control strip over the video surface: instance identity on the
/// left, device controls in the middle, fullscreen on the right.
final class PlayerChrome: NSVisualEffectView {
    var onControl: ((PlayerControl) -> Void)?
    var onHover: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?

    private let nameLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let statusDot = NSView()
    private var buttons: [PlayerControl: ChromeButton] = [:]
    private let row = NSStackView()
    private let identity = NSStackView()
    private var groups: [NSStackView] = []
    /// What gives way to a narrow window, first to last.
    private static let givesWay: [[PlayerControl]] =
        [[.volumeDown, .volumeUp], [.power], [.rotate], [.screenshot], [.record], [.gameControls], [.fullscreen]]
    private let more = ChromeButton(symbol: "ellipsis.circle", label: tr("More controls"))
    private var isRecording = false

    init(name: String, detail: String) {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        translatesAutoresizingMaskIntoConstraints = false

        nameLabel.stringValue = name
        nameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        detailLabel.stringValue = detail
        detailLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        detailLabel.textColor = .secondaryLabelColor

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.layer?.backgroundColor = NSColor.systemGray.cgColor
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7),
        ])

        let text = NSStackView(views: [nameLabel, detailLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 0

        identity.setViews([statusDot, text], in: .leading)
        identity.orientation = .horizontal
        identity.alignment = .centerY
        identity.spacing = 8
        identity.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let nav = group([.back, .home, .recents])
        let sound = group([.volumeDown, .volumeUp])
        let tools = group([.gameControls, .screenshot, .record, .rotate, .power])
        let fullscreen = group([.fullscreen])

        groups = [nav, sound, tools, fullscreen]
        more.target = self
        more.action = #selector(showMore)

        row.setViews([identity, nav, sound, tools, more, fullscreen], in: .leading)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        // Never widens the window, not even for a moment before `fit`.
        row.setClippingResistancePriority(.defaultLow, for: .horizontal)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// A portrait phone is narrow. What does not fit into `width` moves into
    /// the More menu, what matters least first, and comes back with the room.
    func fit(into width: CGFloat) {
        func fits() -> Bool {
            let shown = row.views.filter { !$0.isHidden }.map(\.fittingSize.width)
            return shown.reduce(18 + row.spacing * CGFloat(shown.count - 1), +) <= width
        }
        func show(_ button: ChromeButton, _ isShown: Bool) {
            button.isHidden = !isShown
            for group in groups { group.isHidden = group.views.allSatisfy(\.isHidden) }
        }
        identity.isHidden = false
        buttons.values.forEach { show($0, true) }
        more.isHidden = true
        if !fits() { identity.isHidden = true }
        for controls in Self.givesWay where !fits() {
            more.isHidden = false
            controls.compactMap { buttons[$0] }.forEach { show($0, false) }
        }
        tintMore()
    }

    @objc private func showMore(_ sender: NSButton) {
        let menu = NSMenu()
        for group in groups where group.views.contains(where: \.isHidden) {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            for case let button as ChromeButton in group.views where button.isHidden {
                menu.add(button.toolTip ?? "") { [weak self] in self?.controlTapped(button) }
                menu.items.last?.image = button.image
            }
        }
        open(menu, above: sender)
    }

    private func isInMore(_ control: PlayerControl) -> Bool { buttons[control]?.isHidden == true }

    /// A recording has to be seen running, wherever its button went.
    private func tintMore() { more.contentTintColor = isRecording && isInMore(.record) ? .systemRed : nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    private func group(_ controls: [PlayerControl]) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        for control in controls {
            let button = ChromeButton(symbol: control.symbol, label: control.label)
            button.tag = control.rawValue
            button.target = self
            button.action = #selector(controlTapped(_:))
            buttons[control] = button
            stack.addArrangedSubview(button)
        }
        return stack
    }

    @objc private func controlTapped(_ sender: NSButton) {
        PlayerControl(rawValue: sender.tag).map { onControl?($0) }
    }

    func update(detail: String, streaming: Bool) {
        detailLabel.stringValue = detail
        statusDot.layer?.backgroundColor = (streaming ? NSColor.systemGreen
                                                      : NSColor.systemGray).cgColor
    }

    func setFullscreen(_ active: Bool) {
        buttons[.fullscreen]?.show(
            symbol: active ? "arrow.down.right.and.arrow.up.left" : PlayerControl.fullscreen.symbol,
            label: active ? tr("Exit Fullscreen (Esc)") : PlayerControl.fullscreen.label)
    }

    func setRecording(_ isOn: Bool) {
        buttons[.record]?.show(symbol: isOn ? "stop.circle.fill" : PlayerControl.record.symbol,
                               label: isOn ? tr("Stop Recording") : PlayerControl.record.label)
        buttons[.record]?.contentTintColor = isOn ? .systemRed : nil
        isRecording = isOn
        tintMore()
    }

    /// Opens a menu above one of the buttons, or above More if it is in there.
    func open(_ menu: NSMenu, at control: PlayerControl) {
        guard let button = buttons[control] else { return }
        open(menu, above: isInMore(control) ? more : button)
    }

    private func open(_ menu: NSMenu, above button: NSView) {
        // The menu blocks until it closes; the controls stay under it.
        onHover?(true)
        defer { onHover?(false) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: menu.size.height + 8 + button.bounds.height), in: button)
    }

    func setGameControls(on: Bool) {
        buttons[.gameControls]?.show(symbol: on ? "gamecontroller.fill" : "gamecontroller",
                                     label: on ? tr("Game Controls: on, keys play") : tr("Game Controls: off, keys type"))
        buttons[.gameControls]?.contentTintColor = on ? .controlAccentColor : nil
    }
}
