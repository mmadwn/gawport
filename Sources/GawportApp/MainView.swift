import GawportCore
import SwiftUI

struct MainView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            // Nothing to pick from yet, so there is no sidebar.
            if model.needsSetup { FirstRunView(setup: model.setup) } else { devices }
        }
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
        .confirmationDialog(model.confirmation?.title ?? "", isPresented: isConfirming, presenting: model.confirmation) {
            confirmButton(for: $0)
        } message: { Text($0.message) }
        .alert(model.problem?.title ?? "", isPresented: hasProblem, presenting: model.problem) { _ in
            Button("OK") {}
        } message: { Text($0.message) }
    }

    private var devices: some View {
        NavigationSplitView {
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
    }

    private var isConfirming: Binding<Bool> {
        Binding { model.confirmation != nil } set: { if !$0 { model.confirmation = nil } }
    }

    private var hasProblem: Binding<Bool> {
        Binding { model.problem != nil } set: { if !$0 { model.problem = nil } }
    }

    @ViewBuilder
    private func confirmButton(for confirmation: AppModel.Confirmation) -> some View {
        switch confirmation {
        case .delete(let instance):
            Button("Move to Trash", role: .destructive) { model.delete(instance) }
        case .forceStop(let instance):
            Button("Force Stop", role: .destructive) { model.stop(instance, discard: true) }
        case .deleteSnapshot(let instance, let name):
            Button("Delete Snapshot", role: .destructive) { model.deleteSnapshot(name, of: instance) }
        case .uninstall(let instance, let app):
            Button("Uninstall", role: .destructive) { model.uninstall(app, from: instance) }
        case .emptyTrash:
            Button("Delete Permanently", role: .destructive) { model.emptyTrash() }
        }
    }
}

private extension AppModel.Confirmation {
    var title: String {
        switch self {
        case .delete(let instance): return tr("Delete \(instance.name)?")
        case .forceStop(let instance): return tr("Force \(instance.name) to stop?")
        case .deleteSnapshot(_, let name): return tr("Delete snapshot \(name)?")
        case .uninstall(let instance, let app): return tr("Uninstall \(app.name) from \(instance.name)?")
        case .emptyTrash: return tr("Permanently delete the devices in the Trash?")
        }
    }

    var message: String {
        switch self {
        case .delete:
            return tr("Its apps, accounts and saved games go to the Trash with it. You can undo this for one minute.")
        case .forceStop:
            return tr("Whatever is open on it and not saved is lost. Its apps, accounts and snapshots stay.")
        case .deleteSnapshot: return tr("The device itself stays as it is. You cannot undo this.")
        case .uninstall: return tr("What the app has saved on this device is deleted with it. You cannot undo this.")
        case .emptyTrash: return tr("Their apps, accounts and saved games cannot be restored after this. Everything else in the Trash stays.")
        }
    }
}

private struct NoDevices: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Port(state: .stopped, size: CGSize(width: 340, height: 26))
                .accessibilityHidden(true)
            Text("No devices yet").font(.screenTitle).padding(.top, 32)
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
        List(selection: Binding { model.selection } set: { if $0 != nil { model.selection = $0 } }) {
            Section {
                ForEach(model.instances) { instance in
                    DeviceRow(instance: instance, picture: model.state(of: instance).picture, port: model.port(of: instance), word: model.word(for: instance))
                        .contextMenu { InstanceActions(model: model, instance: instance) }
                }
            } header: {
                Text("Devices").foregroundStyle(.quiet)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if model.isRestoring {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Restoring a backup…")
                }
                .padding(10)
            } else if let record = model.deleted {
                HStack {
                    Text("Deleted \(record.instance.name)").lineLimit(1).truncationMode(.middle).help(record.instance.name)
                    Spacer()
                    Button("Undo") { model.undoDelete() }
                }
                .padding(10)
                // Solid, because rows scroll by behind it.
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.ring))
                .padding(10)
            }
        }
        .toolbar {
            Button { model.sheet = .create } label: { Label("New Device", systemImage: "plus") }
                .help("New device")
        }
    }
}

private struct DeviceRow: View {
    let instance: Instance
    let picture: ScreenPicture?
    let port: PortState
    let word: String

    var body: some View {
        HStack(spacing: 8) {
            DeviceScreen(panel: picture?.image.size ?? instance.panel, picture: picture?.small, light: ScreenLight(port))
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                // Names often differ at their end: "Pixel", "Pixel 2".
                Text(instance.name).lineLimit(1).truncationMode(.middle)
                status.font(.callout).lineLimit(1)
            }
            Spacer(minLength: 4)
            Port(state: port).accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .help(instance.name)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        if #available(macOS 14, *) {
            OnSelection { Text(word).foregroundStyle($0 ? .white : .quiet) }
        } else {
            Text(word).foregroundStyle(.secondary)
        }
    }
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
        case .failed: return life.failure?.kind == .adbUnavailable && state(of: instance).isRunning ? tr("Needs your permission") : tr("Did not start")
        case .stopped:
            if operations[instance.id]?.kind == .stop || life.phase == .stopping { return tr("Stopping") }
            return life.milestones.spawnedAt == nil ? tr("New") : tr("Stopped")
        }
    }
}
