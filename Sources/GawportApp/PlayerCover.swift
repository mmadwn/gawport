import AppKit
import GawportCore
import SwiftUI

/// What can be done about a device from where it says how it is doing.
struct DeviceActions {
    /// Only where its window is not the place that is looked at.
    var open: (() -> Void)?
    /// From its saved state, or fresh.
    var start: (_ isFresh: Bool) -> Void = { _ in }
    var stop: () -> Void = {}
    var showLog: () -> Void = {}
}

/// The ways out that fit the reason of a failed start. The first one is where the others are not needed.
struct FailureButtons: View {
    let failure: LaunchFailure
    let isRunning: Bool
    let actions: DeviceActions
    var alignment = HorizontalAlignment.leading

    /// Android may be fine and only hard to reach, so a look at it comes before a new start.
    private var opens: Bool { isRunning && actions.open != nil }

    var body: some View {
        // As few rows as the words allow.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { first; second; others }
            VStack(alignment: alignment, spacing: 8) {
                first
                HStack(spacing: 8) { second; others }
            }
            VStack(alignment: alignment, spacing: 8) {
                HStack(spacing: 8) { first; second }
                HStack(spacing: 8) { others }
            }
            VStack(alignment: alignment, spacing: 8) { first; second; others }
        }
        .controlSize(.large)
    }

    @ViewBuilder
    private var first: some View {
        if opens {
            Button("Open") { actions.open?() }.primaryAction()
        } else if failure.recovery.contains(.retry) {
            Button(failure.kind == .died ? tr("Start Again") : tr("Try Again")) { actions.start(false) }.primaryAction()
        }
    }

    @ViewBuilder
    private var second: some View {
        if failure.kind == .adbUnavailable {
            if isRunning { Button("Stop") { actions.stop() } }
        } else if opens, failure.recovery.contains(.retry) {
            Button("Try Again") { actions.start(false) }
        }
    }

    @ViewBuilder
    private var others: some View {
        if failure.recovery.contains(.coldBoot) { Button("Start Fresh") { actions.start(true) } }
        if failure.recovery.contains(.openLog) { Button("Show Log") { actions.showLog() } }
    }
}

/// Lies in a device's window until there is a picture, and says why there is none.
struct PlayerCover: View {
    enum Content: Equatable {
        /// On its way, with the part that is done.
        case waiting(Double)
        case stopping
        case stopped
        case failed(LaunchFailure, isRunning: Bool)
        /// Android runs, and its picture does not come.
        case refused
    }

    var name = ""
    var panel = CGSize(width: 720, height: 1600)
    var content = Content.waiting(0)
    /// The last one there was. A device that starts wakes up from its wallpaper instead.
    var picture: NSImage?
    var actions = DeviceActions()

    private var light: ScreenLight { if case .waiting(let part) = content { .waking(part) } else { .off } }

    private var background: NSImage {
        if case .waiting = content { return ScreenPicture.wallpaper(for: panel) }
        return picture ?? ScreenPicture.wallpaper(for: panel)
    }

    var body: some View {
        VStack(spacing: 20) { words }
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Image(nsImage: background).resizable().scaledToFill().saturation(light.look.saturation)
                    .overlay(.black.opacity(1 - light.look.brightness))
                    .animation(.easeInOut(duration: 0.4), value: light)
                    .accessibilityHidden(true)
            }
            .clipped()
            .capsuleButtons()
            // It lies on a dark picture, whatever the rest of the Mac looks like.
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var words: some View {
        switch content {
        case .waiting:
            Text("Waiting for \(name) to start…").font(.title3)
        case .stopping:
            Text("Stopping…").font(.title3)
        case .stopped:
            Text("Stopped").font(.title3)
            Button("Start") { actions.start(false) }.primaryAction().controlSize(.large).keyboardShortcut(.defaultAction)
        case .failed(let failure, let isRunning):
            explanation(failure.kind == .died ? tr("\(name) ended unexpectedly") : tr("Could not start \(name)"), failure.reason)
            FailureButtons(failure: failure, isRunning: isRunning, actions: actions, alignment: .center)
        case .refused:
            explanation(tr("Cannot show \(name)'s screen"), tr("Stop the device and start it again."))
            HStack(spacing: 8) {
                Button("Stop") { actions.stop() }.primaryAction()
                Button("Show Log") { actions.showLog() }
            }
            .controlSize(.large)
        }
    }

    private func explanation(_ title: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.screenTitle).accessibilityAddTraits(.isHeader)
            Text(text)
        }
        .frame(maxWidth: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Like the picture under it, the cover reacts to the first click. The keyboard stays with the picture.
final class PlayerCoverView: NSHostingView<PlayerCover> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
}
