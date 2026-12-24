import GawportCore
import SwiftUI

/// The first device: a name and a shape. Everything else can be changed later.
struct FirstDevice: Equatable {
    enum Shape: CaseIterable {
        case phone, landscape, tablet

        var hardware: InstancePreferences {
            var draft = HardwareDraft(.standard)
            switch self {
            case .phone: break
            case .landscape: draft.preset = ResolutionPreset.named("720p-land")
            case .tablet: DeviceModel.all.first { $0.id == "medium_tablet" }.map { draft.show($0) }
            }
            return (try? draft.parsed()) ?? .standard
        }

        var panel: CGSize { CGSize(width: hardware.width, height: hardware.height) }

        var title: String {
            switch self {
            case .phone: return tr("Phone")
            case .landscape: return tr("Landscape")
            case .tablet: return tr("Tablet")
            }
        }
    }

    var shape = Shape.phone
    /// Empty as long as nobody typed one.
    var name = ""

    /// Never empty: a device is started without another question.
    var chosenName: String {
        let name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? suggestedName : name
    }

    var suggestedName: String { shape == .tablet ? tr("Tablet") : tr("Phone") }
}

/// What a new user sees first: the device they will get, and what is missing for it.
struct FirstRunView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var setup: Setup

    /// Someone who has devices is only missing files, for example after a move to a new Mac.
    private var isRepair: Bool { !model.instances.isEmpty }
    private var isFailed: Bool { if case .failed = setup.phase { true } else { false } }

    private var port: PortState {
        switch setup.phase {
        case .loading, .ready: return .stopped
        case .installing, .done: return .filling(setup.progress)
        case .failed: return .failed
        }
    }

    var body: some View {
        GeometryReader { area in
            let stage = CGSize(width: area.size.width * 0.42, height: min(area.size.height - 72, 720))
            HStack(alignment: .center, spacing: 0) {
                device(in: stage).frame(width: stage.width, height: stage.height, alignment: .bottom)
                VStack(alignment: .leading, spacing: 24) { step }
                    .frame(maxWidth: 420, alignment: .leading)
                    .padding(.leading, 28).padding(.trailing, 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: area.size.width, height: area.size.height)
        }
        .background(.stage)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .navigationTitle("Gawport")
        .onAppear { if setup.phase == .loading { setup.load() } }
        .onChange(of: setup.phase) { if $0 == .done { model.setupFinished() } }
    }

    /// Lit although it is not there yet: this is what the download is for.
    private func device(in stage: CGSize) -> some View {
        let panel = isRepair ? FirstDevice.Shape.phone.panel : model.firstDevice.shape.panel
        let scale = min((stage.width - 2 * Metrics.portOverhang - 28) / panel.width, (stage.height - Metrics.portStage / 2) / panel.height)
        return DeviceFrame(panel: panel, picture: ScreenPicture.wallpaper(for: panel), state: port, light: isFailed ? .off : .on)
            .frame(width: panel.width * scale + 2 * Metrics.portOverhang, height: panel.height * scale + Metrics.portStage / 2)
            .padding(.leading, 28)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("Download"))
            .accessibilityValue(port.percent ?? "")
            // Before and after the download it is a picture.
            .accessibilityHidden(port.percent == nil)
    }

    // MARK: Steps

    @ViewBuilder
    private var step: some View {
        switch setup.phase {
        case .loading:
            welcome
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Asking Google what to download…").foregroundStyle(.quiet)
            }
        case .ready:
            welcome
            Agreement(setup: setup)
        case .installing(_, let step):
            VStack(alignment: .leading, spacing: 4) {
                Text("Downloading Android").font(.headline)
                DownloadStatus(setup: setup, step: step)
            }
            if !isRepair { FirstDeviceForm(device: $model.firstDevice).padding(.top, 8) }
        case .failed(let failure):
            headline(failure.title, failure.message)
            Button("Try Again") { setup.retry() }.primaryAction().controlSize(.large).keyboardShortcut(.defaultAction)
        case .done:
            headline(tr("Android is ready"), nil)
        }
    }

    private var welcome: some View {
        isRepair ? headline(tr("Gawport needs files from Google"), tr("Your devices are safe. They start again once these files are here."))
            : headline(tr("Android on this Mac"), tr("Gawport runs Android phones and tablets in windows, each with its own apps, games and accounts."))
    }

    private func headline(_ title: String, _ text: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.screenTitle).accessibilityAddTraits(.isHeader)
            if let text { Text(text).foregroundStyle(.quiet).textSelection(.enabled) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Something to do during the wait.
private struct FirstDeviceForm: View {
    @Binding var device: FirstDevice

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your first device").font(.headline)
                Text("It starts by itself when the download is done.").foregroundStyle(.quiet)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Name").accessibilityHidden(true)
                TextField("Name", text: $device.name, prompt: Text(verbatim: device.suggestedName))
                    .labelsHidden().textFieldStyle(.roundedBorder).controlSize(.large).frame(maxWidth: 280)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Screen").accessibilityHidden(true)
                HStack(spacing: 8) { ForEach(FirstDevice.Shape.allCases, id: \.self, content: choice) }
                    .accessibilityElement(children: .contain).accessibilityLabel(tr("Screen"))
            }
        }
    }

    private func choice(_ shape: FirstDevice.Shape) -> some View {
        let isChosen = device.shape == shape
        return Button { device.shape = shape } label: {
            VStack(spacing: 8) {
                DeviceScreen(panel: shape.panel, picture: ScreenPicture.wallpaper(for: shape.panel, side: 160), light: isChosen ? .on : .off).frame(width: 56, height: 48)
                Text(shape.title)
            }
            .frame(width: 88, height: 88)
        }
        .buttonStyle(ChoiceStyle(isChosen: isChosen))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct ChoiceStyle: ButtonStyle {
    let isChosen: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        configuration.label
            .background(.primary.opacity(configuration.isPressed ? 0.1 : 0.04), in: shape)
            .overlay(shape.strokeBorder(isChosen ? Color.primary : .ring, lineWidth: isChosen ? 2 : 1))
            .contentShape(shape)
    }
}
