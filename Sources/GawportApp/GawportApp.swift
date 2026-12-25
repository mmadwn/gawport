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

        Window("About Gawport", id: "about") { AboutView() }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            // Only the app's own menu opens it.
            .commandsRemoved()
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
    /// A device is a window, and never a tab. This also takes Show Tab Bar out of the menu.
    func applicationWillFinishLaunching(_ notification: Notification) { NSWindow.allowsAutomaticWindowTabbing = false }

    /// SwiftUI opens the window once the app is active, which a binary started
    /// from a shell is not. Finder starts it from launchd and activates it.
    func applicationDidFinishLaunching(_ notification: Notification) {
        if getppid() != 1 { NSApp.activate(ignoringOtherApps: true) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

private struct GawportCommands: Commands {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Gawport") { openWindow(id: "about") }
            CheckForUpdates(model: model, updates: model.updates)
        }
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
        // The bar of a device's window, for whoever has no pointer: keys pressed there belong to Android.
        CommandMenu("Controls") {
            let player = model.currentPlayer
            Group {
                ForEach([[.back, .home, .recents], [.rotate, .volumeUp, .volumeDown, .power, .shake], [.screenshot, .record]] as [[PlayerControl]], id: \.self) { group in
                    ForEach(group, id: \.self) { control in
                        Button(player?.view.chrome.title(of: control) ?? control.label) { player?.perform(control) }
                    }
                    Divider()
                }
                Button("Edit Game Controls") { player?.toggleControlsEditor() }.keyboardShortcut("k")
                Button("Switch Keys Between Playing and Typing") { player?.toggleKeys() }.keyboardShortcut("k", modifiers: [.command, .shift])
                // Macros and what the keys look like.
                Button("Macros and More…") { player?.perform(.gameControls) }
            }
            .disabled(player == nil)
        }
        CommandGroup(before: .toolbar) {
            Button("Show Device in Full Screen") { model.currentPlayer?.toggleFullscreen() }
                .keyboardShortcut("f", modifiers: [.command, .control]).disabled(model.currentPlayer == nil)
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Report a Problem…") { NSWorkspace.shared.open(Support.newIssue) }
            Button("Copy System Details") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Support.systemDetails(version: AppVersion.installed?.description ?? "?"), forType: .string)
            }
        }
    }
}
