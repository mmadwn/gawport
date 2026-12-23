import GawportCore
import SwiftUI

struct MainView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            if model.needsSetup {
                ScrollView { SetupView(setup: model.setup) { model.setupFinished() }.padding(32) }.frame(maxWidth: .infinity)
            } else if let instance = model.selected {
                InstanceDetail(instance: instance, state: model.state(of: instance))
            } else {
                EmptyDetail()
            }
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
                         note: tr("The copy has the same apps and accounts. Snapshots are not copied."),
                         text: tr("\(instance.name) copy")) { model.clone(instance, named: $0) }
            case .saveSnapshot(let instance):
                NameForm(title: tr("Save a snapshot of \(instance.name)"), label: tr("Snapshot name"), action: tr("Save"),
                         note: tr("Letters, digits, dots, dashes and underscores. You can boot from it later.")) {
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
        case .forceStop(let instance): return tr("Force stop \(instance.name)?")
        case .deleteSnapshot(_, let name): return tr("Delete snapshot \(name)?")
        case .uninstall(let instance, let app): return tr("Uninstall \(app) from \(instance.name)?")
        case .emptyTrash: return tr("Permanently delete Gawport's items in the Trash?")
        }
    }

    var message: String {
        switch self {
        case .delete:
            return tr("Its disk moves to the Trash and stays there until you empty it.")
        case .forceStop:
            return tr("The engine is killed without saving, so the next boot is a cold boot. Named snapshots are kept.")
        case .deleteSnapshot: return tr("Its saved state is removed permanently.")
        case .uninstall: return tr("The app's data in this instance is removed with it.")
        case .emptyTrash: return tr("The disks of deleted instances cannot be restored after this. Other files stay.")
        }
    }
}

private struct EmptyDetail: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "iphone.gen3").font(.system(size: 40, weight: .light)).foregroundStyle(.secondary)
            Text("No instances yet").font(.title2)
            Text("An instance is one Android phone with its own apps and storage.").foregroundStyle(.secondary)
            Button("New Instance…") { model.sheet = .create }.controlSize(.large).keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Sidebar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List(selection: Binding { model.selection } set: { if $0 != nil { model.selection = $0 } }) {
            Section("Instances") {
                ForEach(model.instances) { instance in
                    InstanceRowView(instance: instance, state: model.state(of: instance),
                                    isBusy: model.isBusy(instance))
                        .contextMenu { InstanceActions(model: model, instance: instance) }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if model.isRestoring {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Restoring backup…")
                }
                .padding(10)
            } else if let record = model.deleted {
                HStack {
                    Text("Deleted \(record.instance.name)").lineLimit(1)
                    Spacer()
                    Button("Undo") { model.undoDelete() }
                }
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .padding(10)
            }
        }
        .toolbar {
            Button { model.sheet = .create } label: { Label("New Instance", systemImage: "plus") }
                .help("New instance").disabled(model.needsSetup)
        }
    }
}

private struct InstanceRowView: View {
    let instance: Instance
    let state: AppModel.Live
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(state: state, isBusy: isBusy)
            VStack(alignment: .leading, spacing: 2) {
                Text(instance.name).fontWeight(.medium).lineLimit(1)
                Text(verbatim: "\(instance.width)×\(instance.height) · " + tr("\(instance.cores) cores") + " · \(instance.memoryMB) MB")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Color carries the state, and the tooltip and VoiceOver say it in words.
struct StatusDot: View {
    let state: AppModel.Live
    let isBusy: Bool

    private var look: (Color, String) {
        if isBusy || [.spawning, .booting].contains(state.life.phase) && state.isRunning { return (.orange, tr("Busy")) }
        if state.isRunning { return (.green, tr("Running")) }
        return state.life.phase == .failed ? (.red, tr("Failed")) : (.secondary.opacity(0.5), tr("Stopped"))
    }

    var body: some View {
        Circle().fill(look.0).frame(width: 8, height: 8).help(look.1).accessibilityLabel(look.1)
    }
}
