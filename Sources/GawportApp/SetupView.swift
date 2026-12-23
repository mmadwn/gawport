import GawportCore
import SwiftUI

/// Downloads from Google into Gawport's own SDK, one package after another.
@MainActor
final class Setup: ObservableObject {
    enum Phase: Equatable {
        case loading
        /// Waiting for a yes to the terms.
        case ready
        case installing(String, SdkInstaller.Step)
        case failed(String)
        case done
    }

    @Published private(set) var phase = Phase.loading
    @Published private(set) var packages: [SdkPackage] = []
    @Published private(set) var index: SdkIndex?
    private(set) var terms = ""
    private var work: Task<Void, Never>?

    init() {}

    /// Shows this and downloads nothing, for pictures of the view.
    init(showing phase: Phase, packages: [SdkPackage] = [], terms: String = "") {
        (self.phase, self.packages, self.terms) = (phase, packages, terms)
    }

    var bytes: Int64 { packages.map(\.bytes).reduce(0, +) }

    /// Looks up what is missing, or the packages with these ids.
    func load(_ ids: [String]? = nil) {
        phase = .loading
        Task {
            do {
                let index = try await SdkIndex.fetch()
                self.index = index
                packages = ids?.compactMap { index[$0] } ?? index.missing()
                terms = index.terms(of: packages)
                phase = packages.isEmpty ? .done : .ready
            } catch { phase = .failed(error.localizedDescription) }
        }
    }

    func install() {
        let packages = packages
        work = Task {
            do {
                for package in packages where !package.isInstalled() || package.id == "emulator" {
                    phase = .installing(package.id, .downloading(0))
                    try await SdkInstaller.install(package) { step in
                        Task { @MainActor [weak self] in
                            // Late reports of a package that is done are not news.
                            if case .installing(package.id, _) = self?.phase { self?.phase = .installing(package.id, step) }
                        }
                    }
                }
                phase = .done
            } catch is CancellationError {
                phase = .ready
            } catch { phase = .failed(error.localizedDescription) }
        }
    }

    func cancel() { work?.cancel() }
}

/// What a new user sees first: what is needed, from whom, on which terms.
struct SetupView: View {
    @StateObject private var setup: Setup
    /// Nil installs whatever is missing.
    let only: [String]?
    let done: () -> Void
    @State private var accepted = false

    init(only: [String]? = nil, setup: @autoclosure @escaping () -> Setup = Setup(), done: @escaping () -> Void) {
        _setup = StateObject(wrappedValue: setup())
        (self.only, self.done) = (only, done)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(only == nil ? tr("Set up Android") : tr("Download from Google")).font(.title2).fontWeight(.semibold)
            Text("Gawport runs Google's Android Emulator. It is downloaded from Google to this Mac, under Google's terms.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            switch setup.phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, minHeight: 160)
            case .failed(let reason):
                Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).textSelection(.enabled)
                HStack {
                    Spacer()
                    Button("Try Again") { setup.packages.isEmpty ? setup.load(only) : setup.install() }.keyboardShortcut(.defaultAction)
                }
            default:
                PackageList(setup: setup)
                if case .ready = setup.phase { agreement }
                if case .installing = setup.phase {
                    HStack {
                        Text("You can keep using this Mac meanwhile.").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel") { setup.cancel() }
                    }
                }
            }
        }
        .frame(maxWidth: 560, alignment: .leading)
        .onAppear { if setup.phase == .loading { setup.load(only) } }
        .onChange(of: setup.phase) { if $0 == .done { done() } }
    }

    private var agreement: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                Text(setup.terms).font(.system(size: 11)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .frame(height: 170)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Toggle("I have read Google's terms and accept them", isOn: $accepted)
                Spacer()
                Button("Download \(ByteCountFormatter.string(fromByteCount: setup.bytes, countStyle: .file))") { setup.install() }
                    .keyboardShortcut(.defaultAction).disabled(!accepted)
            }
        }
    }
}

private struct PackageList: View {
    @ObservedObject var setup: Setup

    var body: some View {
        VStack(spacing: 0) {
            ForEach(setup.packages) { package in
                HStack(spacing: 10) {
                    icon(for: package).frame(width: 18)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(package.localizedTitle)
                        if case .installing(package.id, .downloading(let bytes)) = setup.phase {
                            ProgressView(value: Double(bytes), total: Double(package.bytes))
                        }
                    }
                    Spacer()
                    Text(detail(of: package)).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.vertical, 8)
                if package.id != setup.packages.last?.id { Divider() }
            }
        }
        .padding(.horizontal, 12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func icon(for package: SdkPackage) -> some View {
        if case .installing(package.id, _) = setup.phase {
            ProgressView().controlSize(.small)
        } else if package.isInstalled(), setup.phase != .ready {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Installed")
        } else {
            Image(systemName: "arrow.down.circle").foregroundStyle(.secondary)
        }
    }

    private func detail(of package: SdkPackage) -> String {
        let size = ByteCountFormatter.string(fromByteCount: package.bytes, countStyle: .file)
        guard case .installing(package.id, let step) = setup.phase else { return size }
        switch step {
        case .downloading(let bytes): return "\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) / \(size)"
        case .checking: return tr("checking")
        case .unpacking: return tr("unpacking")
        }
    }
}

extension SdkPackage {
    var localizedTitle: String {
        if let image = SystemImage(id: id) {
            return image.hasPlayStore ? tr("Android \(image.release) with the Play Store") : tr("Android \(image.release) with root, no Play Store")
        }
        return id == "emulator" ? "Android Emulator \(version)" : "Android Debug Bridge (adb) \(version)"
    }
}

/// Settings: images on this Mac, and more to download.
struct ImagesSection: View {
    @State private var index: SdkIndex?
    @State private var chosen: Download?
    @State private var installed = SystemImage.installed
    @State private var failure: String?

    private struct Download: Identifiable { let id: String }

    /// The latest three releases, as a list of hundred helps nobody.
    private var offers: [SdkPackage] {
        let all = (index?.images ?? []).filter { offer in !installed.contains { $0.id == offer.id } && !offer.id.contains("ps16k") }
        let releases = Set(all.compactMap { SystemImage(id: $0.id)?.release })
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }.prefix(3)
        return all.filter { offer in SystemImage(id: offer.id).map { releases.contains($0.release) } ?? false }
            .sorted { $0.id.compare($1.id, options: .numeric) == .orderedDescending }
    }

    var body: some View {
        Section("Android Images") {
            ForEach(installed, id: \.id) { image in
                LabeledContent(image.hasPlayStore ? tr("Android \(image.release) with the Play Store")
                                                  : tr("Android \(image.release) with root, no Play Store")) { Text("Installed") }
            }
            if let failure { Text(failure).foregroundStyle(.red) }
            Menu("Download…") {
                if index == nil { Text("Looking at what Google offers…") }
                ForEach(offers) { offer in Button(offer.localizedTitle) { chosen = Download(id: offer.id) } }
            }
            .fixedSize()
        }
        .task {
            do { index = try await SdkIndex.fetch() } catch { failure = error.localizedDescription }
        }
        .sheet(item: $chosen) { download in
            VStack(alignment: .trailing) {
                SetupView(only: [download.id]) {
                    chosen = nil
                    installed = SystemImage.installed
                }
                Button("Close") { chosen = nil }.keyboardShortcut(.cancelAction)
            }
            .padding(24).frame(width: 600)
        }
    }
}
