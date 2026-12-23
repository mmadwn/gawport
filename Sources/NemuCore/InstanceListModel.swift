import Foundation

/// One sidebar row, derived once so the table and the detail pane agree.
public struct InstanceRow: Equatable, Sendable {
    public let id: String
    public let name: String
    public let meta: String
    public let running: Bool

    public init(instance: Instance) {
        id = instance.id
        name = instance.name
        meta = "\(instance.width)×\(instance.height) · \(instance.cores)c · \(instance.memoryMB) MB"
        running = instance.isRunning
    }
}

/// Shared state between the instance sidebar and the detail pane: the list,
/// the selected instance, and the derived rows. The controller renders; it
/// no longer keeps a second copy of the selection.
public final class InstanceListModel {
    private let provider: () -> [Instance]
    public private(set) var selectedID: String?
    public var onChange: (() -> Void)?

    public init(provider: @escaping () -> [Instance] = { InstanceStore.shared.all }) {
        self.provider = provider
    }

    public var instances: [Instance] { provider() }
    public var rows: [InstanceRow] { instances.map(InstanceRow.init(instance:)) }

    public var selected: Instance? {
        guard let selectedID else { return nil }
        return instances.first { $0.id == selectedID }
    }

    /// Results that arrive later belong on screen only while this holds.
    public func isSelected(_ id: String) -> Bool { selectedID == id }

    public func rowIndex(of id: String) -> Int? {
        instances.firstIndex { $0.id == id }
    }

    public func select(_ id: String?) {
        guard id != selectedID else { return }
        selectedID = id
        onChange?()
    }

    /// Re-reads the store, keeps a valid selection, and falls back to the first
    /// instance when the previous one is gone (or nothing was selected).
    public func reload() {
        let list = instances
        if let selectedID, list.contains(where: { $0.id == selectedID }) {
            // Keep the selection; still notify so detail shows fresh data.
        } else {
            selectedID = list.first?.id
        }
        onChange?()
    }
}
