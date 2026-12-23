import GawportCore
import SwiftUI

/// Everything that can be done to an instance, for the menu bar, the toolbar
/// and the sidebar's context menu.
struct InstanceActions: View {
    @ObservedObject var model: AppModel
    let instance: Instance

    var body: some View {
        let state = model.state(of: instance), isBusy = model.isBusy(instance)
        let isStopped = !state.isRunning && !isBusy
        let isReady = state.isRunning && state.life.phase == .ready && !isBusy

        if state.isRunning {
            Button("Open Player") { model.openPlayer(instance) }.keyboardShortcut("o")
            Button("Stop") { model.stop(instance) }.disabled(isBusy)
            Button("Force Stop…") { model.confirmation = .forceStop(instance) }.disabled(isBusy)
        } else {
            Button("Boot") { model.boot(instance) }.keyboardShortcut("b").disabled(isBusy)
            Button("Cold Boot") { model.boot(instance, cold: true) }.disabled(isBusy)
        }
        Menu("Boot from Snapshot") {
            ForEach(state.snapshots, id: \.name) { snapshot in
                Button(snapshot.label) { model.boot(instance, snapshot: snapshot.name) }
                    .disabled(!snapshot.fitsHardware)
            }
        }
        .disabled(!isStopped || state.snapshots.isEmpty)
        Divider()
        Button("Install App…") { model.chooseAppToInstall(on: instance) }.disabled(!isReady)
        Button("Save Snapshot…") { model.sheet = .saveSnapshot(instance) }
            .keyboardShortcut("s", modifiers: [.command, .shift]).disabled(!isReady)
        Menu("Delete Snapshot") {
            ForEach(state.snapshots, id: \.name) { snapshot in
                Button(snapshot.label) { model.confirmation = .deleteSnapshot(instance, snapshot.name) }
            }
        }
        // The engine's console deletes them, because they also live in its disks.
        .disabled(!isReady || state.snapshots.isEmpty)
        Button("Free Up Memory and Storage") { model.freeUp(instance) }.disabled(!isReady)
        Divider()
        Button("Hardware…") { model.sheet = .hardware(instance) }.keyboardShortcut("i").disabled(!isStopped)
        Button("Rename…") { model.sheet = .rename(instance) }.keyboardShortcut("r")
        Button("Duplicate…") { model.sheet = .clone(instance) }.keyboardShortcut("d").disabled(!isStopped)
        Button("Back Up…") { model.backUp(instance) }.disabled(!isStopped)
        Button("Show Log") { model.showLog(instance) }.keyboardShortcut("l")
        Divider()
        Button("Delete…", role: .destructive) { model.confirmation = .delete(instance) }.disabled(isBusy)
    }
}
