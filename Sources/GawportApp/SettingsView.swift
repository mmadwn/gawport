import AppKit
import GawportCore
import SwiftUI

/// ⌘, — choices that hold for every instance.
struct SettingsView: View {
    @State private var settings = GawportSettings.load()
    @State private var failure: String?
    @State private var download: EngineDownload?

    private enum EngineDownload: String, Identifiable {
        case tested, latest
        var id: String { rawValue }
    }

    /// A picked binary stays listed even when it is not in an SDK.
    private var engines: [EngineBinary] {
        var list = EngineBinary.installed
        if let path = settings.enginePath, !list.contains(where: { $0.url.path == path }) {
            list.append(EngineBinary(url: URL(fileURLWithPath: path)))
        }
        return list
    }

    private var current: EngineBinary? {
        settings.enginePath.map { EngineBinary(url: URL(fileURLWithPath: $0)) } ?? EngineBinary.automatic
    }

    var body: some View {
        Form {
            // What everyone may want comes first, what developers want last.
            Section {
                Toggle("Slow down devices in the background", isOn: $settings.slowsBackground)
            } header: {
                SettingsTitle(tr("Performance"))
            } footer: {
                FormNote(tr("Only the device in front runs at full speed, and the others share what the Mac has left. Leave this off if a game has to stay fast in the background."))
            }
            Section {
                Toggle("Check for new versions", isOn: $settings.checksForUpdates)
            } header: {
                SettingsTitle(tr("Updates"))
            } footer: {
                FormNote(tr("Once a day, Gawport asks GitHub for the newest version. It sends nothing about you."))
            }
            ImagesSection()
            Section {
                Picker("Version", selection: $settings.enginePath) {
                    Text("Automatic").tag(String?.none)
                    Divider()
                    ForEach(engines, id: \.url) { Text(verbatim: $0.fullLabel).tag(String?.some($0.url.path)) }
                }
                LabeledContent("In use") {
                    Text(verbatim: current?.fullLabel ?? tr("None found")).foregroundStyle(.quiet).textSelection(.enabled).help(current?.url.path ?? "")
                }
                switch EngineBinary.wayBack(from: current) {
                case .use: Button("Use Tested Version") { settings.enginePath = nil }
                case .download: Button("Download Tested Version…") { download = .tested }
                case nil: EmptyView()
                }
                HStack {
                    Button("Download Latest…") { download = .latest }
                    Button("Choose Another…", action: choose)
                }
            } header: {
                SettingsTitle(tr("Android Emulator"))
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let current, !current.isSupported {
                        warning(tr("Version \(current.version ?? "") can crash while it shows a device. Gawport needs \(EngineBinary.minimumVersion) or later."))
                    } else if let current, current.isUntested {
                        warning(tr("Gawport was not tested with this version. If something does not work, go back to \(EngineBinary.testedVersion)."))
                    }
                    FormNote(tr("Google's program that your devices run on. Changes apply the next time a device starts."))
                }
            }
            if let failure { Text(failure).foregroundStyle(.alarm) }
        }
        .capsuleButtons()
        .formStyle(.grouped)
        .toggleStyle(.brandSwitch)
        .scrollContentBackground(.hidden)
        .background(StageGround())
        .toolbarBackground(.hidden, for: .windowToolbar)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(item: $download) { which in
            DownloadSheet(only: { which == .tested ? $0.engine : $0["emulator"] }) {
                // Whoever goes back to the tested one wants to use it.
                if which == .tested { settings.enginePath = nil }
            }
        }
        .onChange(of: settings) { new in
            do { try new.save(); failure = nil } catch { failure = error.localizedDescription }
        }
    }

    private func warning(_ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.alarm) }
            .font(.callout).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.message = tr("Choose the program “emulator” or “qemu-system-aarch64”.")
        if panel.runModal() == .OK, let url = panel.url { settings.enginePath = url.path }
    }
}

/// The ground of the other windows, below the title bar too. SwiftUI makes this window, and gives it the system's.
private struct StageGround: NSViewRepresentable {
    private final class Ground: NSView {
        override func viewDidMoveToWindow() {
            window?.titlebarAppearsTransparent = true
            window?.backgroundColor = .stage
        }
    }

    func makeNSView(context: Context) -> NSView { Ground() }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// What a part of the settings is about.
struct SettingsTitle: View {
    private let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.screenTitle).foregroundStyle(.primary) }
}

/// A row that opens the rows below it. `DisclosureGroup` did not answer a press by VoiceOver in a form,
/// and put its rows closer together than the form's own.
struct MoreRows: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    @Binding var isOpen: Bool

    var body: some View {
        Button { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { isOpen.toggle() } } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.quiet).rotationEffect(.degrees(isOpen ? 90 : 0))
                Text(title)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOpen ? tr("expanded") : tr("collapsed"))
    }
}

/// The small print under a part of a form. macOS makes it too pale to read.
struct FormNote: View {
    private let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.quiet).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
}
