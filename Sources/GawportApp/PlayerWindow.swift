import AppKit
import Combine
import GawportCore
import GawportGRPC
import GawportInput

/// One running instance in a window: connects to its engine, keeps the stream
/// matched to the window, and keeps the window matched to the guest's screen.
final class PlayerWindowController: NSWindowController, NSWindowDelegate {
    let instance: Instance
    let view: PlayerView
    var surface: PlayerSurface { view.surface }
    private var chrome: PlayerChrome { view.chrome }
    var onClose: (() -> Void)?
    var onFocusChange: (() -> Void)?
    /// It began or ended.
    var onRecording: (() -> Void)?

    private var link: EmulatorLink?
    private var watcher: GuestWatcher?
    private var stream: PixelSize?
    private var isRefused = false
    /// From the click on Stop until the engine is gone, which saves the state meanwhile.
    private(set) var isStopping = false
    /// The engine closed the connection before anybody knew why, and is on its way out.
    private var isLeaving = false
    /// A new device looks like Android's own until it has ours, and nobody should see that.
    private var isSettingUp = false
    /// The last picture there was, read once it is needed.
    private var lastPicture: NSImage?
    /// What the main window saw last. The stream ends with Android's own question whether to switch it off.
    var lastSeen: () -> NSImage? = { nil }
    /// What the buttons do that show when there is no picture.
    var actions = DeviceActions() { didSet { surface.cover.rootView.actions = actions } }
    /// Looks once a second how things are.
    private(set) var timer: Timer?
    private var ticks = 0
    private var resizeStream: DispatchWorkItem?
    private var closed = false
    /// The package in front, whose controls are in use.
    private var app: String?
    private var macro: MacroRecorder?
    private var recorder: ScreenRecorder?
    private var playing: Task<Void, Never>?
    private var mirrors = false
    /// Tells the bar about the controls while they are edited.
    private var controlsSeen: AnyCancellable?
    var otherPlayers: () -> [PlayerWindowController] = { [] }
    private let stats = FrameStats()
    private let guestQueue = DispatchQueue(label: "gawport.player.guest")
    /// The size of the window when the user began to drag its edge, and which sides have moved.
    private var drag: (start: NSSize, isWider: Bool, isHigher: Bool)?
    /// Until it goes to full screen, and again once it is all the way back.
    private var isOnDesktop = true
    /// What a window may cover of the screen, in place of the real one. Tests try small ones.
    private let desktop: NSRect?

    init(instance: Instance, desktop: NSRect? = nil) {
        (self.instance, self.desktop) = (instance, desktop)
        let panel = PixelSize(instance.width, instance.height)
        view = PlayerView(surface: PlayerSurface(geometry: DisplayGeometry(panel: panel), keymap: Keymap.load(app: nil, avd: instance.avdName)),
                          chrome: PlayerChrome())
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = instance.name
        window.titlebarSeparatorStyle = .line
        // One frame around the picture, of the same colour as the bar.
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .bar
        window.collectionBehavior = .fullScreenPrimary
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.initialFirstResponder = surface
        window.delegate = self
        shapeWindow()
        window.center()
        window.setFrame(place(window.frame.size), display: false)

        (surface.cover.rootView.name, surface.cover.rootView.panel) = (instance.name, instance.panel)
        surface.onToggleFullscreen = { [weak self] in self?.toggleFullscreen() }
        surface.onResize = { [weak self] in self?.matchStreamToWindow() }
        surface.onPaste = { [weak self] in self?.paste() }
        surface.input.onAction = { [weak self] in self?.acted($0) }
        surface.input.onTouch = { [weak self] x, y, down, finger in
            self?.link?.touch(x: x, y: y, down: down, finger: finger)
        }
        surface.input.onKey = { [weak self] code, down in self?.link?.key(code, down: down) }

        installChrome()
        showStatus()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        surface.show(.waiting(0))
        connect()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(surface)
    }

    // MARK: Connection

    /// Waits for the engine and connects. It publishes its access token only
    /// once gRPC is up, and it may be stopped and booted while the window is open.
    private func connect() {
        let instance = instance
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var access: Engine.GrpcAccess?
            while access == nil, self != nil {
                access = Engine.grpcAccess(instance)
                if access == nil { Thread.sleep(forTimeInterval: 0.5) }
            }
            DispatchQueue.main.async {
                guard let self, !self.closed, let access else { return }
                self.attach(EmulatorLink(access))
            }
        }
    }

    func attach(_ link: EmulatorLink) {
        self.link = link
        stream = nil
        (isRefused, isStopping, isLeaving) = (false, false, false)
        isSettingUp = InstanceStore.shared.get(instance.id)?.isNew == true
        surface.isHeld = isSettingUp
        // The next one is another one.
        lastPicture = nil
        link.onDisconnect = { [weak self] in self?.detach() }
        link.onStreamFailure = { [weak self] in self?.refuse($0) }
        link.watchClipboard { [weak self] text in
            // Only a copy made in this window is meant for the Mac.
            guard self?.window?.isKeyWindow == true, !text.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        if let adb = Engine.adb(instance) {
            watcher = GuestWatcher(adb: adb) { [weak self] in self?.handle($0) }
        }
        matchStreamToWindow()
        refreshDisplay()
    }

    /// The engine runs, but will not send a picture. Its own words are for the log.
    func refuse(_ reason: String) {
        isRefused = true
        surface.show(.refused, picture: lastPicture)
        showStatus()
        let instance = instance
        guestQueue.async { Engine.note("no picture for the window: \(reason)", in: instance) }
    }

    func detach() {
        guard !closed, link != nil else { return }
        if recorder != nil { toggleRecording() }
        link?.shutdown()
        link = nil
        watcher?.stop()
        watcher = nil
        isLeaving = !isStopping
        stopping(lastSeen())
        surface.renderer.reset()
        connect()
    }

    /// Its picture still moved after the click, as if nothing had happened.
    func stopping(_ picture: NSImage?) {
        guard !isStopping else { return }
        if recorder != nil { toggleRecording() }
        isStopping = true
        lastPicture = picture ?? lastPicture
        surface.isHeld = true
        surface.show(.stopping, picture: lastPicture)
        chrome.show(.stopped, detail: tr("Stopping"))
    }

    /// Streams as many pixels as the window shows, up to all of them.
    private func matchStreamToWindow() {
        resizeStream?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let link = self.link, self.isVisible || self.recorder != nil else { return }
            let view = self.surface.convertToBacking(self.surface.bounds).size, geometry = self.surface.geometry
            // A recording gets every pixel, whatever the size of the window.
            let size = self.recorder == nil ? geometry.streamSize(filling: view.width, view.height) : geometry.panel
            guard size != self.stream else { return }
            self.stream = size
            let avd = self.instance.avdName, inbox = self.surface.renderer.inbox, stats = self.stats
            link.start(width: size.width, height: size.height) { frame in
                inbox.submit(frame)
                if stats.count() { LifecycleStore.shared.firstFrame(avd) }
            }
        }
        resizeStream = work
        // A live resize passes through dozens of sizes; stream the last one.
        DispatchQueue.main.asyncAfter(deadline: .now() + (stream == nil ? 0 : 0.25), execute: work)
    }

    // MARK: Guest state

    func handle(_ event: GuestEvent) {
        switch event {
        case .rotation(let turns):
            if turns != surface.geometry.rotation { surface.renderer.turned() }
            apply(rotation: turns)
        case .typing(let typing):
            surface.input.isTyping = typing
            showKeys()
        case .app(let package): switched(to: package)
        case .off:
            // The main window and `gawport` say it too.
            LifecycleStore.shared.stopping(instance.avdName)
            stopping(lastSeen())
        }
    }

    /// Game controls belong to the app in front.
    private func switched(to package: String) {
        guard package != app, !surface.isEditingControls else { return }
        app = package
        surface.input.keymap = Keymap.load(app: package, avd: instance.avdName)
        showKeys()
        tellOfReadyControls(for: package)
        let instance = instance
        guestQueue.async { Engine.matchFrameRate(instance, of: package) }
    }

    /// Once per game: what is kept then says that they are Gawport's, and that this was said.
    private func tellOfReadyControls(for package: String) {
        guard surface.input.keymap.isGawports, !Keymap.isKept(for: package) else { return }
        try? surface.input.keymap.save(app: package, avd: instance.avdName)
        let name = GuestApps.lastSeen(instance).first { $0.package == package }?.name
        view.say(name.map { tr("Controls for \($0) are ready") } ?? tr("Controls for this game are ready"), button: tr("See Keys")) { [weak self] in
            guard let self, !surface.isEditingControls else { return }
            toggleControlsEditor()
        }
    }

    /// Reads the display itself, for the state at connect and as a safety net
    /// should an Android version word its log differently.
    private func refreshDisplay() {
        guard let adb = Engine.adb(instance) else { return }
        guestQueue.async { [weak self] in
            guard let state = adb.displayState() else { return }
            let app = adb.frontApp()
            DispatchQueue.main.async {
                self?.apply(logical: state.size, rotation: state.rotation)
                if let app { self?.switched(to: app) }
            }
        }
    }

    private func apply(logical: PixelSize? = nil, rotation: Int) {
        var geometry = surface.geometry
        geometry.logical = logical ?? geometry.logical
        geometry.rotation = rotation
        guard geometry != surface.geometry else { return }
        let turned = geometry.upright != surface.geometry.upright
        surface.geometry = geometry
        if turned {
            shapeWindow()
            view.arrange()
        }
        matchStreamToWindow()
    }

    private var layout: PlayerLayout {
        let picture = surface.geometry.upright
        return PlayerLayout(shape: CGSize(width: picture.width, height: picture.height))
    }

    /// What a window may cover of its screen.
    private var screen: NSRect {
        desktop ?? (window?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    }

    /// The largest content that a window can have there.
    private var room: CGSize {
        guard let window else { return .zero }
        return window.contentRect(forFrameRect: screen).size
    }

    /// Gives the window the picture's shape, keeping the size the user chose.
    private func shapeWindow() {
        guard let window, isOnDesktop else { return }
        let shape = layout.shape, old = surface.bounds.size, room = room
        let longSide = old.width > 0 ? max(old.width, old.height) : room.height * 0.85
        let size = layout.content(for: layout.content(width: shape.width * longSide / max(shape.width, shape.height)), lead: .width, most: room)
        limitSize()
        window.setFrame(place(window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size), display: true)
    }

    /// macOS does not make the window smaller than this, not even for a screen that is lower.
    private func limitSize() { window?.contentMinSize = layout.content(for: .zero, lead: .room, most: room) }

    func windowDidChangeScreen(_ notification: Notification) { limitSize() }

    /// Around the same middle, and on the screen.
    private func place(_ size: NSSize) -> NSRect {
        guard let window else { return .zero }
        let old = window.frame, screen = screen
        return NSRect(x: max(min(old.midX - size.width / 2, screen.maxX - size.width), screen.minX),
                      y: max(min(old.midY - size.height / 2, screen.maxY - size.height), screen.minY), width: size.width, height: size.height)
    }

    private func tick() {
        ticks += 1
        if ticks % 5 == 0, link != nil { refreshDisplay() }
        showStatus()
    }

    // MARK: How it is doing

    /// The port in the bar: lit by the picture, and until there is one filled by the start.
    private func showStatus() {
        let fps = stats.lap(stream: stream)
        view.keepsBar = !surface.renderer.hasFrame || surface.isEditingControls
        if !isStopping, !isSettingUp, surface.renderer.hasFrame, let stream {
            return chrome.show(.running, detail: "\(stream) · " + (fps > 0 ? "\(fps) fps" : tr("idle")))
        }
        if isRefused, !isStopping { return chrome.show(.failed, detail: tr("Cannot show \(instance.name)'s screen")) }
        let instance = instance, needsPicture = lastPicture == nil, isNew = isSettingUp
        Task {
            guard let now = try? await offMain({
                let seen = Engine.refresh(instance), isRunning = seen.isRunning
                // Whether it ended well is not written down before somebody looks.
                if !isRunning { Engine.observe(seen, booted: false) }
                return AppModel.Live(isRunning: isRunning, life: LifecycleStore.shared.snapshot(instance.avdName),
                                     picture: needsPicture ? LastPicture.load(instance).flatMap(ScreenPicture.init) : nil, isNew: isNew)
            }), timer?.isValid == true, isStopping || isSettingUp || !surface.renderer.hasFrame, !isRefused || isStopping else { return }
            show(now)
        }
    }

    func show(_ now: AppModel.Live) {
        if let picture = now.picture { lastPicture = picture.image }
        let port = PortState(now)
        if now.isRunning, now.life.phase == .stopping || isLeaving && now.life.phase == .ready {
            chrome.show(.stopped, detail: tr("Stopping"))
            return surface.show(.stopping, picture: lastPicture)
        }
        // It stopped, or goes on because somebody took it back.
        if isStopping {
            (isStopping, isLeaving) = (false, false)
            surface.isHeld = false
            if port == .running, surface.renderer.hasFrame { return showStatus() }
        }
        // Set up, or it took too long. After a failure, what Android shows may be the reason.
        if isSettingUp, now.isReady || now.life.phase == .failed {
            (isSettingUp, surface.isHeld) = (false, false)
            if surface.renderer.hasFrame { return showStatus() }
        }
        switch port {
        case .stopped:
            chrome.show(.stopped, detail: tr("Stopped"))
            surface.show(.stopped, picture: lastPicture)
        // Android is up, and its picture is all that is missing.
        case .running:
            chrome.show(.filling(1), detail: tr("Starting"))
            surface.show(.waiting(1))
        case .filling(let part):
            chrome.show(port, detail: tr("Starting"))
            surface.show(.waiting(part))
        case .asking:
            chrome.show(port, detail: tr("Needs your permission"))
            surface.show(.waiting(1))
        case .failed:
            chrome.show(.failed, detail: now.life.failure?.kind == .died ? tr("Ended unexpectedly") : tr("Could not start"))
            surface.show(.failed(now.life.failure ?? LaunchFailure(kind: .unknown, message: ""), isRunning: now.isRunning), picture: lastPicture)
        }
    }

    // MARK: Clipboard

    private func paste() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        link?.setClipboard(text) { [weak self] in self?.surface.input.shortcut("v") }
    }

    // MARK: Chrome

    private func installChrome() {
        chrome.onControl = { [weak self] in self?.perform($0) }
        chrome.onKeys = { [weak self] in self?.setKeys(play: $0) }
        chrome.onDone = { [weak self] in self?.toggleControlsEditor() }
        chrome.addMenu = { [weak self] in self?.addMenu() ?? NSMenu() }
        chrome.fileMenu = { [weak self] in self?.fileMenu() ?? NSMenu() }
        chrome.controlsMenu = { [weak self] in self?.controlsMenu() ?? NSMenu() }
        chrome.moreItems = { [weak self] menu in
            guard let self else { return }
            menu.addItem(.separator())
            menu.add(tr("Mirror Input to Other Devices"), isOn: mirrors) { [weak self] in self?.mirrors.toggle() }
        }
        showKeys()
    }

    func perform(_ control: PlayerControl) {
        let instance = instance
        func onGuest(_ action: @escaping @Sendable () throws -> Void) {
            guestQueue.async { try? action() }
        }
        switch control {
        case .back: link?.key(GuestKey.back)
        case .home: link?.key(102)
        case .recents: link?.key(580)
        case .volumeDown: onGuest { try Actions.keyEvent(instance, 25) }
        case .volumeUp: onGuest { try Actions.keyEvent(instance, 24) }
        case .power: onGuest { try Actions.keyEvent(instance, 26) }
        case .rotate:
            let landscape = surface.geometry.upright.width < surface.geometry.upright.height
            onGuest { try Actions.rotate(instance, landscape: landscape) }
        case .screenshot: takeScreenshot()
        case .record: toggleRecording()
        case .gameControls: chrome.open(controlsMenu(), at: .gameControls)
        case .shake:
            guard let link else { return }
            Task { try? await link.shake() }
        case .fullscreen: toggleFullscreen()
        }
    }

    // MARK: Game controls

    /// The bar and the caps say where the keys go.
    func showKeys() {
        chrome.setKeys(play: surface.keysPlay)
        surface.showCaps()
    }

    func toggleKeys() { setKeys(play: !surface.keysPlay) }

    private func setKeys(play: Bool) {
        // Without controls there is nothing to play with yet.
        if play, surface.input.keymap.controls.isEmpty { toggleControlsEditor() } else { change { $0.isOn = play } }
        if play, surface.input.isTyping { view.say(tr("Keys type while a text field is open in Android.")) }
        // The bar shows what is, not what was clicked.
        showKeys()
    }

    /// Changes the controls and keeps them for the app in front.
    private func change(_ edit: (inout Keymap) -> Void) {
        var keymap = surface.input.keymap
        edit(&keymap)
        guard keymap != surface.input.keymap else { return }
        surface.input.keymap = keymap
        do { try keymap.save(app: app, avd: instance.avdName) } catch {
            view.say(tr("Could not save the controls: \(error.localizedDescription)"))
        }
    }

    func toggleControlsEditor() {
        if let edited = surface.finishEditing() {
            // Where the keys go stays as it was, but a game's first controls are meant to be used.
            let isFirst = surface.input.keymap.controls.isEmpty && !edited.controls.isEmpty
            change { $0 = edited; $0.isOn = isFirst || edited.isOn }
            if isFirst { view.say(tr("Your keys now control the game. To type, choose Type in the bar.")) }
        } else {
            surface.editControls()
            controlsSeen = surface.draft?.$keymap.sink { [weak self] in self?.chrome.hasControls = !$0.controls.isEmpty }
        }
        chrome.isEditing = surface.isEditingControls
        view.keepsBar = !surface.renderer.hasFrame || surface.isEditingControls
        showKeys()
    }

    private func addMenu() -> NSMenu {
        let menu = NSMenu()
        for kind in [Keymap.Control.Kind.button, .stick, .skill, .aim] {
            menu.add(kind.title) { [weak self] in self?.surface.draft?.add(kind) }
        }
        return menu
    }

    func fileMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add(tr("Import…")) { [weak self] in self?.surface.draft?.importFile() }
        menu.add(tr("Export…")) { [weak self] in self?.surface.draft?.exportFile() }
        menu.addItem(.separator())
        if let ours = app.flatMap(Keymap.readyMade) {
            menu.add(tr("Reset to Gawport's Controls")) { [weak self] in self?.surface.draft?.replaceControls(with: ours) }
        }
        menu.add(tr("Remove All Controls")) { [weak self] in self?.surface.draft?.removeAll() }
        return menu
    }

    func controlsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.add(tr("Edit Game Controls")) { [weak self] in self?.toggleControlsEditor() }
        menu.items.last?.keyEquivalent = "k"
        if !surface.input.keymap.controls.isEmpty {
            menu.add(tr("Show Keys on the Game"), isOn: surface.input.keymap.showsKeys) { [weak self] in
                self?.change { $0.showsKeys.toggle() }
                self?.showKeys()
            }
        }
        if let pad = Gamepads.connected.first { menu.addNote(tr("Gamepad: \(pad)")) }
        menu.addItem(.separator())
        if let macro {
            menu.add(tr("Stop Recording Macro")) { [weak self] in self?.finishMacro(macro) }
        } else {
            menu.add(tr("Record Macro")) { [weak self] in self?.recordMacro() }
        }
        if playing != nil { menu.add(tr("Stop Macro")) { [weak self] in self?.stopMacro() } }
        for (title, times) in [(tr("Play Macro"), 1), (tr("Loop Macro"), nil)] as [(String, Int?)] {
            menu.addMenu(title, items: Macro.names) { [weak self] in self?.playMacro($0, times: times) }
        }
        menu.addMenu(tr("Delete Macro"), items: Macro.names) { [weak self] name in
            do { try Macro.delete(name) } catch { self?.view.say(error.localizedDescription) }
        }
        return menu
    }

    /// Everything the user does here, for the macro and the mirrored players.
    private func acted(_ action: PlayerInput.Action) {
        macro?.add(action)
        if mirrors { otherPlayers().forEach { $0.surface.input.perform(action) } }
    }

    private func recordMacro() {
        stopMacro()
        macro = MacroRecorder()
        view.say(tr("Recording. Stop it from the game controls menu."))
    }

    private func finishMacro(_ recorder: MacroRecorder) {
        self.macro = nil
        let macro = recorder.finish()
        guard !macro.steps.isEmpty else { return view.say(tr("Nothing was recorded")) }
        guard let name = NSAlert.ask(tr("Save Macro"), tr("Name"), text: app ?? tr("Macro")) else { return }
        do { try macro.save(as: name) } catch { return view.say(error.localizedDescription) }
        view.say(tr("Saved macro \(name)"))
    }

    private func playMacro(_ name: String, times: Int?) {
        stopMacro()
        do {
            let macro = try Macro.load(name)
            playing = Task { [weak self] in
                await macro.play(times: times) { self?.surface.input.perform($0) }
                // A cancelled one may have made room for another.
                if !Task.isCancelled { self?.playing = nil }
            }
        } catch { view.say(error.localizedDescription) }
    }

    private func stopMacro() {
        playing?.cancel()
        playing = nil
    }

    private func takeScreenshot() {
        let instance = instance
        guestQueue.async { [weak self] in
            let saved = Result { try Screenshots.save(Actions.screenshotPNG(instance), of: instance.name) }
            DispatchQueue.main.async {
                switch saved {
                case .success(let file): self?.view.say(tr("Saved \(file.lastPathComponent)"))
                case .failure(let error): self?.view.say(tr("Screenshot failed: \(error.localizedDescription)"))
                }
            }
        }
    }

    private func toggleRecording() {
        defer { onRecording?() }
        if let recorder {
            self.recorder = nil
            chrome.setRecording(since: nil)
            matchStreamToWindow()
            Task {
                do {
                    let file = try await recorder.finish(link)
                    view.say(tr("Saved \(file.lastPathComponent) in Movies › Gawport Recordings"))
                } catch { view.say(tr("Recording failed: \(error.localizedDescription)")) }
            }
        } else if let link {
            do {
                recorder = try ScreenRecorder(surface.geometry.upright, renderer: surface.renderer, link: link, name: instance.name)
                chrome.setRecording(since: Date())
                matchStreamToWindow()
            } catch { view.say(tr("Recording failed: \(error.localizedDescription)")) }
        }
    }

    // MARK: Window

    func toggleFullscreen() { window?.toggleFullScreen(nil) }

    func windowWillEnterFullScreen(_ notification: Notification) { (isOnDesktop, view.isFullscreen) = (false, true) }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { (isOnDesktop, view.isFullscreen) = (true, false) }

    func windowWillExitFullScreen(_ notification: Notification) { view.isFullscreen = false }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { view.isFullscreen = true }

    func windowDidExitFullScreen(_ notification: Notification) {
        isOnDesktop = true
        // The guest may have rotated while the window could not follow.
        shapeWindow()
    }

    /// The window keeps the picture's shape while an edge is dragged. macOS can do that by itself
    /// for a picture alone, but not with a bar of a fixed height under it.
    func windowWillResize(_ sender: NSWindow, to size: NSSize) -> NSSize {
        guard isOnDesktop else { return size }
        let now = sender.frame.size
        var lead = PlayerLayout.Lead.room
        if var drag {
            // A side that does not move is proposed as it was at first or as it is now.
            drag.isWider = drag.isWider || ![drag.start.width, now.width].contains(size.width)
            drag.isHigher = drag.isHigher || ![drag.start.height, now.height].contains(size.height)
            self.drag = drag
            lead = drag.isWider && drag.isHigher ? .corner : drag.isHigher ? .height : .width
        }
        let wanted = sender.contentRect(forFrameRect: NSRect(origin: .zero, size: size)).size
        return sender.frameRect(forContentRect: NSRect(origin: .zero, size: layout.content(for: wanted, lead: lead, most: room))).size
    }

    func windowWillStartLiveResize(_ notification: Notification) { drag = window.map { ($0.frame.size, false, false) } }
    func windowDidEndLiveResize(_ notification: Notification) { drag = nil }

    /// macOS sizes windows too, without asking: it tiles them, or fits them on a smaller screen.
    func windowDidResize(_ notification: Notification) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(restoreShape), object: nil)
        if drag == nil { perform(#selector(restoreShape), with: nil, afterDelay: 0.3) }
    }

    /// Makes the window as large as it can be in the room that it was given.
    @objc private func restoreShape() {
        guard let window, isOnDesktop, !closed else { return }
        let given = window.contentRect(forFrameRect: window.frame).size, picture = layout.picture(in: given), shape = layout.shape
        guard abs(picture.height - picture.width * shape.height / shape.width) > 1 else { return }
        let size = layout.content(for: given, lead: .room, most: room)
        window.setFrame(place(window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size), display: true)
    }

    /// Zoomed, the window is as large as it can be in the picture's shape.
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame: NSRect) -> NSRect {
        let size = layout.content(for: room, lead: .room, most: room)
        return place(window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size)
    }

    /// On screen, not minimized and not covered by other windows.
    private var isVisible: Bool { window?.occlusionState.contains(.visible) ?? false }

    /// Copying frames nobody sees costs the guest speed.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        if isVisible || recorder != nil {
            matchStreamToWindow()
        } else {
            link?.pause()
            stream = nil
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        Gamepads.shared.receiver = surface
        onFocusChange?()
    }

    func windowDidResignKey(_ notification: Notification) {
        surface.input.releaseAll()
        onFocusChange?()
    }

    func windowWillClose(_ notification: Notification) {
        if recorder != nil { toggleRecording() }
        if surface.isEditingControls { toggleControlsEditor() }
        closed = true
        timer?.invalidate()
        stopMacro()
        surface.input.releaseAll()
        watcher?.stop()
        link?.shutdown()
        link = nil
        surface.renderer.reset()
        onClose?()
    }
}

/// Counts streamed frames; `GAWPORT_STREAM_STATS` also prints their timing.
private final class FrameStats: @unchecked Sendable {
    private let lock = NSLock()
    private var intervals: [Double] = []
    private var frames = 0
    private var last: UInt64 = 0
    private let prints = ProcessInfo.processInfo.environment["GAWPORT_STREAM_STATS"] != nil

    /// Returns true for the first frame ever.
    func count() -> Bool {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        defer { lock.unlock() }
        let isFirst = last == 0
        if !isFirst { intervals.append(Double(now - last) / 1e6) }
        frames += 1
        last = now
        return isFirst
    }

    /// Frames since the previous lap.
    func lap(stream: PixelSize?) -> Int {
        lock.lock()
        let sample = intervals.sorted(), count = frames
        intervals.removeAll(keepingCapacity: true)
        frames = 0
        lock.unlock()
        if prints, let stream, !sample.isEmpty {
            func percentile(_ q: Double) -> Double { sample[min(sample.count - 1, Int(Double(sample.count) * q))] }
            let line = String(format: "STREAM %dx%d fps=%d p50=%.1f p95=%.1f p99=%.1f max=%.1f\n",
                              stream.width, stream.height, count,
                              percentile(0.5), percentile(0.95), percentile(0.99), sample.last ?? 0)
            FileHandle.standardError.write(Data(line.utf8))
        }
        return count
    }
}
