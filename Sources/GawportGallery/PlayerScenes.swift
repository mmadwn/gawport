import AppKit
@testable import GawportApp
import GawportCore
import GawportInput
import SwiftUI

/// The real player window with a picture where Metal would draw the stream.
@MainActor
private func player(_ name: String, _ device: Instance, _ picture: NSImage?, width: CGFloat = 360, controls: Keymap = Keymap(controls: []), isOn: Bool = true,
                    isFullscreen: Bool = false, isOnScreen: Bool = false, then: @escaping (PlayerWindowController) -> Void = { _ in }) -> GalleryScene {
    // Kept until its picture is taken: the window alone does not hold it.
    var controller: PlayerWindowController!
    return GalleryScene(name: "player-" + name, make: {
        controller = PlayerWindowController(instance: device)
        // It finds no engine, and would say so once a second.
        controller.timer?.invalidate()
        let window = controller.window!, view = controller.view, shape = CGSize(width: device.width, height: device.height)
        if isFullscreen {
            window.styleMask = .borderless
            controller.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification))
        }
        window.setContentSize(isFullscreen ? CGSize(width: width, height: width * 0.65) : PlayerLayout(shape: shape).content(width: width))
        view.surface.input.keymap = controls
        view.surface.input.keymap.isOn = isOn
        controller.showKeys()
        if let picture {
            let stream = NSImageView(image: picture)
            stream.imageScaling = .scaleAxesIndependently
            stream.frame = FrameRenderer.picture(view.surface.geometry.upright, in: view.surface.bounds.size)
            if !isFullscreen { stream.autoresizingMask = [.width, .height] }
            view.surface.addSubview(stream, positioned: .below, relativeTo: view.surface.subviews.first)
            view.surface.cover.isHidden = true
        }
        return window
    }, then: { _ in
        if picture != nil { controller.view.chrome.show(.running, detail: "\(device.width)×\(device.height) · 60 fps") }
        then(controller)
    }, isOnScreen: isOnScreen)
}

/// What the last look at the device showed.
@MainActor
private func finds(_ device: AppModel.Live) -> (PlayerWindowController) -> Void { { $0.show(device) } }

/// The same in the lowest window there is: the device was turned, and its window still is.
@MainActor
private func isLow(_ device: AppModel.Live) -> (PlayerWindowController) -> Void {
    { player in
        player.handle(.rotation(1))
        player.window!.setContentSize(player.window!.contentMinSize)
        player.show(device)
    }
}

@MainActor
private func records(_ seconds: TimeInterval) -> (PlayerWindowController) -> Void {
    { $0.view.chrome.setRecording(since: Date(timeIntervalSinceNow: -seconds)) }
}

/// Its game came to the front for the first time.
@MainActor
private func hasReady(_ game: String) -> (PlayerWindowController) -> Void {
    { $0.view.say(tr("Controls for \(game) are ready"), button: tr("See Keys")) }
}

/// Opens the editor, and the settings of one control.
@MainActor
private func edits(_ selected: Int? = nil) -> (PlayerWindowController) -> Void {
    { player in
        player.toggleControlsEditor()
        let draft = player.view.surface.draft!
        // The caps have to be laid out before anything can open next to them.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        if let selected { draft.select(draft.keymap.controls[selected].id, opens: true) }
    }
}

/// The controls of the racing game: a stick, two buttons and a skill.
private let racingControls = Keymap(controls: [
    .init(.stick, keys: ["w", "a", "s", "d"], x: 0.106, y: 0.75, radius: 0.15),
    .init(.button, label: "Accelerate", keys: ["space"], x: 0.894, y: 0.78), .init(.button, label: "Drift", keys: ["shift"], x: 0.794, y: 0.86),
    .init(.skill, label: "Nitro", keys: ["mouse.right"], x: 0.906, y: 0.53, radius: 0.12),
])

/// The same for someone who knows them by heart.
private let hiddenControls: Keymap = {
    var keymap = racingControls
    keymap.showsKeys = false
    return keymap
}()

/// One of each kind, keys with long names, one without a key, and every sort of button.
private let crowded = Keymap(controls: [
    .init(.stick, keys: ["up", "left", "down", "right"], x: 0.106, y: 0.75, radius: 0.15),
    .init(.button, label: "Accelerate as far as the road goes", keys: ["space", "mouse.left", "pad.a"], x: 0.894, y: 0.78, tapsPerSecond: 12),
    .init(.button, label: "B", keys: ["shift", "pad.r2"], x: 0.794, y: 0.86), .init(.button, label: "Look back", keys: [], x: 0.906, y: 0.53),
    .init(.skill, label: "Nitro", keys: ["mouse.right", "pad.l3"], x: 0.66, y: 0.7, radius: 0.12),
    .init(.aim, label: "Camera", keys: ["`"], x: 0.5, y: 0.4, radius: 0.25),
    .init(.button, label: "Horn", keys: ["mouse.scrollUp"], x: 0.3, y: 0.25), .init(.button, label: "Map", keys: ["mouse.middle", "pad.up"], x: 0.02, y: 0.03),
    .init(.button, label: "Pause", keys: ["return"], x: 0.98, y: 0.03),
])

@MainActor private let long = Samples.device(1, Samples.longName), longWide = Samples.device(2, Samples.longName, 1600, 720)

@MainActor let playerScenes = [
    player("streaming", Samples.pixel, Samples.home720, width: 392),
    player("streaming-smallest", long, Samples.home720, width: PlayerLayout.narrowest),
    // As white as the bars around it.
    player("streaming-white", Samples.pixel, Samples.page, width: 392),
    player("drop", Samples.pixel, Samples.home720, width: 392) { $0.view.dropHint.isHidden = false },
    player("drop-smallest", long, Samples.home720, width: PlayerLayout.narrowest) { $0.view.dropHint.isHidden = false },
    player("drop-full-screen", Samples.racing, Samples.game, width: 1400, isFullscreen: true) { $0.view.dropHint.isHidden = false },
    player("drop-installing", Samples.pixel, Samples.home720, width: 392) { $0.view.say(tr("Installing \(tr("\(3) apps"))"), untilNext: true) },
    player("no-space", Samples.pixel, Samples.home720, width: 392) {
        $0.view.say(Samples.lowOnSpace(Samples.new, free: 2_100_000_000).space.words, button: tr("Stop Device"))
    },
    player("low-space", Samples.pixel, Samples.home720, width: 392) { $0.view.say(Samples.lowOnSpace(Samples.new).space.words) },
    player("streaming-landscape", Samples.racing, Samples.game, width: 1000),
    player("waiting", Samples.pixel, nil, then: finds(Samples.starting())),
    player("waiting-off", long, nil, width: PlayerLayout.narrowest, then: finds(Samples.stopped())),
    player("waiting-landscape", Samples.racing, nil, width: 700, then: finds(Samples.starting())),
    player("waiting-turned", Samples.pixel, nil, then: isLow(Samples.starting())),
    player("failed-turned", Samples.pixel, nil, then: isLow(Samples.failed(.engineExited, nil))),
    player("stopping", Samples.pixel, nil) { $0.stopping(Samples.home720) },
    player("stopped", Samples.pixel, nil, then: finds(Samples.stopped())),
    player("failed", Samples.pixel, nil, then: finds(Samples.failed())),
    player("refused", Samples.racing, nil, width: 700) { $0.refuse("Failed to open shared memory region: permission denied") },
    player("recording", Samples.pixel, Samples.home720, width: 392, then: records(42)),
    player("recording-smallest", long, Samples.home720, width: PlayerLayout.narrowest, then: records(4354)),
    player("recording-landscape", longWide, Samples.game, width: 1000, controls: racingControls, then: records(754)),
    player("playing", Samples.racing, Samples.game, width: 1000, controls: racingControls),
    player("playing-worst", longWide, Samples.game, width: 620, controls: crowded),
    player("playing-hidden", Samples.racing, Samples.game, width: 1000, controls: hiddenControls),
    player("ready-controls", Samples.racing, Samples.game, width: 1000, controls: racingControls, then: hasReady("Honor of Kings")),
    player("ready-controls-smallest", long, Samples.home720, width: PlayerLayout.narrowest, then: hasReady(Samples.longName)),
    player("typing", Samples.racing, Samples.game, width: 1000, controls: racingControls, isOn: false),
    player("full-screen", Samples.racing, Samples.game, width: 1400, controls: racingControls, isFullscreen: true),
    player("full-screen-tablet", Samples.tablet, Samples.homeTablet, width: 1400, isFullscreen: true),
    player("full-screen-waiting", Samples.pixel, nil, width: 1400, isFullscreen: true, then: finds(Samples.starting())),
    player("first-controls", Samples.pixel, Samples.home720, width: 392) { player in
        player.toggleControlsEditor()
        player.view.surface.draft?.add(.stick)
        player.toggleControlsEditor()
    },
    player("note-worst", long, Samples.home720, width: PlayerLayout.narrowest) {
        $0.view.say(tr("Recording failed: \("The file “\(Samples.longName).mp4” could not be saved, because the volume “Macintosh HD” is full.")"))
    },
    player("editor-empty", Samples.racing, Samples.game, width: 1000, then: edits()),
    player("editor-empty-smallest", long, Samples.home720, width: PlayerLayout.narrowest, then: edits()),
    player("editor", Samples.racing, Samples.game, width: 1000, controls: racingControls, then: edits()),
    player("editor-worst", longWide, Samples.game, width: 1000, controls: crowded, then: edits()),
    player("editor-settings", Samples.racing, Samples.game, width: 1000, controls: racingControls, isOnScreen: true, then: edits(1)),
    player("editor-settings-side", Samples.racing, Samples.game, width: 1000, controls: racingControls, isOnScreen: true, then: edits(3)),
    player("editor-settings-worst", longWide, Samples.game, width: 1000, controls: crowded, isOnScreen: true, then: edits(1)),
    player("editor-settings-stick", Samples.pixel, Samples.home720, width: 340, controls: Keymap(), isOnScreen: true, then: edits(0)),
    player("editor-settings-camera", Samples.racing, Samples.game, width: 1000, controls: crowded, isOnScreen: true, then: edits(5)),
]
