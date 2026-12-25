import AppKit
@testable import GawportApp
@testable import GawportCore

@MainActor
private func firstRun(_ name: String, _ size: CGSize = CGSize(width: 1020, height: 680), devices: [Instance] = [], first: FirstDevice = FirstDevice(),
                      _ setup: @escaping () -> Setup) -> GalleryScene {
    .window("first-run-" + name, size) {
        let _ = Samples.removeSdk()
        let _ = devices.isEmpty ? Samples.removeDevices() : ()
        MainView().environmentObject({
            let model = AppModel(showing: devices, setup: setup())
            model.firstDevice = first
            return model
        }())
    }
}

/// Part of the way through the image, at the pace of an ordinary line.
@MainActor
private func downloading(_ part: Double, _ step: (Int64) -> SdkInstaller.Step = { .downloading($0) }) -> Setup {
    let packages = Samples.packages, all = packages.map(\.bytes).reduce(0, +), arrived = Int64(Double(all) * part)
    let package = part < 0.18 ? packages[0] : packages[2], before = part < 0.18 ? 0 : packages[0].bytes + packages[1].bytes
    var pace = Pace()
    if part > 0 { for i in 0..<10 { pace.add(arrived - Int64(9 - i) * 4_100_000, at: Date(timeIntervalSinceNow: Double(i - 9))) } }
    return Setup(showing: .installing(package.id, step(arrived - before)), packages: packages, arrived: arrived, pace: pace)
}

private let noSpace = Setup.Failure.full(needed: 9_588_800_000, free: 5_213_000_000)

@MainActor let firstRunScenes = [
    firstRun("loading") {
        OfflineGoogle.answers = false
        return Setup(showing: .loading)
    },
    firstRun("terms") { Setup(showing: .ready, packages: Samples.packages, terms: Samples.terms) },
    firstRun("terms-accepted") {
        let setup = Setup(showing: .ready, packages: Samples.packages, terms: Samples.terms)
        setup.isAccepted = true
        return setup
    },
    firstRun("terms-cancelled") { Setup(showing: .ready, packages: Samples.packages, arrived: 592_000_000, terms: Samples.terms) },
    firstRun("terms-small", CGSize(width: 760, height: 480)) { Setup(showing: .ready, packages: Samples.packages, terms: Samples.terms) },
    firstRun("download-0") { downloading(0) },
    firstRun("download-40") { downloading(0.4) },
    firstRun("download-40-small", CGSize(width: 760, height: 480)) { downloading(0.4) },
    firstRun("download-landscape", first: FirstDevice(shape: .landscape, name: "Racing")) { downloading(0.72) },
    firstRun("download-tablet", first: FirstDevice(shape: .tablet, name: Samples.longName)) { downloading(0.72) },
    firstRun("download-waiting") { downloading(0.4) { .waiting($0) } },
    firstRun("unpacking") { downloading(1) { _ in .unpacking(0.4) } },
    firstRun("done") { Setup(showing: .done, packages: Samples.packages) },
    firstRun("failed-offline") { Setup(showing: .failed(.offline)) },
    firstRun("failed-space") { Setup(showing: .failed(noSpace), packages: Samples.packages) },
    firstRun("failed-other") { Setup(showing: .failed(.other(tr("\("Android SDK Platform-Tools") arrived damaged. Try again."))), packages: Samples.packages) },
    firstRun("repair", devices: [Samples.pixel]) { Setup(showing: .ready, packages: Array(Samples.packages.prefix(1)), terms: Samples.terms) },
    .sheet("first-run-terms-text") { TextSheet(title: tr("Google's Terms"), text: Samples.terms).background(.background) },
    .sheet("first-run-packages") { PackageList(setup: downloading(0.4)).background(.background) },
    .sheet("settings-download") { SetupView(only: { _ in nil }, setup: downloading(0.4), done: {}).padding(24).frame(width: 600).background(.background) },
]
