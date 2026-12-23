import GawportCore
import SwiftUI
import UniformTypeIdentifiers

enum InstallableApp {
    static let types = AppPackage.extensions.compactMap { UTType(filenameExtension: $0) }

    static func filter(_ files: [URL]) -> [URL] {
        files.filter { AppPackage.extensions.contains($0.pathExtension.lowercased()) }
    }
}

struct InstanceDetail: View {
    @EnvironmentObject private var model: AppModel
    let instance: Instance
    let state: AppModel.Live
    @State private var isDropTarget = false
    @State private var tab = Tab.apps

    private enum Tab { case apps, device }

    private var operation: AppModel.Operation? { model.operations[instance.id] }
    private var isReady: Bool { state.isRunning && state.life.phase == .ready }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if let failure = state.life.failure, state.life.phase == .failed { FailureNote(instance: instance, failure: failure) }
            HStack(alignment: .top, spacing: 20) {
                preview
                VStack(spacing: 12) {
                    Picker("Show", selection: $tab) {
                        Text("Apps").tag(Tab.apps)
                        Text("Device").tag(Tab.device)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    switch tab {
                    case .apps: AppList(instance: instance, apps: state.apps, isReady: isReady)
                    case .device: DeviceTab(instance: instance, isReady: isReady)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(20)
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2).padding(6)
            }
        }
        .dropDestination(for: URL.self) { files, _ in
            guard isReady, operation == nil, !files.isEmpty else { return false }
            model.take(files, on: instance)
            return true
        } isTargeted: { isDropTarget = $0 && isReady }
        .toolbar {
            ToolbarItem {
                Menu { InstanceActions(model: model, instance: instance) } label: {
                    Label("Actions", systemImage: "ellipsis.circle")
                }
                .help("More actions")
            }
        }
        .navigationTitle("Gawport")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(instance.name).font(.title).fontWeight(.semibold).lineLimit(1)
                status.foregroundStyle(.secondary).lineLimit(1)
                Text(verbatim: "\(instance.serial) · \(EngineBinary.current?.label ?? tr("no engine"))")
                    .font(.caption).foregroundStyle(.tertiary).textSelection(.enabled)
            }
            Spacer()
            buttons
        }
    }

    @ViewBuilder
    private var status: some View {
        if let operation {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                TimelineView(.periodic(from: operation.startedAt, by: 1)) { context in
                    Text(verbatim: "\(operation.title) · \(Int(context.date.timeIntervalSince(operation.startedAt))) s")
                        .monospacedDigit()
                }
            }
        } else if let result = model.results[instance.id] {
            Text(result)
        } else if state.isRunning, state.life.phase != .failed, !isReady {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                TimelineView(.periodic(from: .now, by: 1)) { Text(state.life.statusLine(now: $0.date)).monospacedDigit() }
            }
        } else {
            Text(isReady ? state.life.statusLine() : state.isRunning ? tr("running") : tr("stopped"))
        }
    }

    /// One primary action: whatever moves this instance forward.
    @ViewBuilder
    private var buttons: some View {
        if let operation {
            if operation.cancel != nil {
                Button("Cancel") { model.cancel(instance) }.disabled(operation.cancel?.isSet == true)
            }
        } else if state.isRunning {
            Button("Stop") { model.stop(instance) }
            Button("Open Player") { model.openPlayer(instance) }.buttonStyle(.borderedProminent)
        } else {
            Button("Boot") { model.boot(instance) }.buttonStyle(.borderedProminent)
        }
    }

    private var preview: some View {
        let shape = CGSize(width: instance.width, height: instance.height)
        return ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color.black)
            if let data = state.preview, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                (state.isRunning ? Text("Starting…") : Text("Stopped")).foregroundStyle(.white.opacity(0.5))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.1)))
        .aspectRatio(shape, contentMode: .fit)
        .frame(maxWidth: shape.width > shape.height ? 480 : 340, maxHeight: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: shape.width < shape.height, vertical: false)
        .onTapGesture { if state.isRunning { model.openPlayer(instance) } }
        .accessibilityLabel(state.isRunning ? tr("Screen of \(instance.name)") : tr("Stopped"))
        .accessibilityAddTraits(.isButton)
    }
}

/// Why the last boot failed, and the ways out that fit the reason.
private struct FailureNote: View {
    @EnvironmentObject private var model: AppModel
    let instance: Instance
    let failure: LaunchFailure

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 6) {
                Text(failure.title).fontWeight(.medium)
                Text(failure.message).font(.callout).foregroundStyle(.secondary)
                    .textSelection(.enabled).lineLimit(4)
                HStack {
                    ForEach(failure.recovery, id: \.self) { recovery in
                        switch recovery {
                        case .retry: Button("Try Again") { model.boot(instance) }
                        case .coldBoot: Button("Cold Boot") { model.boot(instance, cold: true) }
                        case .openLog: Button("Show Log") { model.showLog(instance) }
                        }
                    }
                }
                .disabled(model.isBusy(instance))
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct AppList: View {
    @EnvironmentObject private var model: AppModel
    let instance: Instance
    let apps: [String]
    let isReady: Bool
    @State private var selected: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                (apps.isEmpty ? Text("Apps") : Text("Apps · \(apps.count)")).font(.headline)
                Spacer()
                Button("Install App…") { model.chooseAppToInstall(on: instance) }
                    .disabled(!isReady || model.isBusy(instance))
            }
            if apps.isEmpty {
                (isReady ? Text("No apps installed yet. Drop an APK here, or open the Play Store in the player.")
                         : Text("Boot the instance to see its apps."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .multilineTextAlignment(.center)
            } else {
                List(apps, id: \.self, selection: $selected) { app in
                    HStack {
                        Text(app).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Open") { model.launch(app, on: instance) }.controlSize(.small)
                    }
                    .contextMenu { actions(for: app) }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .frame(minWidth: 220, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func actions(for app: String) -> some View {
        let chosen = GawportSettings.load().frameRates[app]
        Button("Open") { model.launch(app, on: instance) }
        Button("Close") { model.closeApp(app, on: instance) }
        Picker("Frame Rate", selection: Binding { chosen } set: { model.setFrameRate($0, of: app, on: instance) }) {
            Text("Match Display").tag(Int?.none)
            ForEach(Engine.frameRates(at: (try? InstancePreferences.load(instance).refreshRate) ?? 60), id: \.self) { Text(verbatim: "\($0) FPS").tag(Int?.some($0)) }
        }
        Divider()
        Button("Uninstall…", role: .destructive) { model.confirmation = .uninstall(instance, app) }
    }
}
