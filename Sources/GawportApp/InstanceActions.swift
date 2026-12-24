import GawportCore
import SwiftUI

/// Everything that can be done to a device, for the menu bar, the toolbar
/// and the sidebar's context menu.
struct InstanceActions: View {
    @ObservedObject var model: AppModel
    let instance: Instance

    var body: some View {
        let state = model.state(of: instance), isBusy = model.isBusy(instance)
        let isStopped = !state.isRunning && !isBusy
        let isReady = state.isReady && !isBusy

        // The engine's own, from the last stop, is not one that somebody saved.
        let snapshots = state.snapshots.filter { $0.name != Engine.quickBoot }

        // One key for whatever the main button does.
        if state.isRunning {
            Button("Open") { model.openPlayer(instance) }.keyboardShortcut("o")
            Button("Stop") { model.stop(instance) }.disabled(isBusy)
            // Also for a stop that takes too long.
            Button("Force Stop…") { model.confirmation = .forceStop(instance) }.disabled(isBusy && model.operations[instance.id]?.kind != .stop)
        } else {
            Button("Start") { model.start(instance) }.keyboardShortcut("o").disabled(isBusy)
            Button("Start Fresh") { model.start(instance, cold: true) }.disabled(isBusy)
        }
        Menu("Start from Snapshot") {
            ForEach(snapshots, id: \.name) { snapshot in
                Button(snapshot.label) { model.start(instance, snapshot: snapshot.name) }
                    .disabled(!snapshot.fitsHardware)
            }
        }
        .disabled(!isStopped || snapshots.isEmpty)
        Divider()
        Button("Install App…") { model.chooseAppToInstall(on: instance) }.disabled(!isReady)
        Button("Save Snapshot…") { model.sheet = .saveSnapshot(instance) }
            .keyboardShortcut("s", modifiers: [.command, .shift]).disabled(!isReady)
        Menu("Delete Snapshot") {
            ForEach(snapshots, id: \.name) { snapshot in
                Button(snapshot.label) { model.confirmation = .deleteSnapshot(instance, snapshot.name) }
            }
        }
        // The engine's console deletes them, because they also live in its disks.
        .disabled(!isReady || snapshots.isEmpty)
        Button("Use Gawport's Home Screen…") { model.confirmation = .useHome(instance) }.disabled(!isReady)
        Button("Use Gawport's Wallpaper") { model.useWallpaper(on: instance) }.disabled(!isReady)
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
