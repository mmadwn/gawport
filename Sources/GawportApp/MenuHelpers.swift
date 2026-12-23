import AppKit
import GawportCore

/// A menu item that runs a closure.
private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}

extension NSMenu {
    func add(_ title: String, isOn: Bool = false, _ run: @escaping () -> Void) {
        let item = ActionItem(title, run)
        item.state = isOn ? .on : .off
        addItem(item)
    }

    func addNote(_ text: String) {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        addItem(item)
    }

    /// A submenu of names, left out when there are none.
    func addMenu(_ title: String, items: [String], _ run: @escaping (String) -> Void) {
        guard !items.isEmpty else { return }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        items.forEach { name in menu.add(name) { run(name) } }
        item.submenu = menu
        addItem(item)
    }
}

extension NSAlert {
    /// Asks for one line of text; nil when cancelled.
    @MainActor
    static func ask(_ title: String, _ label: String, text: String = "") -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: text)
        field.placeholderString = label
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: tr("Save"))
        alert.addButton(withTitle: tr("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
