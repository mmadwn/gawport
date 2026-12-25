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
        case failed(Failure)
        case done
    }

    enum Failure: Equatable {
        case offline
        case full(needed: Int64, free: Int64)
        case other(String)

        init(_ error: Error) { self = SdkInstaller.isOffline(error) ? .offline : .other(error.localizedDescription) }
    }

    @Published private(set) var phase = Phase.loading
    @Published private(set) var packages: [SdkPackage] = []
    /// Of all packages, what has arrived. Never an estimate.
    @Published private(set) var arrived: Int64 = 0
    /// Somebody has read the terms and agrees.
    @Published var isAccepted = false
    private(set) var terms = ""
    private(set) var pace = Pace()
    /// Packages that need no second download when a later one fails.
    private var finished = Set<String>()
    private var reported = Date.distantPast
    private var work: Task<Void, Never>?

    init() {}

    /// Shows this and downloads nothing, for pictures of the view.
    init(showing phase: Phase, packages: [SdkPackage] = [], arrived: Int64 = 0, pace: Pace = Pace(), terms: String = "") {
        (self.phase, self.packages, self.arrived, self.pace, self.terms) = (phase, packages, arrived, pace, terms)
    }

    var bytes: Int64 { packages.map(\.bytes).reduce(0, +) }
    /// What is not here yet, which is less after a download that was cancelled.
    var left: [SdkPackage] { packages.filter { !finished.contains($0.id) } }
    /// Android comes for the first time, and the first device starts right after it.
    var makesDevice: Bool { InstanceStore.shared.all.isEmpty && left.contains { SystemImage(id: $0.id) != nil } }
    /// How far everything is. A package counts as its bytes; the last quarter of that is unpacking it.
    var progress: Double {
        guard phase != .done else { return 1 }
        guard bytes > 0 else { return 0 }
        guard case .installing(let id, let step) = phase, let package = packages.first(where: { $0.id == id }) else { return Self.download * Double(arrived) / Double(bytes) }
        let part: Int64, unpacked: Double
        switch step {
        case .downloading(let bytes), .waiting(let bytes): (part, unpacked) = (bytes, 0)
        case .checking: (part, unpacked) = (package.bytes, 0)
        case .unpacking(let done): (part, unpacked) = (package.bytes, done)
        }
        return (Double(arrived - part) + Self.download * Double(part) + (1 - Self.download) * Double(package.bytes) * unpacked) / Double(bytes)
    }
    private static let download = 0.75
    /// Everything is on this Mac, and only has to be unpacked.
    var isUnpacking: Bool { if case .installing = phase { arrived >= bytes } else { false } }
    var secondsLeft: Double? { pace.seconds(for: bytes - arrived) }

    /// One package of all that Google offers.
    typealias Choice = (SdkIndex) -> SdkPackage?

    /// Looks up what is missing, or one package.
    func load(_ only: Choice? = nil) {
        phase = .loading
        Task {
            do {
                let index = try await SdkIndex.fetch()
                packages = only.map { [$0(index)].compactMap { $0 } } ?? index.missing()
                terms = index.terms(of: packages)
                phase = packages.isEmpty ? .done : .ready
            } catch { phase = .failed(Failure(error)) }
        }
    }

    /// Downloads what is not there yet, also after a failure.
    func install() {
        let left = left
        // Said before the download, not after most of it.
        if let short = SdkInstaller.shortage(for: left, andDevice: makesDevice) { return phase = .failed(.full(needed: short.needed, free: short.free)) }
        guard let first = left.first else { return phase = .done }
        // At once, so that a second click does not start a second download.
        report(first, .downloading(0))
        work = Task {
            do {
                for package in left {
                    report(package, .downloading(0))
                    try await SdkInstaller.install(package) { step in Task { @MainActor [weak self] in self?.late(package, step) } }
                    finished.insert(package.id)
                }
                finish()
            } catch is CancellationError {
                phase = .ready
            } catch { phase = .failed(Failure(error)) }
        }
    }

    func finish() { phase = .done }

    func cancel() { work?.cancel() }

    func retry(_ only: Choice? = nil) { packages.isEmpty ? load(only) : install() }

    /// Reports take a moment to get here, and those of a package that is done are not news.
    func late(_ package: SdkPackage, _ step: SdkInstaller.Step) {
        if case .installing(package.id, _) = phase { report(package, step) }
    }

    func report(_ package: SdkPackage, _ step: SdkInstaller.Step) {
        let before = packages.filter { finished.contains($0.id) }.map(\.bytes).reduce(0, +)
        let part: Int64
        switch step {
        case .downloading(let bytes):
            part = bytes
            pace.add(before + bytes)
            // Hundreds of these come in a second.
            if case .installing(package.id, .downloading) = phase, bytes < package.bytes, -reported.timeIntervalSinceNow < 0.25 { return }
            reported = Date()
        case .waiting(let bytes):
            part = bytes
            pace = Pace()
        case .checking, .unpacking: part = package.bytes
        }
        arrived = before + part
        phase = .installing(package.id, step)
    }
}

/// How fast a download has been in the last seconds.
struct Pace {
    private var marks: [(at: Date, bytes: Int64)] = []

    mutating func add(_ bytes: Int64, at now: Date = Date()) {
        if let last = marks.last, now.timeIntervalSince(last.at) < 1 { return }
        marks.append((now, bytes))
        marks.removeAll { now.timeIntervalSince($0.at) > 20 }
    }

    /// Nil as long as it would be a guess.
    func seconds(for rest: Int64) -> Double? {
        guard let first = marks.first, let last = marks.last, last.bytes > first.bytes else { return nil }
        let span = last.at.timeIntervalSince(first.at)
        return span < 4 ? nil : Double(rest) * span / Double(last.bytes - first.bytes)
    }
}

/// Google's terms and the yes that Google asks for, then the download.
struct Agreement: View {
    @ObservedObject var setup: Setup
    @State private var showsTerms = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Android comes straight from Google, under Google's terms.").fixedSize(horizontal: false, vertical: true)
                Button("Read Google's Terms") { showsTerms = true }.textLink()
                Toggle("I have read Google's terms and accept them", isOn: $setup.isAccepted).toggleStyle(.brandCheckbox).padding(.top, 4)
            }
            if let engine = setup.packages.first(where: \.isUntestedEngine) {
                Label("Gawport was not tested with Android Emulator \(engine.version). It may not work.", systemImage: "exclamationmark.triangle.fill")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Download") { setup.install() }.primaryAction().controlSize(.large).keyboardShortcut(.defaultAction).disabled(!setup.isAccepted)
            HStack(spacing: 6) {
                let space = roughSize(SdkInstaller.space(for: setup.left, andDevice: setup.makesDevice))
                Text(setup.arrived == 0 ? tr("\(size(setup.bytes)) to download, about \(space) of free space needed")
                     : tr("\(size(setup.bytes - setup.arrived)) left to download, about \(space) of free space needed"))
                    .foregroundStyle(.quiet).monospacedDigit()
                PackageDetails(setup: setup)
            }
        }
        .sheet(isPresented: $showsTerms) { TextSheet(title: tr("Google's Terms"), text: setup.terms) }
    }
}

/// A long text to read: terms, or licenses.
struct TextSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.screenTitle).accessibilityAddTraits(.isHeader).padding(20)
            Divider()
            ScrollView {
                Text(verbatim: text).textSelection(.enabled).frame(maxWidth: 560, alignment: .leading).padding(20).frame(maxWidth: .infinity)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.primaryAction().keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .capsuleButtons()
        .frame(width: 620, height: 520)
    }
}

/// The three packages, for those who want to know.
struct PackageDetails: View {
    @ObservedObject var setup: Setup
    @State private var isShown = false

    var body: some View {
        Button { isShown.toggle() } label: { Label("Details", systemImage: "info.circle") }
            .labelStyle(.iconOnly).buttonStyle(.borderless).help("Details")
            .popover(isPresented: $isShown, arrowEdge: .bottom) { PackageList(setup: setup) }
    }
}

struct PackageList: View {
    @ObservedObject var setup: Setup

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 8) {
                ForEach(setup.packages) { package in
                    GridRow {
                        Text(package.localizedTitle).fixedSize()
                        Text(state(of: package)).foregroundStyle(.quiet).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            Text("They are kept in Gawport's own folder, apart from Android Studio.").foregroundStyle(.quiet)
        }
        .padding(20)
    }

    private func state(of package: SdkPackage) -> String {
        if case .installing(package.id, let step) = setup.phase {
            switch step {
            case .downloading(let bytes), .waiting(let bytes): return tr("\(size(bytes)) of \(size(package.bytes))")
            case .checking: return tr("Checking")
            case .unpacking(let part): return tr("Unpacking") + " · " + percentage(part)
            }
        }
        if case .installing = setup.phase, package.isInstalled() { return tr("Installed") }
        return size(package.bytes)
    }
}

/// How far the download is, in words. The port next to it says the same.
struct DownloadStatus: View {
    @ObservedObject var setup: Setup
    let step: SdkInstaller.Step

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(setup.isUnpacking ? tr("Unpacking Android") : tr("Downloading Android")).font(.headline)
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(setup.isUnpacking ? percentage(setup.progress) : tr("\(size(setup.arrived)) of \(size(setup.bytes))")).font(.largeNumber).fixedSize()
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        line.foregroundStyle(.quiet).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        PackageDetails(setup: setup)
                    }
                }
                // Or its words break into two lines with room left beside them.
                .layoutPriority(1)
                Spacer(minLength: 0)
                Button("Cancel") { setup.cancel() }.fixedSize()
            }
        }
    }

    private var line: Text {
        switch step {
        case .waiting: return Text("Waiting for the internet. The download then goes on by itself.")
        case .checking: return Text("Checking what has arrived")
        case .unpacking: return Text("Unpacking. This can take a few minutes.")
        case .downloading: return setup.secondsLeft.map { Text(timeLeft($0)) } ?? Text("Downloading from Google")
        }
    }
}

extension Setup.Failure {
    var title: String {
        switch self {
        case .offline: return tr("No internet connection")
        case .full: return tr("Not enough free space")
        case .other: return tr("The download stopped")
        }
    }

    var message: String {
        switch self {
        case .offline: return tr("Gawport gets Android from Google. Connect this Mac to the internet, then try again. While Gawport stays open, the download goes on where it stopped.")
        case .full(let needed, let free): return tr("Android needs about \(roughSize(needed)) of free space, and this Mac has \(size(free)). Make some room, then try again.")
        case .other(let reason): return reason
        }
    }
}

/// Downloads chosen in Settings: a newer engine, or another Android.
struct SetupView: View {
    @StateObject private var setup: Setup
    let only: Setup.Choice
    let done: () -> Void

    init(only: @escaping Setup.Choice, setup: @autoclosure @escaping () -> Setup = Setup(), done: @escaping () -> Void) {
        _setup = StateObject(wrappedValue: setup())
        (self.only, self.done) = (only, done)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Download from Google").font(.screenTitle)
            switch setup.phase {
            case .loading, .done: ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            case .ready: Agreement(setup: setup)
            case .installing(_, let step):
                GeometryReader { area in
                    Port(state: .filling(setup.progress), size: CGSize(width: area.size.width, height: Metrics.portStage)).accessibilityLabel("Download")
                }
                .frame(height: Metrics.portStage)
                DownloadStatus(setup: setup, step: step)
            case .failed(let failure):
                Text(failure.title).foregroundStyle(.alarm)
                Text(failure.message).foregroundStyle(.quiet).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { setup.retry(only) }.primaryAction().keyboardShortcut(.defaultAction)
            }
        }
        .capsuleButtons()
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { if setup.phase == .loading { setup.load(only) } }
        .onChange(of: setup.phase) { if $0 == .done { done() } }
    }
}

extension SdkPackage {
    var localizedTitle: String {
        if let image = SystemImage(id: id) { return image.title() }
        return id == "emulator" ? "Android Emulator \(version)" : "Android Debug Bridge (adb) \(version)"
    }
}

/// Settings: one thing to get from Google, and a way out.
struct DownloadSheet: View {
    @Environment(\.dismiss) private var dismiss
    let only: Setup.Choice
    let done: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 16) {
            SetupView(only: only) {
                done()
                dismiss()
            }
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(20).frame(width: 520)
    }
}

/// Settings: the versions of Android on this Mac, and more to download.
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

    /// Everything that is listed here, to tell two releases of one Android apart.
    private var known: [SystemImage] { installed + offers.compactMap { SystemImage(id: $0.id) } }

    var body: some View {
        Section {
            ForEach(installed, id: \.id) { image in
                LabeledContent(image.title(among: known)) { Text("Installed").foregroundStyle(.quiet) }
            }
            if let failure { Text(failure).foregroundStyle(.alarm) }
            Menu("Download Another…") {
                if index == nil { Text("Checking which versions there are…") }
                ForEach(offers) { offer in
                    Button(SystemImage(id: offer.id)?.title(among: known) ?? offer.title) { chosen = Download(id: offer.id) }
                }
            }
            .fixedSize()
        } header: {
            SettingsTitle(tr("Android Versions"))
        } footer: {
            FormNote(tr("You choose one of these when you create a device."))
        }
        .task {
            do { index = try await SdkIndex.fetch() } catch { failure = error.localizedDescription }
        }
        .sheet(item: $chosen) { download in
            DownloadSheet(only: { $0[download.id] }) { installed = SystemImage.installed }
        }
    }
}
