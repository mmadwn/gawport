import AppKit
import GawportCore
import SwiftUI

/// The apps of a device as its launcher shows them. The ones somebody installed come first.
struct AppGrid: View {
    @EnvironmentObject private var model: AppModel
    let instance: Instance
    let apps: [GuestApp]
    let isReady: Bool
    @Binding var filter: String
    @State private var selected: GuestApp.ID?
    @FocusState private var isFocused: Bool

    /// As many as can be found with a look.
    static let fewApps = 12
    private static let tile: CGFloat = 92, icon: CGFloat = 60

    /// By name or package, in both groups.
    static func groups(_ apps: [GuestApp], matching filter: String) -> (own: [GuestApp], system: [GuestApp]) {
        let words = filter.trimmingCharacters(in: .whitespaces)
        let found = words.isEmpty ? apps : apps.filter { $0.name.localizedStandardContains(words) || $0.package.localizedStandardContains(words) }
        return (found.filter { !$0.isSystem }, found.filter(\.isSystem))
    }

    var body: some View {
        // A filter that nobody can see must not hide anything.
        let filter = apps.count > Self.fewApps ? filter : ""
        let (own, system) = Self.groups(apps, matching: filter)
        if model.isListingApps(of: instance) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Reading the apps…").foregroundStyle(.quiet)
            }
            .padding(.top, 8)
        } else if apps.isEmpty {
            note(isReady ? tr("No apps yet. Drop an APK file here, or open the device and get apps from the Play Store.")
                 : tr("Its apps appear here once the device has started."))
        } else if own.isEmpty, system.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                note(tr("No app matches “\(filter)”."))
                Button("Clear Filter") { self.filter = "" }
            }
        } else {
            GeometryReader { area in grid(own, system, in: area.size.width) }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 380, alignment: .leading).padding(.top, 8)
    }

    // MARK: Tiles

    private func grid(_ own: [GuestApp], _ system: [GuestApp], in width: CGFloat) -> some View {
        // Icons, not their wider tiles, line up with the text above.
        let bleed = (Self.tile - Self.icon) / 2, room = width + 2 * bleed
        let columns = max(Int((room + 4) / (Self.tile + 4)), 1)
        let gap = columns > 1 ? min((room - CGFloat(columns) * Self.tile) / CGFloat(columns - 1), 20) : 0
        let items = Array(repeating: GridItem(.fixed(Self.tile), spacing: gap, alignment: .top), count: columns)
        return ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if own.isEmpty, filter.isEmpty, isReady {
                        note(tr("Drop an APK file here to install it, or get apps from the Play Store.")).padding(.horizontal, bleed)
                    }
                    if !own.isEmpty { LazyVGrid(columns: items, alignment: .leading, spacing: 12) { ForEach(own, content: tile) } }
                    if !own.isEmpty, !system.isEmpty { Text("Came with Android").foregroundStyle(.quiet).accessibilityAddTraits(.isHeader).padding(.horizontal, bleed) }
                    if !system.isEmpty { LazyVGrid(columns: items, alignment: .leading, spacing: 12) { ForEach(system, content: tile) } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 28)
            }
            .focusable()
            .focused($isFocused)
            .modifier(OwnFocusRing())
            .onMoveCommand { move($0, own, system, columns, scroller) }
            .background {
                // Return opens the app that the arrow keys are on.
                Button("Open") { (own + system).first { $0.id == selected }.map { model.open($0, on: instance) } }
                    .keyboardShortcut(.return, modifiers: []).disabled(!isFocused || selected == nil).opacity(0).accessibilityHidden(true)
            }
            .onChange(of: isFocused) { if $0, selected == nil { selected = (own + system).first?.id } }
        }
        .frame(width: room)
        .offset(x: -bleed)
    }

    private func tile(_ app: GuestApp) -> some View {
        Button { model.open(app, on: instance) } label: {
            VStack(spacing: 6) {
                AppIcon(app: app, instance: instance).frame(width: Self.icon, height: Self.icon).opacity(isReady ? 1 : 0.85)
                // A package has no spaces to break at, so it may break after each dot.
                Text(verbatim: app.name == app.package ? app.name.replacingOccurrences(of: ".", with: ".\u{200B}") : app.name)
                    .font(.callout).foregroundStyle(isReady ? Color.primary : .quiet)
                    .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            .padding(.vertical, 8).padding(.horizontal, 2)
        }
        .buttonStyle(TileStyle(isSelected: isFocused && selected == app.id))
        .focusable(false)
        .contextMenu { menu(for: app) }
        .help(isReady ? app.name : tr("Starts \(instance.name) and opens \(app.name)"))
        .accessibilityLabel(app.name)
        .accessibilityHint(isReady ? "" : tr("The device starts first, then the app opens"))
        .accessibilityAddTraits(isFocused && selected == app.id ? .isSelected : [])
        .id(app.id)
    }

    enum Action { case open, close, frameRate, copyPackage, uninstall }

    /// What can be done with an app. Android refuses a frame rate for anything that is not a game.
    /// It is offered when nobody knows, which is without the helper or with one that does not say.
    static func actions(for app: GuestApp, isReady: Bool) -> [Action] {
        guard isReady else { return [.open, .copyPackage] }
        return [.open, .close] + (app.isGame == false ? [] : [.frameRate]) + [.copyPackage] + (app.isSystem ? [] : [.uninstall])
    }

    private func menu(for app: GuestApp) -> some View {
        ForEach(Self.actions(for: app, isReady: isReady), id: \.self) { action in
            switch action {
            case .open: Button("Open") { model.open(app, on: instance) }
            case .close: Button("Close") { model.closeApp(app, on: instance) }
            case .frameRate:
                let chosen = GawportSettings.load().frameRates[app.package]
                Picker("Frame Rate", selection: Binding { chosen } set: { model.setFrameRate($0, of: app.package, on: instance) }) {
                    Text("Match Display").tag(Int?.none)
                    ForEach(Engine.frameRates(at: (try? InstancePreferences.load(instance).refreshRate) ?? 60), id: \.self) { Text(verbatim: "\($0) FPS").tag(Int?.some($0)) }
                }
            case .copyPackage:
                Divider()
                Button("Copy Package Name") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(app.package, forType: .string)
                }
            case .uninstall:
                Divider()
                Button("Uninstall…", role: .destructive) { model.confirmation = .uninstall(instance, app) }
            }
        }
    }

    // MARK: Keyboard

    private func move(_ direction: MoveCommandDirection, _ own: [GuestApp], _ system: [GuestApp], _ columns: Int, _ scroller: ScrollViewProxy) {
        let step: GridStep
        switch direction {
        case .left: step = .left
        case .right: step = .right
        case .up: step = .up
        case .down: step = .down
        @unknown default: return
        }
        let all = own + system, now = all.firstIndex { $0.id == selected } ?? 0
        guard !all.isEmpty else { return }
        selected = all[step.from(now, groups: [own.count, system.count], columns: columns)].id
        scroller.scrollTo(selected)
    }
}

/// The arrow keys in a grid of groups, each of which begins a row of its own.
enum GridStep {
    case left, right, up, down

    /// Stays where it is at an edge.
    func from(_ index: Int, groups: [Int], columns: Int) -> Int {
        // The first place of every row, over all groups.
        var rows: [Range<Int>] = [], start = 0
        for count in groups {
            for first in stride(from: 0, to: count, by: columns) { rows.append(start + first..<start + min(first + columns, count)) }
            start += count
        }
        guard let row = rows.firstIndex(where: { $0.contains(index) }) else { return index }
        switch self {
        case .left: return max(index - 1, 0)
        case .right: return min(index + 1, start - 1)
        case .up, .down:
            let next = self == .up ? row - 1 : row + 1
            guard rows.indices.contains(next) else { return index }
            return min(rows[next].lowerBound + index - rows[row].lowerBound, rows[next].upperBound - 1)
        }
    }
}

/// The icon fills its square. The shape is the same for every app; without an icon it holds the first letter.
private struct AppIcon: View {
    let app: GuestApp
    let instance: Instance

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            if let icon = AppIcons.icon(of: app, on: instance) {
                Image(nsImage: icon).resizable().interpolation(.high).clipShape(shape)
            } else {
                shape.fill(.screenOff)
                Text(verbatim: app.name.first.map { String($0).localizedUppercase } ?? "").font(.screenTitle).foregroundStyle(.quiet)
            }
            shape.strokeBorder(.ring, lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

private struct TileStyle: ButtonStyle {
    let isSelected: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        configuration.label
            .background(.primary.opacity(isHovered ? 0.06 : 0), in: shape)
            .overlay { if isSelected { shape.strokeBorder(.action, lineWidth: 3) } }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }
}

/// The ring is around the app that the arrow keys are on, not around all of them.
private struct OwnFocusRing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14, *) { content.focusEffectDisabled() } else { content }
    }
}

/// The search field of macOS, which SwiftUI only offers in toolbars.
struct FilterField: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = tr("Filter apps")
        field.setAccessibilityLabel(tr("Filter apps"))
        field.delegate = context.coordinator
        // The button that clears the field says so by its action only.
        (field.target, field.action) = (context.coordinator, #selector(Coordinator.changed))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { changed(field) }
        }
        @objc func changed(_ field: NSSearchField) { text.wrappedValue = field.stringValue }
    }
}
