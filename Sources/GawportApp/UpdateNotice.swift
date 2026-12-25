import AppKit
import GawportCore
import SwiftUI

/// Tells that there is a newer Gawport. It never downloads or replaces anything: macOS checks what a person
/// got with a browser, and nobody could tell a wrong update from ours.
@MainActor
final class UpdateNotice: ObservableObject {
    /// What the menu says when there is nothing to open.
    enum Answer {
        case newest, failed(Updates.Failure)
        /// During the first run, which has no sidebar.
        case newer(Release)
    }

    /// Newer than this one, and not skipped.
    @Published private(set) var release: Release?
    @Published var isOpen = false
    @Published var answer: Answer?
    @Published private(set) var isChecking = false
    /// The browser has the download, and the rest is up to the person.
    @Published private(set) var isDownloading = false

    let installed: AppVersion?
    private let ask: () async throws -> Release
    private let open: (URL) -> Void
    /// Whoever just opened Gawport wants to start a device.
    private let quietUntil: Date
    private var nextLook = Date.distantPast
    /// Asked for in the menu, so it is shown with the switch off too.
    private var isWanted = false

    init(installed: AppVersion? = .installed, release: Release? = nil, isDownloading: Bool = false, openedAt: Date = Date(),
         ask: @escaping () async throws -> Release = { try await Updates.ask() }, open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        (self.installed, self.ask, self.open, quietUntil) = (installed, ask, open, openedAt.addingTimeInterval(30))
        (self.release, self.isDownloading) = (release, isDownloading)
    }

    /// Comes every second, and looks once a minute: another copy may have asked or skipped.
    func look(isCalm: Bool, at now: Date = Date()) {
        guard GawportSettings.load().checksForUpdates else {
            nextLook = .distantPast
            if !isWanted, release != nil { release = nil }
            return
        }
        guard now >= nextLook else { return }
        nextLook = now.addingTimeInterval(60)
        show()
        guard installed != nil, isCalm, now >= quietUntil, Updates.takeTurn(at: now) else { return }
        Task { if (try? await ask()) != nil { show() } }
    }

    private func show() {
        let newer = Updates.newest.flatMap { isNewer($0) && $0.version != Updates.skipped ? $0 : nil }
        if newer != release { release = newer }
    }

    private func isNewer(_ release: Release) -> Bool { installed.map { release.version > $0 } ?? false }

    /// The menu always gets an answer, and a version that was skipped comes back.
    func check(hasSidebar: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        // The question of the day is asked with this one.
        _ = Updates.takeTurn()
        do {
            let found = try await ask()
            guard isNewer(found) else { return answer = .newest }
            Updates.skipped = nil
            (release, isWanted) = (found, true)
            if hasSidebar { isOpen = true } else { answer = .newer(found) }
        } catch { answer = .failed(error as? Updates.Failure ?? .strangeAnswer) }
    }

    func download() {
        guard let release else { return }
        isDownloading = true
        open(release.download)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: Self.nextSteps, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func showChanges() { open(release?.page ?? Release.page) }

    func skip() {
        Updates.skipped = release?.version
        (release, isOpen, isWanted) = (nil, false, false)
    }

    static var nextSteps: String {
        tr("When the download is done, quit Gawport, open the disk image and drag the new Gawport into Applications. When you open it, macOS may ask you once more to allow it.")
    }
}

/// In the app's own menu.
struct CheckForUpdates: View {
    let model: AppModel
    @ObservedObject var updates: UpdateNotice
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Check for Updates…") {
            // The answer is given there.
            openWindow(id: "main")
            Task { await updates.check(hasSidebar: !model.needsSetup) }
        }
        .disabled(updates.isChecking || updates.installed == nil)
    }
}

/// The answer to the menu, unless it is the notice itself.
struct UpdateAnswer: View {
    @ObservedObject var updates: UpdateNotice

    var body: some View {
        Color.clear.alert(updates.answer?.title ?? "", isPresented: Binding { updates.answer != nil } set: { if !$0 { updates.answer = nil } },
                          presenting: updates.answer) { answer in
            Button("OK") {}
            if case .newest = answer {} else { Button("Open Release Page") { updates.showChanges() } }
        } message: { Text($0.message(updates.installed)) }
    }
}

private extension UpdateNotice.Answer {
    var title: String {
        switch self {
        case .newest: return tr("You have the newest version")
        case .failed: return tr("Could not check for updates")
        case .newer(let release): return tr("Gawport \(release.version.description) is available")
        }
    }

    func message(_ installed: AppVersion?) -> String {
        switch self {
        case .newest: return "Gawport \(installed?.description ?? "")"
        case .newer: return tr("You have version \(installed?.description ?? "").")
        case .failed(.unreachable): return tr("GitHub did not answer. Check your internet connection, then try again.")
        case .failed(.tooManyQuestions): return tr("GitHub takes no more questions from your network for now. Try again in an hour, or look at the release page.")
        case .failed(.strangeAnswer): return tr("Gawport could not read GitHub's answer. The release page shows the newest version.")
        }
    }
}

/// One quiet line at the foot of the sidebar.
struct UpdateRow: View {
    @ObservedObject var updates: UpdateNotice

    var body: some View {
        if let release = updates.release {
            Divider()
            Button { updates.isOpen = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle").foregroundStyle(.live).accessibilityHidden(true)
                    Text("Gawport \(release.version.description) is available").foregroundStyle(Color(nsColor: .labelColor)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(StayingPopover(isOpen: $updates.isOpen) { UpdateDetails(updates: updates, release: release) })
        }
    }
}

struct UpdateDetails: View {
    @ObservedObject var updates: UpdateNotice
    let release: Release
    @State private var height: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Gawport \(release.version.description) is available").font(.screenTitle).accessibilityAddTraits(.isHeader)
            Text("You have version \(updates.installed?.description ?? "").").foregroundStyle(.quiet).padding(.top, 2)
            // As high as the notes, until they have to scroll.
            ScrollView {
                notes.background(GeometryReader { area in Color.clear.onAppear { height = area.size.height }.onChange(of: area.size.height) { height = $0 } })
            }
            .frame(height: min(height, 260)).padding(.top, 12)
            if updates.isDownloading {
                Text(UpdateNotice.nextSteps).fixedSize(horizontal: false, vertical: true).padding(.top, 16)
            }
            HStack {
                Button("Skip This Version") { updates.skip() }.buttonStyle(.plain).foregroundStyle(.quiet)
                Spacer()
                Button("All Changes") { updates.showChanges() }
                Button("Download") { updates.download() }.primaryAction().keyboardShortcut(.defaultAction)
            }
            .padding(.top, 16)
        }
        .capsuleButtons()
        .padding(20)
        .frame(width: 400)
        // The window shines through a popover, and there is a lot to read here.
        .background(Color.stage.ignoresSafeArea())
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !release.summary.isEmpty { Text(verbatim: release.summary) }
            points(tr("What is new"), release.new)
            points(tr("What is fixed"), release.fixed)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func points(_ title: String, _ points: [String]) -> some View {
        if !points.isEmpty {
            Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader).padding(.top, 8)
            ForEach(Array(points.enumerated()), id: \.offset) { point in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "•").foregroundStyle(.quiet).accessibilityHidden(true)
                    Text(verbatim: point.element)
                }
            }
        }
    }
}

/// A popover that stays while another app is in front: the browser is, right after Download, and SwiftUI's own
/// popover would be gone with the words about what to do next.
private struct StayingPopover<Content: View>: NSViewRepresentable {
    @Binding var isOpen: Bool
    @ViewBuilder let content: () -> Content

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        let popover = NSPopover(), host: NSHostingController<Content>
        var isOpen: Binding<Bool>

        init(_ content: Content, isOpen: Binding<Bool>) {
            (host, self.isOpen) = (NSHostingController(rootView: content), isOpen)
            super.init()
            host.sizingOptions = .preferredContentSize
            popover.contentViewController = host
            // The ground reaches into the arrow.
            if #available(macOS 14, *) { popover.hasFullSizeContent = true }
            popover.behavior = .semitransient
            popover.delegate = self
        }

        /// The sidebar, or the window, may only be on its way to the screen.
        func show(from view: NSView) {
            guard isOpen.wrappedValue, !popover.isShown else { return }
            if view.window?.isVisible == true, !view.visibleRect.isEmpty {
                popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxX)
                // The keyboard goes along.
                host.view.window?.makeKey()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak view] in view.map { self?.show(from: $0) } }
        }

        func popoverDidClose(_ notification: Notification) { isOpen.wrappedValue = false }
    }

    func makeCoordinator() -> Coordinator { Coordinator(content(), isOpen: $isOpen) }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let here = context.coordinator
        (here.host.rootView, here.isOpen) = (content(), $isOpen)
        // Not in the middle of drawing the window.
        DispatchQueue.main.async { [isOpen] in if isOpen { here.show(from: view) } else { here.popover.close() } }
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.popover.close() }
}
