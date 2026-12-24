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

    private var port: PortState {
        switch content {
        case .waiting(let part): return .filling(part)
        case .stopping, .stopped: return .stopped
        case .failed, .refused: return .failed
        }
    }

    private var screen: NSImage? { if case .waiting = content { nil } else { picture } }

    var body: some View {
        GeometryReader { area in
            ViewThatFits(in: .vertical) {
                // In a low window the device gives way to the words, and in the lowest it goes.
                page(area.size, device: 0.5, floor: 0.62)
                page(area.size, device: 0.42, floor: 0.5)
                page(area.size, device: 0.32, floor: 0.38)
                VStack(spacing: 20) { words }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .frame(width: area.size.width, height: area.size.height)
        }
        .background(.stage)
        .capsuleButtons()
    }

    /// The device in its port, as in the main window, and what there is to say below it. The port stays where it
    /// is, whatever is said. Both numbers are parts of the height.
    private func page(_ area: CGSize, device: CGFloat, floor: CGFloat) -> some View {
        let panel = screen?.size ?? panel
        return VStack(spacing: 28) {
            DeviceFrame(shape: .onPort(panel, in: CGSize(width: area.width - 48, height: area.height * device)), picture: screen ?? ScreenPicture.wallpaper(for: panel), state: port)
                .frame(height: (area.height * floor).rounded(), alignment: .bottom)
                // The words say the same.
                .accessibilityHidden(true)
            VStack(spacing: 20) { words }.padding(.bottom, 20).frame(maxHeight: .infinity, alignment: .top)
        }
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
