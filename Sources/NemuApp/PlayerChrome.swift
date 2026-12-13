import AppKit

/// Rounded icon button with hover and press feedback for the player chrome.
final class ChromeButton: NSButton {
    private var tracking: NSTrackingArea?
    private var hovering = false

    init(symbol: String, label: String) {
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        imagePosition = .imageOnly
        isBordered = false
        bezelStyle = .regularSquare
        toolTip = label
        setAccessibilityLabel(label)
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

/// Floating control strip over the video surface: instance identity on the
/// left, device controls in the middle, fullscreen on the right.
final class PlayerChrome: NSVisualEffectView {
    var onControl: ((Int) -> Void)?
    var onFullscreen: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?

    private let nameLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let statusDot = NSView()
    private var fullscreenButton: ChromeButton?
    private var controls: [ChromeButton] = []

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

        let identity = NSStackView(views: [statusDot, text])
        identity.orientation = .horizontal
        identity.alignment = .centerY
        identity.spacing = 8
        identity.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let nav = group([("arrow.left", "Back", 158),
                         ("house", "Home", 102),
                         ("square.on.square", "Recents", 580)])
        let sound = group([("speaker.minus", "Volume Down", 114),
                           ("speaker.plus", "Volume Up", 115)])
        let tools = group([("camera", "Screenshot", -1),
                           ("power", "Power", -2),
                           ("rotate.right", "Rotate", -3)])

        let fullscreen = ChromeButton(symbol: "arrow.up.left.and.arrow.down.right",
                                      label: "Fullscreen")
        fullscreen.target = self
        fullscreen.action = #selector(fullscreenTapped)
        fullscreenButton = fullscreen

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        let row = NSStackView(views: [
            identity, spacer,
            nav, separator(),
            sound, separator(),
            tools, separator(),
            fullscreen,
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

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

    private func group(_ specs: [(String, String, Int)]) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        for (symbol, label, tag) in specs {
            let button = ChromeButton(symbol: symbol, label: label)
            button.tag = tag
            button.target = self
            button.action = #selector(controlTapped(_:))
            controls.append(button)
            stack.addArrangedSubview(button)
        }
        return stack
    }

    private func separator() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: 18),
        ])
        return line
    }

    @objc private func controlTapped(_ sender: NSButton) {
        onControl?(sender.tag)
    }

    @objc private func fullscreenTapped() {
        onFullscreen?()
    }

    func update(detail: String, streaming: Bool) {
        detailLabel.stringValue = detail
        statusDot.layer?.backgroundColor = (streaming ? NSColor.systemGreen
                                                      : NSColor.systemGray).cgColor
    }

    func setFullscreen(_ active: Bool) {
        fullscreenButton?.image = NSImage(
            systemSymbolName: active ? "arrow.down.right.and.arrow.up.left"
                                     : "arrow.up.left.and.arrow.down.right",
            accessibilityDescription: active ? "Exit Fullscreen" : "Fullscreen")
        fullscreenButton?.toolTip = active ? "Exit fullscreen (Esc)" : "Fullscreen (⌃⌘F)"
        fullscreenButton?.setAccessibilityLabel(active ? "Exit Fullscreen" : "Fullscreen")
    }
}
