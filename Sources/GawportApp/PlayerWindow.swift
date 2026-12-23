import AppKit
import GawportCore
import GawportGRPC
import GawportInput

/// One running instance in a window: connects to its engine, keeps the stream
/// matched to the window, and keeps the window matched to the guest's screen.
final class PlayerWindowController: NSWindowController, NSWindowDelegate {
    let instance: Instance
    private let surface: PlayerSurface
    private let chrome: PlayerChrome
    var onClose: (() -> Void)?
    var onFocusChange: (() -> Void)?

    private var link: EmulatorLink?
    private var watcher: GuestWatcher?
    private var stream: PixelSize?
    private var timer: Timer?
    private var ticks = 0
    private var hideChrome: DispatchWorkItem?
    private var resizeStream: DispatchWorkItem?
    private var closed = false
    /// The package in front, whose controls are in use.
    private var app: String?
    private var macro: MacroRecorder?
    private var recorder: ScreenRecorder?
    private var playing: Task<Void, Never>?
    private var mirrors = false
    var otherPlayers: () -> [PlayerWindowController] = { [] }
    private let stats = FrameStats()
    private let guestQueue = DispatchQueue(label: "gawport.player.guest")

    init(instance: Instance) {
        self.instance = instance
        let panel = PixelSize(instance.width, instance.height)
        surface = PlayerSurface(geometry: DisplayGeometry(panel: panel), keymap: Keymap.load(app: nil, avd: instance.avdName))
        chrome = PlayerChrome(name: instance.name, detail: tr("connecting"))
        let window = NSWindow(contentRect: .zero,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = instance.name
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.collectionBehavior = .fullScreenPrimary
        window.isReleasedWhenClosed = false
        window.contentView = surface
        window.initialFirstResponder = surface
        window.delegate = self
        shapeWindow()
        window.center()

        surface.onToggleFullscreen = { [weak self] in self?.toggleFullscreen() }
        surface.onMouseActivity = { [weak self] in self?.revealChrome() }
        surface.onResize = { [weak self] in
            self?.matchStreamToWindow()
            self?.fitChrome()
        }
        surface.onPaste = { [weak self] in self?.paste() }
        surface.onControlsEdited = { [weak self] in self?.setGameControls(on: true) }
        surface.input.onAction = { [weak self] in self?.acted($0) }
        surface.input.onTouch = { [weak self] x, y, down, finger in
            self?.link?.touch(x: x, y: y, down: down, finger: finger)
        }
        surface.input.onKey = { [weak self] code, down in self?.link?.key(code, down: down) }

        installChrome()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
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
        surface.showMessage(tr("Waiting for \(instance.name) to start…"))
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

    private func attach(_ link: EmulatorLink) {
        self.link = link
        stream = nil
        link.onDisconnect = { [weak self] in self?.detach() }
        link.onStreamFailure = { [weak self] reason in
            guard let self else { return }
            surface.showMessage(tr("No picture from \(instance.name): \(reason)"))
        }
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

    private func detach() {
        guard !closed, link != nil else { return }
        if recorder != nil { toggleRecording() }
        link?.shutdown()
        link = nil
        watcher?.stop()
        watcher = nil
        connect()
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

    private func handle(_ event: GuestEvent) {
        switch event {
        case .rotation(let turns): apply(rotation: turns)
        case .typing(let typing): surface.input.isTyping = typing
        case .app(let package): switched(to: package)
        }
    }

    /// Game controls belong to the app in front.
    private func switched(to package: String) {
        guard package != app, !surface.isEditingControls else { return }
        app = package
        surface.input.keymap = Keymap.load(app: package, avd: instance.avdName)
        chrome.setGameControls(on: surface.input.keymap.isOn)
        let instance = instance
        guestQueue.async { Engine.matchFrameRate(instance, of: package) }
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
        if turned { shapeWindow() }
        matchStreamToWindow()
    }

    /// Gives the window the picture's shape, keeping the size the user chose.
    private func shapeWindow() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let picture = surface.geometry.upright
        let shape = CGSize(width: picture.width, height: picture.height)
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let old = surface.bounds.size
        let longSide = old.width > 0 ? max(old.width, old.height) : screen.height * 0.8
        let scale = min(longSide / max(shape.width, shape.height),
                        screen.width * 0.95 / shape.width, screen.height * 0.95 / shape.height)
        let size = CGSize(width: (shape.width * scale).rounded(), height: (shape.height * scale).rounded())
        window.contentAspectRatio = shape
        window.contentMinSize = CGSize(width: shape.width * 240 / min(shape.width, shape.height),
                                       height: shape.height * 240 / min(shape.width, shape.height))
        var frame = window.frame
        frame.origin.x = min(max(frame.midX - size.width / 2, screen.minX), screen.maxX - size.width)
        frame.origin.y = min(max(frame.midY - size.height / 2, screen.minY), screen.maxY - size.height)
        frame.size = size
        window.setFrame(frame, display: true)
    }

    private func tick() {
        ticks += 1
        if ticks % 5 == 0, link != nil { refreshDisplay() }
        let fps = stats.lap(stream: stream)
        guard surface.renderer.hasFrame, let stream else { return chrome.update(detail: tr("waiting"), streaming: false) }
        chrome.update(detail: "\(stream) · " + (fps > 0 ? "\(fps) fps" : tr("idle")), streaming: true)
    }

    // MARK: Clipboard

    private func paste() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        link?.setClipboard(text) { [weak self] in self?.surface.input.shortcut("v") }
    }

    // MARK: Chrome

    private func installChrome() {
        chrome.onControl = { [weak self] in self?.perform($0) }
        chrome.onHover = { [weak self] hovering in
            hovering ? self?.keepChrome() : self?.scheduleChromeHide()
        }
        surface.addSubview(chrome)
        NSLayoutConstraint.activate([
            chrome.leadingAnchor.constraint(greaterThanOrEqualTo: surface.leadingAnchor, constant: 12),
            chrome.trailingAnchor.constraint(lessThanOrEqualTo: surface.trailingAnchor, constant: -12),
            chrome.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
            chrome.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -12),
        ])
        chrome.setGameControls(on: surface.input.keymap.isOn)
        fitChrome()
        scheduleChromeHide()
    }

    private func fitChrome() { chrome.fit(into: surface.bounds.width - 24) }

    private func revealChrome() {
        keepChrome()
        scheduleChromeHide()
    }

    private func keepChrome() {
        hideChrome?.cancel()
        chrome.isHidden = false
        setChromeAlpha(1)
    }

    /// The window buttons come and go with the controls: they sit on top of
    /// Android's clock.
    private func setChromeAlpha(_ alpha: CGFloat) {
        chrome.animator().alphaValue = alpha
        // Their bar, not the buttons: with those transparent, macOS neither
        // closes nor minimizes the window, not even from the keyboard.
        window?.standardWindowButton(.closeButton)?.superview?.animator().alphaValue = alpha
    }

    private func scheduleChromeHide() {
        hideChrome?.cancel()
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                self?.setChromeAlpha(0)
            } completionHandler: {
                MainActor.assumeIsolated {
                    if self?.chrome.alphaValue == 0 { self?.chrome.isHidden = true }
                }
            }
        }
        hideChrome = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    private func perform(_ control: PlayerControl) {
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
        case .fullscreen: toggleFullscreen()
        }
    }

    // MARK: Game controls

    private func setGameControls(on: Bool) {
        surface.input.keymap.isOn = on
        chrome.setGameControls(on: on)
        do { try surface.input.keymap.save(app: app, avd: instance.avdName) } catch {
            flash(tr("Could not save the controls: \(error.localizedDescription)"))
        }
    }

    func toggleControlsEditor() { surface.toggleControlsEditor() }

    func controlsMenu() -> NSMenu {
        let menu = NSMenu()
        let isOn = surface.input.keymap.isOn
        menu.add(tr("Use Game Controls"), isOn: isOn) { [weak self] in self?.setGameControls(on: !isOn) }
        menu.add(tr("Edit Controls…  ⌘K")) { [weak self] in self?.toggleControlsEditor() }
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
            do { try Macro.delete(name) } catch { self?.flash(error.localizedDescription) }
        }
        menu.addItem(.separator())
        menu.add(tr("Shake Phone")) { [weak self] in
            guard let link = self?.link else { return }
            Task { try? await link.shake() }
        }
        menu.add(tr("Mirror Input to Other Players"), isOn: mirrors) { [weak self] in self?.mirrors.toggle() }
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
        flash(tr("Recording. Stop it from the game controls menu."))
    }

    private func finishMacro(_ recorder: MacroRecorder) {
        self.macro = nil
        let macro = recorder.finish()
        guard !macro.steps.isEmpty else { return flash(tr("Nothing was recorded")) }
        guard let name = NSAlert.ask(tr("Save Macro"), tr("Name"), text: app ?? tr("Macro")) else { return }
        do { try macro.save(as: name) } catch { return flash(error.localizedDescription) }
        flash(tr("Saved macro \(name)"))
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
        } catch { flash(error.localizedDescription) }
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
                case .success(let file): self?.flash(tr("Saved \(file.lastPathComponent)"))
                case .failure(let error): self?.flash(tr("Screenshot failed: \(error.localizedDescription)"))
                }
            }
        }
    }

    private func toggleRecording() {
        if let recorder {
            self.recorder = nil
            chrome.setRecording(false)
            matchStreamToWindow()
            Task {
                do {
                    let file = try await recorder.finish(link)
                    flash(tr("Saved \(file.lastPathComponent) in Movies › Gawport Recordings"))
                } catch { flash(tr("Recording failed: \(error.localizedDescription)")) }
            }
        } else if let link {
            do {
                recorder = try ScreenRecorder(surface.geometry.upright, renderer: surface.renderer, link: link, name: instance.name)
                chrome.setRecording(true)
                matchStreamToWindow()
            } catch { flash(tr("Recording failed: \(error.localizedDescription)")) }
        }
    }

    /// A short note over the picture.
    private func flash(_ text: String) {
        let label = NSTextField(labelWithString: " \(text) ")
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .white
        label.drawsBackground = true
        label.backgroundColor = NSColor.black.withAlphaComponent(0.65)
        label.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -68),
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { label.removeFromSuperview() }
    }

    // MARK: Window

    func toggleFullscreen() { window?.toggleFullScreen(nil) }

    func windowDidEnterFullScreen(_ notification: Notification) { chrome.setFullscreen(true) }

    func windowDidExitFullScreen(_ notification: Notification) {
        chrome.setFullscreen(false)
        // The guest may have rotated while the window could not follow.
        shapeWindow()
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
