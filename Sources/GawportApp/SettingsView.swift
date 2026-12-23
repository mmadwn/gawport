import AppKit
import GawportCore
import SwiftUI

/// ⌘, — choices that hold for every instance.
struct SettingsView: View {
    @State private var settings = GawportSettings.load()
    @State private var failure: String?
    @State private var isUpdating = false

    /// A picked binary stays listed even when it is not in an SDK.
    private var engines: [EngineBinary] {
        var list = EngineBinary.installed
        if let path = settings.enginePath, !list.contains(where: { $0.url.path == path }) {
            list.append(EngineBinary(url: URL(fileURLWithPath: path)))
        }
        return list
    }

    private var current: EngineBinary? {
        settings.enginePath.map { EngineBinary(url: URL(fileURLWithPath: $0)) } ?? EngineBinary.installed.first
    }

    var body: some View {
        Form {
            Section {
                Picker("Engine", selection: $settings.enginePath) {
                    Text("Newest installed").tag(String?.none)
                    Divider()
                    ForEach(engines, id: \.url) { engine in
                        Text(engine.label).tag(String?.some(engine.url.path))
                    }
                }
                LabeledContent("In use") {
                    if let current {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(current.label)
                            Text(current.url.path).font(.caption).foregroundStyle(.secondary)
                                .textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                        }
                    } else {
                        Text("None found").foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("Download Latest…") { isUpdating = true }
                    Button("Choose a local build…", action: choose)
                }
            } header: {
                Text("Android Emulator")
            } footer: {
                if let current, !current.isSupported {
                    Label("Version \(current.version ?? "") can crash while streaming. Gawport needs \(EngineBinary.minimumVersion) or later.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else {
                    Text("Changes apply the next time an instance boots.").foregroundStyle(.secondary)
                }
            }
            ImagesSection()
            Section {
                Toggle("Slow down instances in the background", isOn: $settings.slowsBackground)
            } header: {
                Text("Performance")
            } footer: {
                Text("Only the player in front runs at full speed. The others keep going on what is left of the Mac, so a game that has to stay fast in the background should not use this.")
                    .foregroundStyle(.secondary)
            }
            if let failure { Text(failure).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $isUpdating) {
            VStack(alignment: .trailing) {
                SetupView(only: ["emulator"]) { isUpdating = false }
                Button("Close") { isUpdating = false }.keyboardShortcut(.cancelAction)
            }
            .padding(24).frame(width: 600)
        }
        .onChange(of: settings) { new in
            do { try new.save(); failure = nil } catch { failure = error.localizedDescription }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.message = tr("Choose an emulator or qemu-system-aarch64 binary")
        if panel.runModal() == .OK, let url = panel.url { settings.enginePath = url.path }
    }
}
