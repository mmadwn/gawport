import AppKit
@testable import GawportApp
@testable import GawportCore

/// `hasTools` is a Mac on which only Android itself is still missing.
@MainActor
private func firstRun(_ name: String, hasTools: Bool = false, _ setup: @escaping () -> Setup) -> GalleryScene {
    .window("first-run-" + name) {
        let _ = Samples.removeSdk()
        let _ = hasTools ? Samples.fillSdk(images: []) : ()
        MainView().environmentObject(AppModel(showing: [], setup: setup()))
    }
}

@MainActor let firstRunScenes = [
    firstRun("terms", { Setup(showing: .ready, packages: Samples.packages, terms: Samples.terms) }),
    firstRun("downloading", { Setup(showing: .installing("emulator", .downloading(171_300_000)), packages: Samples.packages) }),
    firstRun("unpacking", hasTools: true, { Setup(showing: .installing(Engine.playImage, .unpacking), packages: Samples.packages) }),
    firstRun("failed", { Setup(showing: .failed(tr("Google's download server did not answer. Try again later."))) }),
]
