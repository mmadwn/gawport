import AppKit
import GawportCore

/// Runs blocking work (adb, the engine, files) on its own thread, so it holds
/// up neither the main thread nor Swift's small pool of concurrency threads.
func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(with: Result(catching: work))
        }
    }
}

/// Everything the main window shows and does. Work is tracked per instance, so
/// one that is stopping does not block or cancel another. What people read calls
/// an instance a device.
@MainActor
final class AppModel: ObservableObject {
    /// What was last seen of one instance.
    struct Live: Equatable {
        var isRunning = false
        var life: LifecycleSnapshot
        var snapshots: [Engine.SnapshotInfo] = []
        /// The screen as it is now, or as it was before the stop.
        var picture: ScreenPicture?

        var isReady: Bool { isRunning && life.phase == .ready }
        var isStarting: Bool { life.phase == .spawning || life.phase == .booting && isRunning }
    }

    /// Something that is being done to an instance.
    struct Operation {
        enum Kind { case start, stop, other }

        var title: String
        var kind = Kind.other
        var startedAt = Date()
        /// Set when the operation can be cut short.
        var cancel: CancelFlag?
    }

    final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    struct Problem: Identifiable {
        let id = UUID()
        let title: String
        let message: String

        init(_ title: String.LocalizationValue, _ message: String) { (self.title, self.message) = (tr(title), message) }
        init(_ title: String.LocalizationValue, _ error: Error) { self.init(title, error.localizedDescription) }
    }

    enum Sheet: Identifiable {
        case create, hardware(Instance), rename(Instance), clone(Instance), saveSnapshot(Instance)

        var id: String {
            switch self {
            case .create: return "create"
            case .hardware(let i): return "hardware\(i.id)"
            case .rename(let i): return "rename\(i.id)"
            case .clone(let i): return "clone\(i.id)"
            case .saveSnapshot(let i): return "snapshot\(i.id)"
            }
        }
    }

    enum Confirmation: Identifiable {
        case delete(Instance), forceStop(Instance), deleteSnapshot(Instance, String), uninstall(Instance, GuestApp), emptyTrash

        var id: String {
            switch self {
            case .delete(let i): return "delete\(i.id)"
            case .forceStop(let i): return "force\(i.id)"
            case .deleteSnapshot(let i, let name): return "snapshot\(i.id)\(name)"
            case .uninstall(let i, let app): return "app\(i.id)\(app.id)"
            case .emptyTrash: return "trash"
            }
        }
    }

    let list: InstanceListModel
    let setup: Setup
    @Published private(set) var live: [String: Live] = [:]
    /// The apps of each instance, also the ones that a stopped one had.
    @Published private(set) var apps: [String: [GuestApp]] = [:]
    @Published private(set) var operations: [String: Operation] = [:]
    /// The outcome of the last operation, shown for a few seconds.
    @Published private(set) var results: [String: String] = [:]
    @Published private(set) var deleted: Engine.TrashRecord?
    @Published private(set) var isRestoring = false
    /// No engine, adb or image that could run an instance.
    @Published private(set) var needsSetup = AppModel.isIncomplete
    /// Named while Android downloads, and made once it is here.
    @Published var firstDevice = FirstDevice()
    @Published var problem: Problem?
    @Published var sheet: Sheet?
    @Published var confirmation: Confirmation?

    @Published private(set) var players: [String: PlayerWindowController] = [:]
    /// What opens in the window of an instance once it is up.
    private enum Wish { case home, app(GuestApp) }
    private var wishes: [String: Wish] = [:]
    /// Instances whose apps were read since they came up, and those being read.
    private var listed = Set<String>(), listing = Set<String>()
    /// Instances that were told to give way.
    private var slowed = Set<String>()
    private let relay = NotificationRelay()
    private var syncing = Set<String>()
    private var syncFailures = Set<String>()
    private var lastPlayed: String?
    private var logs: [String: LogWindowController] = [:]
    private var timer: Timer?
    private var ticks = 0
    /// Counts what Gawport itself did to the instances.
    private var changes = 0
    private var probing = false

    init() {
        list = InstanceListModel()
        setup = Setup()
        list.onChange = { [weak self] in self?.objectWillChange.send() }
        reload()
        relay.onOpen = { [weak self] id, package in
            guard let self, let instance = instances.first(where: { $0.id == id }) else { return }
            NSApp.activate(ignoringOtherApps: true)
            launch(package, named: apps[id]?.first { $0.package == package }?.name ?? package, on: instance)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        tick()
    }

    /// Shows what it is given and never looks at an engine, for pictures of the views.
    init(showing instances: [Instance], live: [String: Live] = [:], operations: [String: Operation] = [:],
         results: [String: String] = [:], deleted: Engine.TrashRecord? = nil, isRestoring: Bool = false, setup: Setup? = nil) {
        list = InstanceListModel { instances }
        self.setup = setup ?? Setup()
        (self.live, self.operations, self.results) = (live, operations, results)
        (self.deleted, self.isRestoring, needsSetup) = (deleted, isRestoring, setup != nil)
        probing = true
        listed = Set(instances.map(\.id))
        list.onChange = { [weak self] in self?.objectWillChange.send() }
        reload()
    }

    private static var isIncomplete: Bool {
        EngineBinary.current?.isSupported != true || Sdk.adb == nil || SystemImage.installed.isEmpty
    }

    /// The device that was named meanwhile starts by itself.
    func setupFinished() {
        needsSetup = Self.isIncomplete
        guard !needsSetup, instances.isEmpty else { return }
        let device = firstDevice
        Task {
            do {
                try await create(name: device.chosenName, hardware: device.shape.hardware, driver: .automatic,
                                 image: SystemImage.installed.first?.id ?? Engine.playImage, storageGB: 16)
            } catch { problem = Problem("Could not create \(device.chosenName)", error) }
        }
    }

    var instances: [Instance] { list.instances }
    var selected: Instance? { list.selected }

    var selection: String? {
        get { list.selectedID }
        set {
            list.select(newValue)
            ticks = 0
            tick()
        }
    }

    func state(of instance: Instance) -> Live {
        live[instance.id] ?? Live(life: LifecycleStore.shared.snapshot(instance.avdName))
    }

    /// The port answers a click at once, before the engine is there to be seen.
    func port(of instance: Instance) -> PortState {
        let state = state(of: instance)
        switch operations[instance.id]?.kind {
        case .start where !state.isStarting: return .filling(0)
        case .stop: return .stopped
        default: return PortState(state)
        }
    }

    func apps(of instance: Instance) -> [GuestApp] { apps[instance.id] ?? [] }

    /// Up, but its apps were never read.
    func isListingApps(of instance: Instance) -> Bool {
        state(of: instance).isReady && apps(of: instance).isEmpty && !listed.contains(instance.id)
    }

    private func reload() {
        list.reload()
        changes += 1
        // The number of a deleted one is given out again, and must not bring its face along.
        let ids = Set(instances.map(\.id))
        live = live.filter { ids.contains($0.key) }
        apps = apps.filter { ids.contains($0.key) }
        for instance in instances where apps[instance.id] == nil { apps[instance.id] = GuestApps.lastSeen(instance) }
    }

    // MARK: Watching

    /// Follows every instance, and looks closer at the selected one: the CLI
    /// and the player change them too.
    private func tick() {
        let instances = instances, selected = selection, turn = ticks, before = changes
        ticks += 1
        guard !probing else { return }
        probing = true
        let old = live
        Task {
            let seen = try? await offMain {
                instances.reduce(into: [String: Live]()) { seen, instance in
                    seen[instance.id] = Self.look(at: instance, before: old[instance.id], closely: instance.id == selected, turn: turn)
                }
            }
            probing = false
            // Something was started, stopped or deleted meanwhile, and this look may be from before.
            guard before == changes else { return tick() }
            // Publishing redraws the window, so only do it for news.
            if let seen, seen != live { live = seen }
            grantWishes()
            for instance in instances {
                guard live[instance.id]?.isReady == true else { listed.remove(instance.id); continue }
                if instance.id == selected, turn % 15 == 0 || turn % 3 == 0 && !listed.contains(instance.id) { listApps(of: instance) }
            }
            matchPriorities()
            if turn % 5 == 0 {
                syncFolders()
                relayNotifications()
            }
        }
    }

    /// The instance being played gets the Mac; the others give way, if wanted.
    func matchPriorities() {
        let isOn = GawportSettings.load().slowsBackground, played = keyPlayer?.instance.id
        for instance in instances {
            let slow = isOn && live[instance.id]?.isRunning == true && instance.id != played
            guard slow != slowed.contains(instance.id) else { continue }
            if slow { slowed.insert(instance.id) } else { slowed.remove(instance.id) }
            Task { try? await offMain { try Engine.setBackground(instance, slow) } }
        }
    }

    /// Nothing would speed the instances up again once the app is gone.
    func restorePriorities() {
        for instance in instances where slowed.contains(instance.id) { try? Engine.setBackground(instance, false) }
        slowed.removeAll()
    }

    private nonisolated static func look(at instance: Instance, before: Live?, closely: Bool, turn: Int) -> Live {
        let instance = Engine.refresh(instance)
        var now = before ?? Live(life: LifecycleStore.shared.snapshot(instance.avdName))
        now.isRunning = instance.isRunning
        let adb = instance.isRunning ? Engine.adb(instance) : nil
        if turn % 3 == 0 {
            // Fills in what a process that did not launch it cannot know.
            LifecycleStore.shared.observe(instance.avdName, running: instance.isRunning,
                                          grpcOpen: instance.isRunning && Engine.grpcReady(instance),
                                          booted: adb?.isBooted() == true)
        }
        now.life = LifecycleStore.shared.snapshot(instance.avdName)
        if now.picture == nil { now.picture = LastPicture.load(instance).flatMap(ScreenPicture.init) }
        if closely, turn % (now.isReady ? 15 : 5) == 0 { now.snapshots = Engine.snapshotInfos(instance) }
        // The others only have a small picture in the sidebar.
        if now.isReady, let adb, turn % (closely ? 3 : 12) == 0, let picture = (try? adb.screenshotPNG()).flatMap(ScreenPicture.init) {
            now.picture = picture
            // For the day it ends without a goodbye. A stop keeps the last one.
            if turn % 60 == 0 { LastPicture.keep(picture.png, of: instance) }
        }
        return now
    }

    /// Apart from the rest, because the first time takes seconds.
    private func listApps(of instance: Instance) {
        guard listing.insert(instance.id).inserted else { return }
        Task {
            let found = try? await offMain { try GuestApps.list(instance) }
            listing.remove(instance.id)
            guard let found else { return }
            objectWillChange.send()
            listed.insert(instance.id)
            if found != apps[instance.id] { apps[instance.id] = found }
        }
    }

    private func refresh() {
        ticks = 0
        reload()
        tick()
    }

    // MARK: Operations

    /// Runs blocking work on an instance and shows its progress, then its
    /// result or what went wrong.
    private func perform(_ title: String.LocalizationValue, kind: Operation.Kind = .other, on instance: Instance, cancel: CancelFlag? = nil,
                         failure: String.LocalizationValue, _ work: @escaping @Sendable () throws -> String?) {
        guard operations[instance.id] == nil else { return }
        operations[instance.id] = Operation(title: tr(title), kind: kind, cancel: cancel)
        results[instance.id] = nil
        let id = instance.id
        Task {
            let result: Result<String?, Error>
            do { result = .success(try await offMain(work)) } catch { result = .failure(error) }
            // Seen before the operation goes, or the old state would flash up in between.
            let now = try? await offMain { (Engine.refresh(instance).isRunning, LifecycleStore.shared.snapshot(instance.avdName)) }
            if let now, var state = live[id] {
                (state.isRunning, state.life) = now
                live[id] = state
            }
            operations[id] = nil
            changes += 1
            switch result {
            case .success(let text): if let text { show(text, for: id) }
            case .failure(let error): problem = Problem(failure, error)
            }
            refresh()
        }
    }

    private func show(_ result: String, for id: String) {
        results[id] = result
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if results[id] == result { results[id] = nil }
        }
    }

    func isBusy(_ instance: Instance) -> Bool { operations[instance.id] != nil }

    func cancel(_ instance: Instance) {
        operations[instance.id]?.cancel?.isSet = true
        operations[instance.id]?.title = operations[instance.id]?.kind == .stop ? tr("Stopping now") : tr("Cancelling")
    }

    /// Starts an instance and opens its window once Android is up.
    func start(_ instance: Instance, cold: Bool = false, snapshot: String? = nil) {
        start(instance, cold: cold, snapshot: snapshot, then: .home)
    }

    private func start(_ instance: Instance, cold: Bool = false, snapshot: String? = nil, then wish: Wish) {
        guard !isBusy(instance) else { return }
        wishes[instance.id] = wish
        // A start that got stuck still has its engine.
        let isStuck = state(of: instance).isRunning && state(of: instance).life.phase == .failed
        perform("Starting", kind: .start, on: instance, failure: "Could not start \(instance.name)") {
            if isStuck { Engine.stop(instance, discardState: true) }
            _ = try Engine.boot(instance, cold: cold, snapshot: snapshot)
            return nil
        }
    }

    /// Opens an app in the window of its instance, and starts the instance first if it has to.
    func open(_ app: GuestApp, on instance: Instance) {
        let state = state(of: instance)
        if state.isReady, operations[instance.id]?.kind != .stop { return launch(app.package, named: app.name, on: instance) }
        if state.isRunning || operations[instance.id]?.kind == .start { wishes[instance.id] = .app(app) } else { start(instance, then: .app(app)) }
    }

    private func grantWishes() {
        for (id, wish) in wishes where operations[id] == nil {
            guard let state = live[id], let instance = instances.first(where: { $0.id == id }) else { wishes[id] = nil; continue }
            guard state.isReady else {
                // Android waits for a yes in its own window.
                let isAsking = state.isRunning && state.life.failure?.kind == .adbUnavailable
                if isAsking { openPlayer(instance) }
                if isAsking || !state.isRunning && !state.isStarting { wishes[id] = nil }
                continue
            }
            wishes[id] = nil
            if case .app(let app) = wish { launch(app.package, named: app.name, on: instance) } else { openPlayer(instance) }
        }
    }

    func stop(_ instance: Instance, discard: Bool = false) {
        let cancel = CancelFlag(), picture = live[instance.id]?.picture
        wishes[instance.id] = nil
        perform("Stopping", kind: .stop, on: instance, cancel: discard ? nil : cancel, failure: "Could not stop \(instance.name)") {
            if let picture { LastPicture.keep(picture.png, of: instance) }
            Engine.stop(instance, discardState: discard, shouldCancel: { cancel.isSet })
            return nil
        }
    }

    func create(name: String, hardware: InstancePreferences, driver: GraphicsDriver, image: String, storageGB: Int) async throws {
        let instance = try await offMain {
            try Engine.create(name: name, hardware: hardware, driver: driver, systemImage: image, storageGB: storageGB)
        }
        reload()
        selection = instance.id
        start(instance)
    }

    func updateHardware(of instance: Instance, to hardware: InstancePreferences, driver: GraphicsDriver) throws {
        try Engine.updateSettings(instance, to: hardware, driver: driver)
        live[instance.id]?.picture = LastPicture.load(instance).flatMap(ScreenPicture.init)
        refresh()
    }

    func rename(_ instance: Instance, to name: String) throws {
        try Engine.rename(instance, to: name)
        refresh()
    }

    func saveSnapshot(of instance: Instance, name: String) {
        perform("Saving a snapshot", on: instance, failure: "Could not save the snapshot") {
            try Engine.saveSnapshot(instance, name: name)
            return tr("Saved snapshot \(name)")
        }
    }

    func deleteSnapshot(_ name: String, of instance: Instance) {
        perform("Deleting a snapshot", on: instance, failure: "Could not delete the snapshot") {
            try Engine.deleteSnapshot(instance, name: name)
            return tr("Deleted snapshot \(name)")
        }
    }

    func install(_ files: [URL], on instance: Instance) {
        guard let file = files.first else { return }
        perform("Installing \(file.lastPathComponent)", on: instance,
                failure: "Could not install \(file.lastPathComponent)") {
            try AppPackage.install(file, on: instance)
            return tr("Installed \(file.lastPathComponent)")
        }
    }

    func chooseAppToInstall(on instance: Instance) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = InstallableApp.types
        if panel.runModal() == .OK { install(panel.urls, on: instance) }
    }

    private func launch(_ package: String, named name: String, on instance: Instance) {
        openPlayer(instance)
        run("Could not open \(name)") { try Actions.launch(instance, packageID: package) }
    }

    func freeUp(_ instance: Instance) {
        perform("Closing apps in the background and clearing caches", on: instance, failure: "Could not free anything up") {
            let freed = try Actions.freeUp(instance)
            return tr("Freed \(freed.memoryMB) MB of memory and \(freed.diskMB) MB of storage")
        }
    }

    func setFrameRate(_ rate: Int?, of package: String, on instance: Instance) {
        objectWillChange.send()
        run("Could not set the frame rate") { try Actions.setFrameRate(rate, of: package, on: instance) }
    }

    func closeApp(_ app: GuestApp, on instance: Instance) {
        run("Could not close \(app.name)") { try Actions.closeApp(instance, packageID: app.package) }
    }

    func uninstall(_ app: GuestApp, from instance: Instance) {
        perform("Uninstalling \(app.name)", on: instance, failure: "Could not uninstall \(app.name)") {
            try Actions.uninstall(instance, packageID: app.package)
            return tr("Uninstalled \(app.name)")
        }
    }

    /// Short work that needs no progress, only a word if it fails.
    private func run(_ failure: String.LocalizationValue, _ work: @escaping @Sendable () throws -> Void) {
        Task {
            do { try await offMain(work) } catch {
                problem = Problem(failure, error)
            }
        }
    }

    /// Changes a choice that needs no engine.
    func change(_ instance: Instance, _ change: (inout Instance) -> Void) {
        InstanceStore.shared.update(instance.id, change)
        objectWillChange.send()
    }

    func setSharing(_ instance: Instance, _ isOn: Bool) {
        SharedFolder.forget(instance)
        change(instance) { $0.sharesFolder = isOn }
        if isOn { syncFolders() }
    }

    func showSharedFolder(of instance: Instance) {
        let folder = SharedFolder.macFolder(of: instance)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    /// One pass over every instance that shares a folder and is up.
    private func syncFolders() {
        for instance in instances where instance.sharesFolder == true && !syncing.contains(instance.id) {
            guard let state = live[instance.id], state.isRunning, state.life.phase == .ready else { continue }
            syncing.insert(instance.id)
            Task {
                do { _ = try await offMain { try SharedFolder.sync(instance) } } catch {
                    // Told once: it would come back every few seconds.
                    if syncFailures.insert(instance.id).inserted {
                        problem = Problem("The shared folder of \(instance.name) stopped", error)
                        change(instance) { $0.sharesFolder = false }
                    }
                }
                syncing.remove(instance.id)
            }
        }
    }

    func setForwarding(_ instance: Instance, _ isOn: Bool) {
        relay.forget(instance)
        guard isOn else { return change(instance) { $0.forwardsNotifications = false } }
        Task {
            do { try await relay.allow() } catch {
                problem = Problem("macOS does not let Gawport show notifications", error)
                return
            }
            change(instance) { $0.forwardsNotifications = true }
        }
    }

    private func relayNotifications() {
        for instance in instances where instance.forwardsNotifications == true {
            guard let state = live[instance.id], state.isRunning, state.life.phase == .ready else {
                relay.forget(instance)
                continue
            }
            Task {
                guard let now = try? await offMain({ try Actions.notifications(instance) }) else { return }
                relay.update(instance, now)
            }
        }
    }

    func clone(_ instance: Instance, named name: String) {
        perform("Duplicating", on: instance, failure: "Could not duplicate \(instance.name)") {
            let copy = try Engine.clone(instance, named: name)
            return tr("Created \(copy.name)")
        }
    }

    func backUp(_ instance: Instance) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Screenshots.fileName(instance.name, "gawportbackup")
        guard panel.runModal() == .OK, let file = panel.url else { return }
        perform("Backing up", on: instance, failure: "Could not back up \(instance.name)") {
            try Engine.backUp(instance, to: file)
            return tr("Backed up to \(file.lastPathComponent)")
        }
    }

    func chooseBackupToRestore() {
        let panel = NSOpenPanel()
        panel.message = tr("Choose a Gawport backup. It becomes a new device.")
        guard panel.runModal() == .OK, let file = panel.url else { return }
        isRestoring = true
        Task {
            defer { isRestoring = false }
            do {
                let instance = try await offMain { try Engine.restoreBackup(file) }
                reload()
                selection = instance.id
            } catch { problem = Problem("Could not restore \(file.lastPathComponent)", error) }
        }
    }

    /// Apps are installed, anything else goes to the guest's Downloads.
    func take(_ files: [URL], on instance: Instance) {
        let apps = InstallableApp.filter(files), others = files.filter { !apps.contains($0) }
        if !apps.isEmpty { install(apps, on: instance) }
        guard !others.isEmpty else { return }
        let what = others.count == 1 ? others[0].lastPathComponent : tr("\(others.count) files")
        perform("Copying \(what)", on: instance, failure: "Could not copy \(what)") {
            try Actions.send(others, to: instance)
            return tr("Copied \(what) to Downloads")
        }
    }

    // MARK: Delete and undo

    private static let undoSeconds: UInt64 = 60

    func delete(_ instance: Instance) {
        let cancel = CancelFlag(), record = Box<Engine.TrashRecord>()
        wishes[instance.id] = nil
        perform("Deleting", on: instance, cancel: cancel, failure: "Could not delete \(instance.name)") {
            record.value = try Engine.delete(instance, shouldCancel: { cancel.isSet })
            Task { @MainActor [weak self] in self?.offerUndo(record.value) }
            return nil
        }
    }

    private final class Box<T>: @unchecked Sendable { var value: T? }

    private func offerUndo(_ record: Engine.TrashRecord?) {
        guard let record else { return }
        players[record.instance.id]?.close()
        deleted = record
        Task {
            try? await Task.sleep(nanoseconds: Self.undoSeconds * 1_000_000_000)
            if deleted?.avdTrash == record.avdTrash { deleted = nil }
        }
    }

    func undoDelete() {
        guard let record = deleted else { return }
        deleted = nil
        Task {
            do {
                guard try await offMain({ try Engine.restore(record) }) else {
                    throw GawportError.failed(tr("Another device took its place. The files are still in the Trash."))
                }
                refresh()
                selection = record.instance.id
            } catch {
                problem = Problem("Could not restore \(record.instance.name)", error)
            }
        }
    }

    func emptyTrash() {
        deleted = nil
        Task {
            do { _ = try await offMain { try Engine.emptyTrash() } } catch {
                problem = Problem("Could not empty the Trash", error)
            }
        }
    }

    // MARK: Windows

    /// Tests see which windows open without having them on the screen.
    var show: (PlayerWindowController) -> Void = { $0.show() }

    func openPlayer(_ instance: Instance) {
        if let player = players[instance.id] { return show(player) }
        let player = PlayerWindowController(instance: instance)
        player.onClose = { [weak self] in
            self?.players[instance.id] = nil
            self?.matchPriorities()
        }
        player.onFocusChange = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if let id = self.keyPlayer?.instance.id { self.lastPlayed = id }
                self.matchPriorities()
            }
        }
        player.onRecording = { [weak self] in self?.objectWillChange.send() }
        player.otherPlayers = { [weak self, weak player] in self?.players.values.filter { $0 !== player } ?? [] }
        players[instance.id] = player
        show(player)
    }

    var keyPlayer: PlayerWindowController? { players.values.first { $0.window?.isKeyWindow == true } }

    /// The player that menu commands are about: the one in front, or the last
    /// one that was.
    var currentPlayer: PlayerWindowController? { lastPlayed.flatMap { players[$0] } ?? players.values.first }

    func showLog(_ instance: Instance) {
        let window = logs[instance.id] ?? LogWindowController(instance: instance)
        window.onClose = { [weak self] in self?.logs[instance.id] = nil }
        logs[instance.id] = window
        window.showWindow(nil)
        window.window?.makeKeyAndOrderFront(nil)
    }
}
