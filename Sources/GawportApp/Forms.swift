import GawportCore
import SwiftUI

/// A new device, or the hardware of one that is there. Raw numbers only show
/// once someone asks for them.
struct InstanceForm: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let instance: Instance?

    @State private var name = ""
    @State private var draft = HardwareDraft(.standard)
    @State private var driver = GraphicsDriver.automatic
    @State private var image = Engine.playImage
    @State private var images: [SystemImage] = []
    @State private var storage = 16
    /// The room that each size would need.
    @State private var rooms: [Int: Room] = [:]
    @State private var showsAdvanced: Bool
    @State private var customScreen = false
    @State private var customPower = false
    @State private var failure: String?
    @State private var isWorking = false

    init(instance: Instance?, showsAdvanced: Bool = false) {
        self.instance = instance
        _showsAdvanced = State(initialValue: showsAdvanced)
    }

    /// "preset 720p", "device pixel_9", or "" for numbers of one's own.
    private var screen: Binding<String> {
        Binding {
            if customScreen { return "" }
            if let preset = draft.preset { return "preset " + preset.name }
            return DeviceModel.all.first { draft.shows($0) }.map { "device " + $0.id } ?? ""
        } set: { choice in
            customScreen = choice.isEmpty
            if let preset = ResolutionPreset.all.first(where: { choice == "preset " + $0.name }) { draft.preset = preset }
            if let device = DeviceModel.all.first(where: { choice == "device " + $0.id }) { draft.show(device) }
        }
    }

    private var profile: Binding<PerformanceProfile?> {
        Binding { customPower ? nil : PerformanceProfile.allCases.first { draft.has($0) } } set: { choice in
            customPower = choice == nil
            if let choice { draft.apply(choice) }
        }
    }

    private var panel: CGSize {
        CGSize(width: Double(draft.width) ?? 720, height: Double(draft.height) ?? 1600)
    }

    var body: some View {
        VStack(spacing: 0) {
            heading
            Form {
                Section {
                    if instance == nil {
                        TextField("Name", text: $name)
                        Picker("System", selection: $image) {
                            ForEach(images, id: \.id) { Text(verbatim: $0.title(among: images)).tag($0.id) }
                        }
                    }
                    Picker("Screen", selection: screen) {
                        ForEach(ResolutionPreset.all, id: \.name) { Text(verbatim: $0.title).tag("preset " + $0.name) }
                        Divider()
                        ForEach(DeviceModel.all, id: \.id) { Text(verbatim: $0.title).tag("device " + $0.id) }
                        Divider()
                        Text("Custom").tag("")
                    }
                    if screen.wrappedValue.isEmpty {
                        number("Width", $draft.width, InstancePreferences.widthRange)
                        number("Height", $draft.height, InstancePreferences.heightRange)
                        number("Density (DPI)", $draft.dpi, InstancePreferences.dpiRange)
                    }
                    if instance == nil {
                        Picker("Storage", selection: $storage) {
                            ForEach(Engine.storageSizes, id: \.self) { size in
                                // The chosen one has too little only if all have, and then the note says it.
                                Text(verbatim: Self.title(ofStorage: size, size == storage ? nil : rooms[size])).tag(size).selectable(fits(size))
                            }
                        }
                        // Before macOS 14 an item of a picker cannot be switched off.
                        .onChange(of: storage) { if !fits($0) { storage = Room.usualStorage } }
                        // Somebody may have made room meanwhile.
                        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in lookForRoom() }
                    }
                    Picker("Performance", selection: profile) {
                        ForEach(PerformanceProfile.allCases, id: \.self) { Text($0.title).tag(PerformanceProfile?.some($0)) }
                        Divider()
                        Text("Custom").tag(PerformanceProfile?.none)
                    }
                    if profile.wrappedValue == nil {
                        number("CPU cores", $draft.cores, InstancePreferences.coreRange)
                        number("Memory (MB)", $draft.memoryMB, InstancePreferences.memoryRange)
                    }
                } footer: {
                    if let profile = profile.wrappedValue { FormNote(profile.explanation) }
                }
                if let short {
                    Label(short.words, systemImage: "exclamationmark.triangle.fill").foregroundStyle(hasRoom ? .quiet : .alarm)
                } else if let words = instance == nil ? rooms[storage]?.limit(of: storage) : nil {
                    FormNote(words)
                }
                Section {
                    MoreRows(title: tr("Advanced"), isOpen: $showsAdvanced)
                    if showsAdvanced {
                        Picker("Refresh rate", selection: $draft.refreshRate) {
                            ForEach(InstancePreferences.refreshRates, id: \.self) { Text(verbatim: "\($0) Hz").tag($0) }
                        }
                        Picker("Graphics driver", selection: $driver) {
                            ForEach(GraphicsDriver.allCases, id: \.self) { Text($0.title).tag($0).selectable($0.isAvailable()) }
                        }
                        // Before macOS 14 an item of a picker cannot be switched off.
                        .onChange(of: driver) { if !$0.isAvailable() { driver = .automatic } }
                    }
                } footer: {
                    if showsAdvanced { FormNote(driver.explanation) }
                }
                if let failure { Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.alarm) }
            }
            .formStyle(.grouped)
            HStack {
                if isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(instance == nil ? tr("Create and Start") : tr("Save Changes"), action: save)
                    .primaryAction().keyboardShortcut(.defaultAction).disabled(isWorking || !hasRoom)
            }
            .padding(16)
        }
        .capsuleButtons()
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            if let instance {
                draft = HardwareDraft((try? InstancePreferences.load(instance)) ?? .standard)
                // Also what it boots with when its own is not available.
                driver = instance.graphicsDriver.flatMap { $0.isAvailable() ? $0 : nil } ?? .automatic
            } else {
                name = Self.freeName(among: model.instances)
                images = SystemImage.installed
                image = images.first?.id ?? Engine.playImage
                storage = Room.usualStorage
                lookForRoom()
            }
        }
    }

    private func fits(_ storageGB: Int) -> Bool { rooms[storageGB]?.isEnough ?? true }
    private var hasRoom: Bool { fits(Engine.storageSizes[0]) }
    /// Nothing fits, or only less than a device usually gets.
    private var short: Room? { [Engine.storageSizes[0], 16].first { !fits($0) }.flatMap { rooms[$0] } }

    static func title(ofStorage size: Int, _ room: Room?) -> String {
        guard let room, !room.isEnough else { return "\(size) GB" }
        return tr("\(size) GB (needs \(room.neededGB) GB free, you have \(room.freeGB) GB)")
    }

    private func lookForRoom() {
        rooms = Dictionary(uniqueKeysWithValues: Engine.storageSizes.map { ($0, Room.toCreate(storageGB: $0)) })
        if !fits(storage) { storage = Room.usualStorage }
    }

    /// What the form is about, and the shape that is chosen in it.
    private var heading: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(instance.map { tr("Hardware for \($0.name)") } ?? tr("New Device")).font(.screenTitle).lineLimit(3)
                if instance != nil {
                    FormNote(tr("The next start takes longer and begins fresh. Snapshots only work with the hardware they were saved with."))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            // Nobody has typed a whole number yet, or one that no screen has.
            if panel.width >= 100, panel.height >= 100 {
                SmallDevice(panel: panel, picture: ScreenPicture.wallpaper(for: panel, side: 160)).frame(width: 56, height: 56).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 20).padding(.top, 20)
    }

    /// "Phone", then "Phone 2": a name that somebody might keep.
    static func freeName(among devices: [Instance]) -> String {
        let taken = Set(devices.map(\.name)), name = tr("Phone")
        return taken.contains(name) ? (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) }! : name
    }

    /// The allowed range is part of the label, before anyone gets it wrong.
    private func number(_ title: LocalizedStringKey, _ text: Binding<String>, _ range: ClosedRange<Int>) -> some View {
        TextField(text: text) {
            Text(title)
            Text(verbatim: "\(range.lowerBound)–\(range.upperBound)").foregroundStyle(.quiet)
        }
    }

    private func save() {
        failure = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let hardware = try draft.parsed()
                if let instance {
                    try model.updateHardware(of: instance, to: hardware, driver: driver)
                } else {
                    try await model.create(name: name, hardware: hardware, driver: driver, image: image, storageGB: storage)
                }
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func selectable(_ isSelectable: Bool) -> some View {
        if #available(macOS 14, *) { selectionDisabled(!isSelectable) } else { self }
    }
}

private extension PerformanceProfile {
    var title: String {
        switch self {
        case .economy: return tr("Economy")
        case .balanced: return tr("Balanced")
        case .high: return tr("High")
        }
    }

    var explanation: String {
        switch self {
        case .economy: return tr("For several devices at once. Uses 2 cores and 2 GB of memory.")
        case .balanced: return tr("For most apps and games. Uses 4 cores and 4 GB of memory.")
        case .high: return tr("For one demanding game. Uses more cores and memory, and runs at up to 120 frames per second.")
        }
    }
}

private extension GraphicsDriver {
    var title: String {
        switch self {
        case .automatic: return tr("Automatic")
        case .kosmickrisp: return isAvailable() ? tr("KosmicKrisp") : tr("KosmicKrisp (needs macOS 26)")
        case .moltenvk: return tr("MoltenVK")
        }
    }

    var explanation: String {
        switch self {
        case .automatic: return tr("Automatic is right for almost everyone. Change it only if a game does not start or shows wrong colors.")
        case .kosmickrisp: return tr("KosmicKrisp runs more games. It needs macOS 26.")
        case .moltenvk: return tr("MoltenVK is faster on very large screens, but some newer games do not start with it.")
        }
    }
}

/// Asks for one line of text and keeps it on screen when it is refused.
struct NameForm: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let label: String
    let action: String
    var note: String?
    @State var text = ""
    let submit: (String) throws -> Void
    @State private var failure: String?

    init(title: String, label: String, action: String, note: String? = nil, text: String = "",
         submit: @escaping (String) throws -> Void) {
        (self.title, self.label, self.action, self.note, self.submit) = (title, label, action, note, submit)
        _text = State(initialValue: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.screenTitle).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            TextField(label, text: $text).onSubmit(run)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.alarm)
            } else if let note {
                Text(note).font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action, action: run).primaryAction().keyboardShortcut(.defaultAction)
            }
        }
        .capsuleButtons()
        .padding(20)
        .frame(width: 360)
    }

    private func run() {
        do {
            try submit(text)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
