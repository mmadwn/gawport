import AppKit
@testable import GawportApp
@testable import GawportCore

/// Settings, the log and About.
@MainActor let toolScenes = [
    GalleryScene.window("settings", CGSize(width: 520, height: 640)) { SettingsView() },
    .window("settings-worst", CGSize(width: 520, height: 800)) {
        let _ = Samples.fillSdk(engine: "36.1.9", images: ["android-34/google_apis", "android-35/google_apis_playstore", "android-36.1/google_apis",
                                                          "android-36.1/google_apis_playstore", "android-37.0/google_apis_playstore"])
        SettingsView()
    },
    log("log", (1...80).map { line in
        let texts = ["INFO         | Started GRPC server at 127.0.0.1:6572, security: Local, auth: +token",
                     "WARNING      | Failed to load snapshot 'default_boot'", "INFO         | Boot completed in 25312 ms",
                     "USER_INFO    | The emulator is performing a cold boot without a saved state, for a reason that takes more than one line to explain in full"]
        return texts[line % texts.count]
    }.joined(separator: "\n")),
    log("log-worst", "INFO         | Started", of: Samples.device(1, Samples.longName)),
    log("log-empty", nil),
    .sheet("about") { AboutView() },
    .sheet("about-licenses") { TextSheet(title: tr("Licenses"), text: Samples.terms).background(.background) },
]

@MainActor
private func log(_ name: String, _ text: String?, of device: Instance = Samples.pixel) -> GalleryScene {
    GalleryScene(name: name, make: {
        try? text?.write(to: device.logFile, atomically: true, encoding: .utf8)
        return LogWindowController(instance: device).window!
    })
}
