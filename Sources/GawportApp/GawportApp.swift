import AppKit
import GawportCore
import SwiftUI

public struct GawportApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = AppModel()

    public init() {}

    public var body: some Scene {
        Window("Gawport", id: "main") {
            MainView()
                .environmentObject(model)
                .frame(minWidth: 760, minHeight: 480)
                .onAppear(perform: openRequestedPlayer)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.restorePriorities()
                }
        }
        .defaultSize(width: 1020, height: 680)
        .commands { GawportCommands(model: model) }

        Settings { SettingsView() }
    }

    /// `GawportApp --player <name>` goes straight to one instance.
    private func openRequestedPlayer() {
        let arguments = CommandLine.arguments
        guard let i = arguments.firstIndex(of: "--player"), i + 1 < arguments.count,
              let instance = try? InstanceStore.shared.find(arguments[i + 1]) else { return }
        model.selection = instance.id
        model.openPlayer(instance)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// SwiftUI opens the window once the app is active, which a binary started
    /// from a shell is not. Finder starts it from launchd and activates it.
    func applicationDidFinishLaunching(_ notification: Notification) {
        if getppid() != 1 { NSApp.activate(ignoringOtherApps: true) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

private struct GawportCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Device…") { model.sheet = .create }.keyboardShortcut("n").disabled(model.needsSetup)
            Button("Restore from Backup…") { model.chooseBackupToRestore() }.disabled(model.isRestoring || model.needsSetup)
        }
        CommandMenu("Device") {
            if let instance = model.selected {
                InstanceActions(model: model, instance: instance)
            }
            Divider()
            Button("Empty Deleted Devices from Trash…") { model.confirmation = .emptyTrash }
        }
        CommandGroup(before: .toolbar) {
            Button("Edit Game Controls") { model.currentPlayer?.toggleControlsEditor() }.keyboardShortcut("k")
            Button("Switch Keys Between Playing and Typing") { model.currentPlayer?.toggleKeys() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button("Toggle Player Full Screen") {
                model.currentPlayer?.toggleFullscreen()
            }
            .keyboardShortcut("f", modifiers: [.command, .control])
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Report a Problem…") { NSWorkspace.shared.open(Support.newIssue) }
            Button("Copy System Details") {
                let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Support.systemDetails(version: version), forType: .string)
            }
        }
    }
}
