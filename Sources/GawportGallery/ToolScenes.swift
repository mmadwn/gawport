import AppKit
@testable import GawportApp
@testable import GawportCore

/// Settings and the log.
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
    log("log-empty", nil),
]

@MainActor
private func log(_ name: String, _ text: String?) -> GalleryScene {
    GalleryScene(name: name, make: {
        try? text?.write(to: Samples.pixel.logFile, atomically: true, encoding: .utf8)
        return LogWindowController(instance: Samples.pixel).window!
    })
}
