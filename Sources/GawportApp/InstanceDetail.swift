import GawportCore
import SwiftUI
import UniformTypeIdentifiers

enum InstallableApp {
    static let types = AppPackage.extensions.compactMap { UTType(filenameExtension: $0) }

    static func filter(_ files: [URL]) -> [URL] {
        files.filter { AppPackage.extensions.contains($0.pathExtension.lowercased()) }
    }
}

extension NSPasteboard {
    var files: [URL] { readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] }
}

/// Where the device stands and how large: beside its apps when it is upright, above them when it is wide.
struct StagePlan {
    let isBeside: Bool
    let device: DeviceShape

    init(_ panel: CGSize, in area: CGSize) {
        isBeside = panel.height > panel.width * 1.2
        device = .onPort(panel, in: isBeside ? CGSize(width: area.width * 0.43, height: min(area.height, 720)) : CGSize(width: area.width, height: min(area.height * 0.42, 340)))
    }
}

struct InstanceDetail: View {
    @EnvironmentObject private var model: AppModel
    let instance: Instance
    let state: AppModel.Live
    /// What is held over it.
    @State var dropped: [URL]?
    @State private var showsDetails = false
    @State private var tab = Tab.apps
    @State private var filter = ""

    private enum Tab { case apps, device }
    private static let margin: CGFloat = 28, top: CGFloat = 8

    private var operation: AppModel.Operation? { model.operations[instance.id] }
    private var port: PortState { model.port(of: instance) }
    private var apps: [GuestApp] { model.apps(of: instance) }
    /// Its apps and settings can be used. From the click on Stop they cannot.
    private var isReady: Bool { state.isReady && operation?.kind != .stop }
    private var failure: LaunchFailure? { port == .failed || port == .asking ? state.life.failure : nil }

    var body: some View {
        GeometryReader { area in
            let panel = state.picture?.image.size ?? instance.panel
            let plan = StagePlan(panel, in: CGSize(width: area.size.width - 2 * Self.margin, height: area.size.height - Self.top - Self.margin))
            let layout = plan.isBeside ? AnyLayout(HStackLayout(alignment: .top, spacing: 36)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
            layout {
                // Another device takes the place at once. Only its own start and stop move it.
                stage(plan.device, panel).id(instance.id)
                    // A wide one has the whole width to itself, so it stands in the middle.
                    .frame(maxWidth: plan.isBeside ? nil : .infinity)
                VStack(alignment: .leading, spacing: 20) {
                    header(isBeside: plan.isBeside)
                    VStack(alignment: .leading, spacing: 12) {
                        bar
                        switch tab {
                        case .apps: AppGrid(instance: instance, apps: apps, isReady: isReady, filter: $filter).id(instance.id)
                        case .device: DeviceTab(instance: instance, isReady: isReady).id(instance.id)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, Self.margin)
            .padding(.top, Self.top)
        }
        .overlay {
            // Up into the empty strip below the toolbar, or its frame lies on the top of the device.
            if let dropped { DropHint(files: dropped).padding(.top, -Self.top) }
        }
        .dropDestination(for: URL.self) { files, _ in
            guard model.takesFiles(instance), !files.isEmpty else { return false }
            model.take(files, on: instance)
            return true
        } isTargeted: {
            // SwiftUI names the files only once they are let go.
            dropped = $0 && model.takesFiles(instance) ? NSPasteboard(name: .drag).files : nil
        }
        .toolbar {
            if #available(macOS 26, *) { ToolbarSpacer(.flexible) } else { ToolbarItem { Spacer() } }
            ToolbarItemGroup {
                Button { showsDetails.toggle() } label: { Label("Details", systemImage: "info.circle") }
                    .help("Details")
                    .popover(isPresented: $showsDetails, arrowEdge: .bottom) { DeviceDetails(instance: instance, life: state.life) }
                Menu { InstanceActions(model: model, instance: instance) } label: {
                    Label("Actions", systemImage: "ellipsis.circle")
                }
                // Or VoiceOver reads the name of the symbol.
                .accessibilityLabel("Actions")
                .help("More actions")
            }
        }
        .onChange(of: instance.id) { _ in filter = "" }
        .navigationTitle(instance.name)
        .modifier(NameOnStage())
    }

    // MARK: The device

    private func stage(_ device: DeviceShape, _ panel: CGSize) -> some View {
        Button { state.isRunning ? model.openPlayer(instance) : model.start(instance) } label: {
            // A new device has no picture yet, but the one it will start with is known.
            DeviceFrame(shape: device, picture: state.picture?.image ?? ScreenPicture.wallpaper(for: panel), state: port)
        }
        .buttonStyle(StageButton(word: state.isRunning ? tr("Open") : tr("Start")))
        .disabled(!state.isRunning && operation != nil)
        .accessibilityLabel(state.isRunning ? tr("Open \(instance.name)") : tr("Start \(instance.name)"))
        .accessibilityValue([model.word(for: instance), port.percent].compactMap { $0 }.joined(separator: ", "))
    }

    // MARK: Name, state and actions

    @ViewBuilder
    private func header(isBeside: Bool) -> some View {
        let name = VStack(alignment: .leading, spacing: 4) {
            DeviceTitle(name: instance.name)
            status.foregroundStyle(.quiet).lineLimit(2)
        }
        VStack(alignment: .leading, spacing: 16) {
            if isBeside {
                name
                if failure == nil { buttons }
            } else {
                HStack(alignment: .top, spacing: 24) {
                    name
                    Spacer(minLength: 0)
                    if failure == nil { buttons.fixedSize() }
                }
            }
            if failure == nil, let words = state.space.words {
                Label { Text(words).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: state.space.isCritical ? "exclamationmark.triangle.fill" : "externaldrive").accessibilityHidden(true)
                }
                .font(.callout).foregroundStyle(state.space.isCritical ? .alarm : .quiet)
            }
            if let failure { FailureNote(instance: instance, failure: failure, isRunning: state.isRunning) }
        }
    }

    @ViewBuilder
    private var status: some View {
        if let operation, operation.kind != .start {
            TimelineView(.periodic(from: operation.startedAt, by: 1)) { context in
                Text(verbatim: "\(operation.title) · \(shortTime(context.date.timeIntervalSince(operation.startedAt)))").monospacedDigit()
            }
        } else if let result = model.results[instance.id] {
            Text(result)
        } else if port.isFilling {
            TimelineView(.periodic(from: .now, by: 1)) { Text(state.life.startLine(now: $0.date)).monospacedDigit() }
        } else if port == .failed {
            Text(model.word(for: instance)).foregroundStyle(.alarm)
        } else if port == .asking {
            Text(model.word(for: instance)).foregroundStyle(.primary)
        } else if port == .running, state.life.lostState == true {
            Text("Running · started fresh, because the last state was not saved")
        } else {
            Text(model.word(for: instance))
        }
    }

    /// One primary action: whatever moves this device forward.
    private var buttons: some View {
        HStack(spacing: 8) {
            if state.isRunning, operation?.kind != .stop {
                Button("Open") { model.openPlayer(instance) }.primaryAction()
                Button("Stop") { model.stop(instance) }.disabled(operation != nil)
            } else {
                Button("Start") { model.start(instance) }.primaryAction().disabled(operation != nil)
            }
            if let operation, let cancel = operation.cancel {
                if operation.kind == .stop {
                    TimelineView(.periodic(from: operation.startedAt, by: 1)) { context in
                        if operation.offersForce(at: context.date) { Button("Force Stop…") { model.confirmation = .forceStop(instance) } }
                    }
                } else {
                    Button("Cancel") { model.cancel(instance) }.disabled(cancel.isSet)
                }
            }
        }
        .controlSize(.large)
    }

    // MARK: Tabs

    private var tabs: some View {
        Picker("Show", selection: $tab) {
            Text("Apps").tag(Tab.apps)
            Text("Device").tag(Tab.device)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize().tint(.chosen)
        // The groove that it lies in: on paper, a white segment alone would look like a gap.
        .padding(2).background(.groove, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var install: some View {
        Button("Install App…") { model.chooseAppToInstall(on: instance) }
            .lineLimit(1).fixedSize()
            .disabled(!isReady || operation != nil)
            .help(isReady ? tr("Install an app from a file") : tr("Start the device first"))
    }

    @ViewBuilder
    private var bar: some View {
        if tab == .device {
            tabs
        } else if apps.count > AppGrid.fewApps {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { tabs; Spacer(minLength: 16); FilterField(text: $filter).frame(width: 180); install }
                VStack(alignment: .leading, spacing: 12) {
                    tabsAndInstall
                    FilterField(text: $filter)
                }
            }
        } else {
            tabsAndInstall
        }
    }

    /// In the narrowest window, the longer words of a translation leave no room for the last one.
    private var tabsAndInstall: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { tabs; Spacer(minLength: 8); install }
            HStack(spacing: 0) { tabs; Spacer(minLength: 8); Button { model.chooseAppToInstall(on: instance) } label: { Label("Install App…", systemImage: "plus") }
                .labelStyle(.iconOnly).disabled(!isReady || operation != nil).help("Install App…") }
        }
    }
}

/// Two lines at most. The whole name is in the tooltip.
struct DeviceTitle: View {
    let name: String

    var body: some View {
        // A smaller size comes before leaving something out.
        Text(name).font(.deviceName).lineLimit(2).minimumScaleFactor(0.62).truncationMode(.middle)
            .frame(maxHeight: 2.6 * NSFont.preferredFont(forTextStyle: .largeTitle).pointSize).fixedSize(horizontal: false, vertical: true)
            .help(name).accessibilityAddTraits(.isHeader)
    }
}

/// Says what letting go does, over everything that takes the file.
struct DropHint: View {
    var files: [URL] = []

    /// Without any names it says both.
    var text: String {
        let apps = InstallableApp.filter(files).count
        if apps > 0, apps == files.count { return tr("Drop to install") }
        return apps == 0 && !files.isEmpty ? tr("Drop to copy to Downloads") : tr("Drop to install apps and copy other files to Downloads")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Text(verbatim: text).font(.screenTitle).multilineTextAlignment(.center).foregroundStyle(.white).padding(.horizontal, 22).padding(.vertical, 12)
            .background(.black.opacity(0.75), in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.action.opacity(0.12), in: shape)
            .overlay(shape.strokeBorder(.action, lineWidth: 3))
            .padding(6)
            .allowsHitTesting(false)
    }
}

private extension PortState {
    var isFilling: Bool { if case .filling = self { true } else { false } }
}

extension LifecycleSnapshot {
    /// "Starting · 12 s · usually 26 s"
    func startLine(now: Date) -> String {
        // Before the engine is launched, the times are those of the last start.
        let isLastStep = phase == .ready && milestones.bootCompletedAt.map { now.timeIntervalSince($0) < 60 } == true
        guard phase == .spawning || phase == .booting || isLastStep, let start = milestones.spawnedAt else { return tr("Starting") }
        let time = shortTime(now.timeIntervalSince(start))
        if lostState == true { return tr("Starting fresh, because the last state was not saved · \(time)") }
        return usualStart.map { tr("Starting · \(time) · usually \(shortTime($0))") } ?? tr("Starting · \(time)")
    }
}

/// The name stands large on the stage, so the toolbar does not repeat it where macOS allows that.
private struct NameOnStage: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.toolbar(removing: .title) } else { content }
    }
}

/// The picture of the device says what a click on it does.
private struct StageButton: ButtonStyle {
    let word: String
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                Text(word).font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.black.opacity(0.7), in: Capsule())
                    .opacity(isHovered && isEnabled ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

/// Why the last start failed, and the ways out that fit the reason.
private struct FailureNote: View {
    @EnvironmentObject private var model: AppModel
    let instance: Instance
    let failure: LaunchFailure
    let isRunning: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isRunning && failure.kind == .bootTimeout ? tr("Android was not ready after 4 minutes. It may still be starting, so open the device to see. If it does not go on, try again or start it fresh: apps and accounts stay.") : failure.reason)
                .foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            FailureButtons(failure: failure, isRunning: isRunning, actions: model.actions(for: instance)).disabled(model.isBusy(instance))
        }
    }
}

/// What developers ask for, out of everyone else's way.
struct DeviceDetails: View {
    let instance: Instance
    let life: LifecycleSnapshot

    var body: some View {
        let memory = ByteCountFormatter.string(fromByteCount: Int64(instance.memoryMB) << 20, countStyle: .memory)
        let rate = (try? InstancePreferences.load(instance).refreshRate) ?? 60
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
            row(tr("System"), SystemImage(id: instance.systemImage)?.title() ?? instance.systemImage)
            row(tr("Screen"), "\(instance.width) × \(instance.height), \(instance.dpi) dpi, \(rate) Hz")
            row(tr("Performance"), instance.cores == 1 ? tr("One core, \(memory) of memory") : tr("\(instance.cores) cores, \(memory) of memory"))
            if let last = life.starts?.last ?? life.milestones.seconds(from: life.milestones.spawnedAt, to: life.milestones.bootCompletedAt) {
                row(tr("Last start took"), shortTime(last))
            }
            row(tr("Android Emulator"), EngineBinary.current.map { $0.version ?? $0.label } ?? tr("None found"))
            row(tr("Serial number"), instance.serial)
        }
        .padding(20)
    }

    private func row(_ name: String, _ value: String) -> some View {
        GridRow {
            Text(name).foregroundStyle(.quiet).gridColumnAlignment(.trailing)
            Text(value).monospacedDigit().textSelection(.enabled)
        }
    }
}
