import GawportCore
import SwiftUI

struct MainView: View {
    @EnvironmentObject private var model: AppModel
    @State private var columns = NavigationSplitViewVisibility.automatic

    var body: some View {
        Group {
            // Nothing to pick from yet, so there is no sidebar.
            if model.needsSetup { FirstRunView(setup: model.setup) } else { devices }
        }
        .capsuleButtons()
        .background(Visibility { model.isSeen = $0 })
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .create: InstanceForm(instance: nil)
            case .hardware(let instance): InstanceForm(instance: instance)
            case .rename(let instance):
                NameForm(title: tr("Rename \(instance.name)"), label: tr("Name"), action: tr("Rename"), text: instance.name) {
                    try model.rename(instance, to: $0)
                }
            case .clone(let instance):
                NameForm(title: tr("Duplicate \(instance.name)"), label: tr("Name"), action: tr("Duplicate"),
                         note: tr("The copy has the same apps and accounts, but no snapshots."),
                         text: tr("\(instance.name) copy")) { model.clone(instance, named: $0) }
            case .saveSnapshot(let instance):
                NameForm(title: tr("Save a snapshot of \(instance.name)"), label: tr("Snapshot name"), action: tr("Save"),
                         note: tr("Use letters, digits, dots, dashes and underscores. You can start the device from it later.")) {
                    model.saveSnapshot(of: instance, name: try Engine.validateSnapshotName($0))
                }
            }
        }
        .confirmationDialog(model.confirmation?.title ?? "", isPresented: isConfirming, presenting: model.confirmation) { question in
            Button(question.action, role: question.isDestructive ? .destructive : nil) { model.confirm(question) }
            // The one that macOS adds has another word for it in Indonesian.
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
        .alert(model.problem?.title ?? "", isPresented: hasProblem, presenting: model.problem) { _ in
            Button("OK") {}
        } message: { Text($0.message) }
        .background(UpdateAnswer(updates: model.updates))
    }

    private var devices: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar().navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            Group {
                if let instance = model.selected {
                    InstanceDetail(instance: instance, state: model.state(of: instance))
                } else {
                    NoDevices()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.stage)
            .toolbarBackground(.hidden, for: .windowToolbar)
        }
        // The notice is at the foot of the sidebar.
        .onReceive(model.updates.$isOpen) { if $0 { columns = .all } }
    }

    private var isConfirming: Binding<Bool> {
        Binding { model.confirmation != nil } set: { if !$0 { model.confirmation = nil } }
    }

    private var hasProblem: Binding<Bool> {
        Binding { model.problem != nil } set: { if !$0 { model.problem = nil } }
    }
}

extension AppModel.Confirmation {
    var title: String {
        switch self {
        case .delete(let instance): return tr("Delete \(instance.name)?")
        case .forceStop(let instance): return tr("Force \(instance.name) to stop?")
        case .stopUnsaved(let instance, _): return tr("Stop \(instance.name) without saving its state?")
        case .startAgain(let instance, _): return tr("Start \(instance.name) again?")
        case .deleteSnapshot(_, let name): return tr("Delete snapshot \(name)?")
        case .uninstall(let instance, let app): return tr("Uninstall \(app.name) from \(instance.name)?")
        case .useHome(let instance): return tr("Use Gawport's home screen on \(instance.name)?")
        case .emptyTrash: return tr("Permanently delete the devices in the Trash?")
        }
    }

    /// It takes something away for good. Whoever only gets something is not warned in red.
    var isDestructive: Bool { if case .useHome = self { false } else { true } }

    /// The button that does it.
    var action: String {
        switch self {
        case .delete: return tr("Move to Trash")
        case .forceStop: return tr("Force Stop")
        case .stopUnsaved: return tr("Stop Without Saving")
        case .startAgain(_, let isFresh): return isFresh ? tr("Start Fresh") : tr("Start Again")
        case .deleteSnapshot: return tr("Delete Snapshot")
        case .uninstall: return tr("Uninstall")
        case .useHome: return tr("Use Home Screen")
        case .emptyTrash: return tr("Delete Permanently")
        }
    }

    var message: String {
        switch self {
        case .delete:
            return tr("Its apps, accounts and saved games go to the Trash with it. You can undo this for one minute.")
        case .forceStop:
            return tr("Whatever is open on it and not saved is lost. Its apps, accounts and snapshots stay.")
        case .stopUnsaved(_, let room): return room.unsaved
        case .startAgain:
            return tr("Android on it may still be running, and ends without saving. Whatever is open on it is lost. Its apps, accounts and snapshots stay.")
        case .deleteSnapshot: return tr("The device itself stays as it is. You cannot undo this.")
        case .uninstall: return tr("What the app has saved on this device is deleted with it. You cannot undo this.")
        case .useHome(let instance): return GuestHome.whatGoesOff(on: instance)
        case .emptyTrash: return tr("Their apps, accounts and saved games cannot be restored after this. Everything else in the Trash stays.")
        }
    }
}

private struct NoDevices: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let panel = FirstDevice.Shape.phone.panel
        VStack(spacing: 0) {
            // It gives way in a low window, and the words do not.
            GeometryReader { area in
                DeviceFrame(shape: .onPort(panel, in: area.size), picture: HomeScreen.image(for: panel), state: .stopped)
                    .frame(width: area.size.width, height: area.size.height)
            }
            .frame(maxHeight: 260).accessibilityHidden(true)
            Text("No devices yet").font(.screenTitle).padding(.top, 28)
            Text("A device is an Android phone or tablet in a window on your Mac, with its own apps and accounts.")
                .foregroundStyle(.quiet).multilineTextAlignment(.center).frame(maxWidth: 340).padding(.top, 8)
            Button("New Device…") { model.sheet = .create }
                .primaryAction().controlSize(.large).keyboardShortcut(.defaultAction).padding(.top, 24)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Gawport")
    }
}

private struct Sidebar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            devices
            // Below the list and not on it, where rows would show around it.
            footer
            UpdateRow(updates: model.updates)
        }
        .toolbar {
            Button { model.sheet = .create } label: { Label("New Device", systemImage: "plus") }
                .help("New device")
        }
    }

    private var devices: some View {
        List(selection: Binding { model.selection } set: { if $0 != nil { model.selection = $0 } }) {
            Section {
                ForEach(model.instances) { instance in
                    DeviceRow(instance: instance, picture: model.state(of: instance).picture, port: model.port(of: instance), word: model.word(for: instance),
                              isSelected: instance.id == model.selection)
                        .contextMenu { InstanceActions(model: model, instance: instance) }
                }
            } header: {
                Text("Devices").foregroundStyle(.quiet)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if model.isRestoring {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Restoring a backup…")
            }
            .padding(10)
        } else if let record = model.deleted {
            Divider()
            HStack {
                Text("Deleted \(record.instance.name)").lineLimit(1).truncationMode(.middle).help(record.instance.name)
                Spacer()
                Button("Undo") { model.undoDelete() }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}

private struct DeviceRow: View {
    let instance: Instance
    let picture: ScreenPicture?
    let port: PortState
    let word: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            // A new device has the wallpaper that it will start with.
            SmallDevice(panel: picture?.image.size ?? instance.panel, picture: picture?.small ?? ScreenPicture.wallpaper(for: instance.panel, side: 96),
                        light: ScreenLight(port))
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                // Names often differ at their end: "Pixel", "Pixel 2".
                // In a colour of ours: macOS fades the names of a list while another window is in front, and
                // then they were paler than what is said about them.
                Text(instance.name).lineLimit(1).truncationMode(.middle).foregroundStyle(Color(nsColor: .labelColor))
                Text(word).font(.callout).lineLimit(1).foregroundStyle(isSelected ? Color(nsColor: .labelColor) : .quiet)
            }
            Spacer(minLength: 4)
            Port(state: port, light: isSelected ? .live : .liveFill, edge: isSelected ? .quiet : .portEdge).accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .background(OwnSelection())
        .listRowBackground(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? Color.chosenRow : .clear).padding(.horizontal, 10))
        .help(instance.name)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Tells whether the window can be seen: it is open, not minimized, and not behind others.
private struct Visibility: NSViewRepresentable {
    let changed: (Bool) -> Void

    final class Watcher: NSView {
        var changed: (Bool) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            NotificationCenter.default.removeObserver(self)
            if let window { NotificationCenter.default.addObserver(self, selector: #selector(look), name: NSWindow.didChangeOcclusionStateNotification, object: window) }
            look()
        }
        @objc private func look() {
            let isSeen = window?.occlusionState.contains(.visible) == true
            // Not in the middle of drawing the window.
            DispatchQueue.main.async { [changed] in changed(isSeen) }
        }
    }

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.changed = changed }
}

/// Takes the system's highlight, which is in the system's colour, off the list that it lies in. Choosing
/// with the mouse, the keyboard or VoiceOver, and the menu of a row, stay the list's. The list also has the
/// keyboard when the window opens: left to macOS, the filter of the apps took it, with a ring around it.
private struct OwnSelection: NSViewRepresentable {
    final class Finder: NSView {
        override func viewDidMoveToWindow() { quiet() }
        func quiet() {
            var view = superview
            while let next = view, !(next is NSTableView) { view = next.superview }
            (view as? NSTableView)?.selectionHighlightStyle = .none
            window?.initialFirstResponder = view
        }
    }

    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.quiet() }
}

extension Instance {
    var panel: CGSize { CGSize(width: width, height: height) }
}

extension AppModel {
    /// The state of a device in one word.
    func word(for instance: Instance) -> String {
        let life = state(of: instance).life
        switch port(of: instance) {
        case .running: return tr("Running")
        case .filling: return tr("Starting")
        case .asking: return tr("Needs your permission")
        case .failed: return life.failure?.kind == .died ? tr("Ended unexpectedly") : tr("Could not start")
        case .stopped:
            if operations[instance.id]?.kind == .stop || life.phase == .stopping { return tr("Stopping") }
            return life.milestones.spawnedAt == nil ? tr("New") : tr("Stopped")
        }
    }
}
