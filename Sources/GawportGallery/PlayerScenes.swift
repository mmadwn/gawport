import AppKit
@testable import GawportApp
import GawportCore
import GawportInput
import SwiftUI

/// The real player window with a picture where Metal would draw the stream.
@MainActor
private func player(_ name: String, _ device: Instance, _ picture: NSImage?, width: CGFloat,
                    then: @escaping (PlayerChrome) -> Void = { _ in }) -> GalleryScene {
    var controller: PlayerWindowController?
    return GalleryScene(name: "player-" + name, make: {
        // Kept until its picture is taken: the window alone does not hold it.
        controller = PlayerWindowController(instance: device)
        let window = controller!.window!, surface = window.contentView!
        window.setContentSize(CGSize(width: width, height: width * CGFloat(device.height) / CGFloat(device.width)))
        if let picture {
            surface.find(NSTextField.self) { $0.superview === surface }?.isHidden = true
            let stream = NSImageView(image: picture)
            stream.imageScaling = .scaleAxesIndependently
            stream.frame = surface.bounds
            stream.autoresizingMask = [.width, .height]
            surface.addSubview(stream, positioned: .below, relativeTo: surface.subviews.first)
        }
        return window
    }, then: { window in
        let chrome = window.frameView.find(PlayerChrome.self)!
        if picture != nil {
            // The player itself finds no stream, and says so once a second.
            Task {
                while true {
                    chrome.update(detail: "\(device.width)×\(device.height) · 60 fps", streaming: true)
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }
        then(chrome)
    })
}

/// One of each kind, and names that do not fit.
private let crowded = Keymap(controls: [
    .init(.stick, keys: ["w", "a", "s", "d"], x: 0.106, y: 0.75, radius: 0.15),
    .init(.button, label: "Accelerate", keys: ["space", "mouse.left", "pad.a"], x: 0.894, y: 0.78, radius: 0.1),
    .init(.button, label: "B", keys: ["shift"], x: 0.794, y: 0.86, radius: 0.08), .init(.button, label: "Look back", keys: [], x: 0.906, y: 0.53, radius: 0.08),
    .init(.skill, label: "Nitro", keys: ["mouse.right"], x: 0.66, y: 0.7, radius: 0.12), .init(.aim, label: "Camera", keys: ["`"], x: 0.5, y: 0.4, radius: 0.25),
])

/// The editor where the player puts it. A click cannot reach it in a window that is not shown, so
/// the control is picked for it.
@MainActor
private func edit(_ keymap: Keymap, selected: Int? = nil) -> (PlayerChrome) -> Void {
    { chrome in
        let surface = chrome.superview!, draft = KeymapDraft(keymap)
        draft.selected = selected.map { keymap.controls[$0].id }
        let editor = NSHostingView(rootView: KeymapEditor(draft: draft) {}.environment(\.controlActiveState, .key))
        editor.sizingOptions = []
        editor.frame = surface.bounds
        surface.addSubview(editor)
    }
}

@MainActor let playerScenes = [
    player("waiting", Samples.pixel, nil, width: 360),
    player("controls", Samples.pixel, Samples.home720, width: 360),
    player("controls-smallest", Samples.device(1, Samples.longName), Samples.home720, width: 240) { $0.setRecording(true) },
    player("controls-landscape", Samples.racing, Samples.game, width: 1000) { $0.setGameControls(on: true) },
    player("controls-landscape-worst", Samples.device(2, Samples.longName, 1600, 720), Samples.game, width: 1000) { $0.setRecording(true) },
    player("editor-empty", Samples.racing, Samples.game, width: 1000, then: edit(Keymap(controls: []))),
    player("editor", Samples.racing, Samples.game, width: 1000, then: edit(crowded)),
    player("editor-button", Samples.racing, Samples.game, width: 1000, then: edit(crowded, selected: 1)),
    player("editor-stick", Samples.racing, Samples.game, width: 1000, then: edit(crowded, selected: 0)),
    player("editor-portrait", Samples.pixel, Samples.home720, width: 360, then: edit(Keymap(), selected: 1)),
]
