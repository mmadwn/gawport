import NemuCore
import SwiftUI

/// Hardware of a new instance, or of an existing one.
struct InstanceForm: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let instance: Instance?

    @State private var name = ""
    @State private var draft = HardwareDraft(.standard)
    @State private var driver = GraphicsDriver.automatic
    @State private var image = Engine.playImage
    @State private var images: [SystemImage] = []
    /// Nil uses the numbers below instead of a real phone's screen.
    @State private var device: DeviceModel?
    @State private var storage = 16
    @State private var failure: String?
    @State private var isWorking = false

    private var presetName: Binding<String> {
        Binding { draft.preset?.name ?? "" } set: { draft.preset = ResolutionPreset.named($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if instance == nil {
                    TextField("Name", text: $name)
                    Section {
                        Picker("Android", selection: $image) {
                            ForEach(images, id: \.id) { image in
                                Text(verbatim: "\(image.release) · " + (image.hasPlayStore ? "Play Store" : tr("root, no Play Store"))).tag(image.id)
                            }
                        }
                        Picker("Screen", selection: $device) {
                            Text("Custom").tag(DeviceModel?.none)
                            ForEach(DeviceModel.all, id: \.id) { Text($0.name).tag(DeviceModel?.some($0)) }
                        }
                        Picker("Storage", selection: $storage) {
                            ForEach(Engine.storageSizes, id: \.self) { Text(verbatim: "\($0) GB").tag($0) }
                        }
                    }
                }
                if device == nil {
                    Section("Display") {
                        Picker("Resolution", selection: presetName) {
                            if draft.preset == nil { Text("Custom").tag("") }
                            ForEach(ResolutionPreset.all, id: \.name) { Text($0.label).tag($0.name) }
                        }
                        number("Width", $draft.width, InstancePreferences.widthRange)
                        number("Height", $draft.height, InstancePreferences.heightRange)
                        number("Density (DPI)", $draft.dpi, InstancePreferences.dpiRange)
                    }
                }
                Section("Performance") {
                    Picker("Refresh rate", selection: $draft.refreshRate) {
                        ForEach(InstancePreferences.refreshRates, id: \.self) { Text(verbatim: "\($0) Hz").tag($0) }
                    }
                    LabeledContent("Profile") {
                        ForEach(PerformanceProfile.allCases, id: \.self) { profile in
                            Button(profile.title) { draft.apply(profile) }.help(profile.explanation)
                        }
                    }
                    number("CPU cores", $draft.cores, InstancePreferences.coreRange)
                    number("Memory (MB)", $draft.memoryMB, InstancePreferences.memoryRange)
                }
                Section {
                    Picker("Graphics driver", selection: $driver) {
                        ForEach(GraphicsDriver.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text(driver.explanation).foregroundStyle(.secondary)
                }
                if instance != nil {
                    Text("Changes apply on the next boot, which will be a cold boot. Named snapshots only load with the hardware they were saved with.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let failure { Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                if isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(instance == nil ? tr("Create") : tr("Save Changes"), action: save)
                    .keyboardShortcut(.defaultAction).disabled(isWorking)
            }
            .padding(16)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            if let instance {
                draft = HardwareDraft((try? InstancePreferences.load(instance)) ?? .standard)
                driver = instance.graphicsDriver ?? .automatic
            } else {
                name = tr("Instance \(model.instances.count + 1)")
                images = SystemImage.installed
                image = images.first?.id ?? Engine.playImage
            }
        }

    }

    /// The allowed range is part of the label, before anyone gets it wrong.
    private func number(_ title: LocalizedStringKey, _ text: Binding<String>, _ range: ClosedRange<Int>) -> some View {
        TextField(text: text) {
            Text(title)
            Text(verbatim: "\(range.lowerBound)–\(range.upperBound)")
        }
    }

    private func save() {
        failure = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                var hardware = try draft.parsed()
                if let device { hardware = device.applied(to: hardware) }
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
        case .economy: return tr("For several instances at once: 2 cores, 2 GB")
        case .balanced: return tr("For most apps and games: 4 cores, 4 GB")
        case .high: return tr("For one demanding game: more cores and memory, 120 Hz")
        }
    }
}

private extension GraphicsDriver {
    var title: String {
        switch self {
        case .automatic: return tr("Automatic")
        case .kosmickrisp: return tr("KosmicKrisp")
        case .moltenvk: return tr("MoltenVK")
        }
    }

    var explanation: String {
        switch self {
        case .automatic: return tr("KosmicKrisp on macOS 26 and later, MoltenVK before.")
        case .kosmickrisp: return tr("Runs more games. Needs macOS 26.")
        case .moltenvk: return tr("Faster at 4K, but some newer games do not start with it.")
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
            Text(title).font(.headline)
            TextField(label, text: $text).onSubmit(run)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            } else if let note {
                Text(note).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action, action: run).keyboardShortcut(.defaultAction)
            }
        }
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
