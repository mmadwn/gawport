import AppKit
@testable import GawportApp
@testable import GawportCore

@MainActor private let notes = Release(.init(tag_name: "v0.5.0", body: """
Devices start faster, and a Mac that wakes up finds them where they were.

**What is new**

- **Faster starts:** a device that was stopped is ready in about ten seconds.
- **Folders:** put the apps of a device into folders in the main window.

**What is fixed**

- The clipboard did not come along after the Mac had slept.
""", draft: false, prerelease: false))!

@MainActor private let longNotes = Release(.init(tag_name: "v10.20.30", body: "A long first paragraph that says what this version is about, for whom it is, and why it took so long until it was here for everyone to use.\n\n**What is new**\n"
    + (1...12).map { "- **Point \($0):** a sentence of about the length that such a point has, so that it takes more than one line in the popover." }.joined(separator: "\n")
    + "\n\n**What is fixed**\n" + (1...8).map { "- Something that went wrong in case \($0) does not any more." }.joined(separator: "\n"), draft: false, prerelease: false))!

/// The main window with a notice, and what somebody opened or asked for.
@MainActor
private func notice(_ name: String, _ size: CGSize = CGSize(width: 1020, height: 680), release: Release? = notes, isDownloading: Bool = false,
                    isOnScreen: Bool = true, then: @escaping (UpdateNotice) -> Void = { $0.isOpen = true }) -> GalleryScene {
    GalleryScene(name: "update-" + name, make: {
        let updates = UpdateNotice(installed: AppVersion("0.4.0"), release: release, isDownloading: isDownloading)
        let model = AppModel(showing: [Samples.pixel, Samples.racing, Samples.tablet],
                             live: ["1": Samples.stopped(), "2": Samples.stopped(Samples.game), "3": Samples.new], updates: updates)
        let window = GalleryScene.window(name, size) { MainView().environmentObject(model) }.make()
        // Once the window is there.
        DispatchQueue.main.async { then(updates) }
        return window
    }, isOnScreen: isOnScreen)
}

@MainActor let updateScenes = [
    notice("row", isOnScreen: false) { _ in },
    notice("popover"),
    notice("popover-downloading", isDownloading: true),
    notice("popover-long-small", CGSize(width: 760, height: 480), release: longNotes, isDownloading: true),
    notice("newest", release: nil) { $0.answer = .newest },
    notice("failed", release: nil) { $0.answer = .failed(.unreachable) },
    notice("failed-limit", release: nil) { $0.answer = .failed(.tooManyQuestions) },
]
