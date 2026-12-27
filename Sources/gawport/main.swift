import Foundation
import GawportCore
import GawportGRPC
import GawportInput

let usage = """
gawport: Android devices on this Mac, from the command line

  gawport setup [--image ID] [--accept-terms]
      download what is missing from Google; without the flag, show Google's terms
  gawport list                    your devices: number, name, files, screen, power, state, port
  gawport create <name> [hardware] [--image ID] [--device ID] [--storage GB]
  gawport images                  Android versions on this Mac, for --image
  gawport devices                 real phones and tablets, for --device
  gawport config <name> [hardware] [--preset NAME]
      hardware: --cores N --ram MB --width W --height H --dpi D --hz 60|90|120
                --profile economy|balanced|high --driver automatic|kosmickrisp|moltenvk
  gawport presets                 screens, for --preset
  gawport prefs <name>            the hardware of a device
  gawport boot <name> [--windowed] [--cold] [--snapshot NAME] [--wait]
      start a device; --cold starts it fresh, --wait returns once Android is ready
  gawport stop <name>
  gawport status <name>
  gawport delete <name>           move a device to the Trash
  gawport rename <name> <new name>
  gawport clone <name> <new name>
  gawport backup <name> <file>
  gawport restore <file> [<new name>]
  gawport snapshots <name>
  gawport snapshot-save <name> <snapshot>
  gawport snapshot-delete <name> <snapshot>
  gawport shot <name> <out.png>
  gawport record <name> <out.mp4> [--seconds N]
  gawport notifications <name>
  gawport install <name> <file>   .apk, .apks, .apkm or .xapk
  gawport apps <name>             name and package of every app
  gawport launch <name> <package>
  gawport uninstall <name> <package>
  gawport fps <name> <package> <rate>|auto   only for apps that call themselves games
  gawport graphics <name> <package> on|off
      draw an app with ANGLE, for a game that crashes or draws wrongly; from the next time it is opened
  gawport home <name>             set Gawport's home screen and switch off the apps that few people need
  gawport app <name> <package> on|off   switch one of Android's own apps on or off
  gawport wallpaper <name>        set Gawport's wallpaper
  gawport free <name>             close background apps, clear app caches
  gawport eco <name> on|off       let it run only on what the Mac has to spare
  gawport gps <name> <latitude> <longitude>
  gawport battery <name> [<percent> [--charging]]
  gawport shake <name>
  gawport airplane <name> on|off
  gawport proxy <name> <host:port>|off
  gawport root <name> on|off      only on devices without the Play Store
  gawport camera <name> mac|test        applies the next time it starts
  gawport microphone <name> on|off      applies the next time it starts
  gawport send <name> <file>...   copy files to Downloads on the device
  gawport sync <name>             sync the shared folder once
  gawport tap <name> <x> <y> [--times N] [--every MS]
      x and y are fractions of the picture, from 0 to 1
  gawport macros
  gawport play <name> <macro> [--times N | --loop] [--speed X]
  gawport engine [<path>|auto]    show or choose the Android Emulator that devices run on
  gawport version                 the version of Gawport
"""

/// The command line after the command: positional words, `--flag`s and
/// `--option value`s. Everything has to be used, so a typo is an error
/// instead of a silent default.
struct Arguments {
    private var words: [String]

    init(_ words: [String]) { self.words = words }

    mutating func flag(_ name: String) -> Bool {
        guard let i = words.firstIndex(of: name) else { return false }
        words.remove(at: i)
        return true
    }

    mutating func option(_ name: String) throws -> String? {
        guard let i = words.firstIndex(of: name) else { return nil }
        guard i + 1 < words.count, !words[i + 1].hasPrefix("--") else {
            throw GawportError.failed("\(name) needs a value.")
        }
        defer { words.removeSubrange(i...(i + 1)) }
        return words[i + 1]
    }

    mutating func number(_ name: String) throws -> Int? {
        guard let text = try option(name) else { return nil }
        guard let value = Int(text) else { throw GawportError.failed("\(name) needs a number, not “\(text)”.") }
        return value
    }

    mutating func decimal(_ name: String) throws -> Double? {
        guard let text = try option(name) else { return nil }
        guard let value = Double(text), value > 0 else { throw GawportError.failed("\(name) needs a number above 0, not “\(text)”.") }
        return value
    }

    /// A position on the picture.
    mutating func fraction(_ what: String) throws -> Double {
        let text = try word(what)
        guard let value = Double(text), (0...1).contains(value) else {
            throw GawportError.failed("\(what) runs from 0 to 1, not “\(text)”.")
        }
        return value
    }

    /// The next positional word, or nil when there is none.
    mutating func optionalWord() -> String? {
        words.first?.hasPrefix("--") == false ? words.removeFirst() : nil
    }

    mutating func word(_ what: String) throws -> String {
        guard let word = optionalWord() else { throw GawportError.failed("Missing \(what). See gawport without arguments.") }
        return word
    }

    mutating func instance() throws -> Instance {
        try Engine.refresh(InstanceStore.shared.find(word("device name")))
    }

    mutating func hardware() throws -> PreferencesPatch {
        try PreferencesPatch(cores: number("--cores"), memoryMB: number("--ram"), width: number("--width"),
                             height: number("--height"), dpi: number("--dpi"), refreshRate: number("--hz"))
    }

    /// "on" or "off".
    mutating func isOn() throws -> Bool {
        let text = try word("on or off")
        guard ["on", "off"].contains(text) else { throw GawportError.failed("Say on or off, not “\(text)”.") }
        return text == "on"
    }

    mutating func choice<T: RawRepresentable & CaseIterable>(_ name: String, _: T.Type) throws -> T? where T.RawValue == String {
        guard let text = try option(name) else { return nil }
        guard let value = T(rawValue: text) else {
            throw GawportError.failed("\(name) is one of \(T.allCases.map(\.rawValue).joined(separator: ", ")), not “\(text)”.")
        }
        return value
    }

    func finish() throws {
        guard let extra = words.first else { return }
        throw GawportError.failed("Unknown argument “\(extra)”.")
    }
}

/// Runs input against a running instance and returns once it has arrived.
@MainActor
func play(on instance: Instance, _ actions: (PlayerInput) async throws -> Void) async throws {
    guard let access = Engine.grpcAccess(instance) else { throw GawportError.failed("\(instance.name) is not running.") }
    var geometry = DisplayGeometry(panel: PixelSize(instance.width, instance.height))
    if let state = Engine.adb(instance)?.displayState() { (geometry.logical, geometry.rotation) = state }
    let link = EmulatorLink(access), input = PlayerInput(geometry: geometry)
    input.onTouch = { link.touch(x: $0, y: $1, down: $2, finger: $3) }
    input.onKey = { link.key($0, down: $1) }
    try await actions(input)
    await link.finishInput()
    link.shutdown()
}

@MainActor
func run(_ command: String, _ args: inout Arguments) async throws {
    let store = InstanceStore.shared
    switch command {
    case "setup":
        let accepts = args.flag("--accept-terms"), image = try args.option("--image")
        try args.finish()
        let index = try await SdkIndex.fetch()
        var packages = index.missing()
        if let image {
            guard let offer = index[image] else { throw GawportError.failed("Google does not offer \(image) for this Mac.") }
            packages.removeAll { SystemImage(id: $0.id) != nil }
            if !SystemImage.installed.contains(where: { $0.id == image }) { packages.append(offer) }
        }
        guard !packages.isEmpty else { return print("everything is installed") }
        for p in packages { print("\(p.id)\t\(p.version)\t\(p.bytes / 1_000_000) MB\(p.isUntestedEngine ? "\tuntested" : "")") }
        guard accepts else {
            print("\n" + index.terms(of: packages) + "\n\nRun gawport setup --accept-terms to accept these terms and download.")
            return
        }
        for p in packages {
            print("downloading \(p.id)")
            try await SdkInstaller.install(p) { step in
                if step == .unpacking(0) { print("unpacking \(p.id)") }
            }
        }
        print("ready")

    case "list":
        try args.finish()
        let all = store.all.map(Engine.refresh)
        if all.isEmpty { print("no devices") }
        for i in all {
            print("\(i.id)\t\(i.name)\t\(i.avdName)\t\(i.width)x\(i.height)\t\(i.cores)c/\(i.memoryMB)MB\t"
                + "\(i.isRunning ? "running" : "stopped")\tport \(i.port)")
        }

    case "create":
        let name = try args.word("name")
        var base = try args.choice("--profile", PerformanceProfile.self)?.applied(to: .standard) ?? .standard
        if let id = try args.option("--device") {
            guard let device = DeviceModel.all.first(where: { $0.id == id }) else {
                throw GawportError.failed("Unknown device \(id). Use gawport devices.")
            }
            base = device.applied(to: base)
        }
        let hardware = try SettingsRequest(explicit: args.hardware()).resolve(over: base).preferences
        let driver = try args.choice("--driver", GraphicsDriver.self) ?? .automatic
        let image = try args.option("--image") ?? Engine.playImage, storage = try args.number("--storage") ?? 16
        try args.finish()
        let i = try Engine.create(name: name, hardware: hardware, driver: driver, systemImage: image, storageGB: storage)
        print("created \(i.id) \(i.name) (\(i.avdName)), port \(i.port)")

    case "version":
        try args.finish()
        print(AppVersion.installed?.description ?? "a local build, without a version")

    case "presets":
        try args.finish()
        ResolutionPreset.all.forEach { print("\($0.name)\t\($0.label)") }

    case "prefs":
        let instance = try args.instance()
        try args.finish()
        let prefs = try InstancePreferences.load(instance)
        print("cores:   \(prefs.cores)  (\(InstancePreferences.coreRange))")
        print("memory:  \(prefs.memoryMB) MB  (\(InstancePreferences.memoryRange))")
        print("display: \(prefs.width)x\(prefs.height) @ \(prefs.dpi)  (w \(InstancePreferences.widthRange), "
            + "h \(InstancePreferences.heightRange), dpi \(InstancePreferences.dpiRange))")
        print("refresh: \(prefs.refreshRate) Hz  (\(InstancePreferences.refreshRates))")
        print("driver:  \((instance.graphicsDriver ?? .automatic).rawValue)")

    case "config":
        let instance = try args.instance()
        let preset = try args.option("--preset").map { name in
            guard let preset = ResolutionPreset.named(name) else {
                throw GawportError.failed("Unknown preset \(name). Use gawport presets.")
            }
            return preset
        }
        let request = try SettingsRequest(explicit: args.hardware(), preset: preset)
        let profile = try args.choice("--profile", PerformanceProfile.self)
        let driver = try args.choice("--driver", GraphicsDriver.self)
        try args.finish()
        let now = try InstancePreferences.load(instance)
        let (prefs, conflicts) = try request.resolve(over: profile?.applied(to: now) ?? now)
        for c in conflicts {
            print("conflict \(c.field.rawValue): explicit \(c.explicit) overrides preset \(c.preset)")
        }
        let i = try Engine.updateSettings(instance, to: prefs, driver: driver)
        print("\(i.name): \(i.cores)c/\(i.memoryMB)MB \(i.width)x\(i.height)@\(i.dpi) \(prefs.refreshRate)Hz")

    case "boot":
        let instance = try args.instance()
        let windowed = args.flag("--windowed"), cold = args.flag("--cold"), wait = args.flag("--wait")
        let snapshot = try args.option("--snapshot")
        try args.finish()
        let pid = try Engine.boot(instance, headless: !windowed, cold: cold, snapshot: snapshot, monitored: false)
        try spawnMonitor(of: instance, engine: pid)
        var space = LowSpace()
        space.look(run: Date())
        if let words = space.words { FileHandle.standardError.write(Data("\(words)\n".utf8)) }
        let started = "started \(instance.name): pid \(pid), \(instance.serial)"
        guard wait else { return print(started) }
        // Said at once, it stood next to the reason why the start had failed.
        Engine.runBootMonitor(instance, engine: pid)
        let life = LifecycleStore.shared.snapshot(instance.avdName)
        guard life.phase == .ready else { throw GawportError.failed(life.statusLine()) }
        print(started)
        print("ready")

    case "monitor":
        let instance = try args.instance(), text = try args.word("PID of the emulator")
        try args.finish()
        guard let pid = Int32(text) else { throw GawportError.failed("A PID is a number, not “\(text)”.") }
        Engine.followBoot(instance, engine: pid)

    case "home":
        let instance = try args.instance()
        try args.finish()
        // Read now: afterwards they are off.
        _ = try? GuestApps.list(instance)
        let whatGoesOff = GuestHome.whatGoesOff(on: instance)
        try GuestHome.use(on: instance)
        print("\(instance.name) has Gawport's home screen")
        print(whatGoesOff)

    case "graphics":
        let instance = try args.instance(), package = try args.word("package"), isOn = try args.isOn()
        try args.finish()
        try OtherGraphics.set(isOn, for: package, on: instance)
        print("\(package): \(isOn ? "on" : "off")")

    case "app":
        let instance = try args.instance(), package = try args.word("package"), isOn = try args.isOn()
        try args.finish()
        try GuestHome.setOn(isOn, package, on: instance)
        print("\(package): \(isOn ? "on" : "off")")

    case "wallpaper":
        let instance = try args.instance()
        try args.finish()
        try Wallpaper.use(on: instance)
        print("\(instance.name) has Gawport's wallpaper")

    case "stop":
        let instance = try args.instance()
        try args.finish()
        // Nobody waits for an answer in a script, so this says it and goes on.
        let room = Room.toSave(instance), isLost = instance.isRunning && !room.isEnough
        if isLost { FileHandle.standardError.write(Data("\(room.unsaved)\n".utf8)) }
        Engine.stop(instance, progress: { print($0) }, discardState: isLost)
        print("stopped \(instance.name)")

    case "delete":
        let instance = try args.instance()
        try args.finish()
        try Engine.delete(instance)
        print("deleted \(instance.name)")

    case "rename":
        let instance = try args.instance(), name = try args.word("new name")
        try args.finish()
        print("renamed \(instance.name) -> \(try Engine.rename(instance, to: name).name)")

    case "clone":
        let instance = try args.instance(), name = try args.word("new name")
        try args.finish()
        let copy = try Engine.clone(instance, named: name)
        print("cloned \(instance.name) -> \(copy.name) (\(copy.avdName)), port \(copy.port)")

    case "backup":
        let instance = try args.instance(), file = URL(fileURLWithPath: try args.word("backup file"))
        try args.finish()
        try Engine.backUp(instance, to: file)
        print("backed up \(instance.name) to \(file.path)")

    case "restore":
        let file = URL(fileURLWithPath: try args.word("backup file")), name = args.optionalWord()
        try args.finish()
        let i = try Engine.restoreBackup(file, named: name)
        print("restored \(i.name) (\(i.avdName)), port \(i.port)")

    case "record":
        let instance = try args.instance(), file = URL(fileURLWithPath: try args.word("output file"))
        let seconds = try args.number("--seconds") ?? 10
        try args.finish()
        guard (1...3600).contains(seconds) else { throw GawportError.failed("--seconds runs from 1 to 3600.") }
        try Actions.record(instance, seconds: seconds, to: file)
        print("recorded \(seconds) s to \(file.path)")

    case "notifications":
        let instance = try args.instance()
        try args.finish()
        for n in try Actions.notifications(instance) { print("\(n.package)\t\(n.title)\t\(n.text)") }

    case "status":
        let instance = try args.instance()
        try args.finish()
        printStatus(instance)

    case "snapshots":
        let infos = Engine.snapshotInfos(try args.instance())
        try args.finish()
        print(infos.isEmpty ? "no snapshots" : infos.map(\.label).joined(separator: "\n"))

    case "snapshot-save":
        let instance = try args.instance(), name = try args.word("snapshot name")
        try args.finish()
        try Engine.saveSnapshot(instance, name: name) { print($0) }

    case "snapshot-delete":
        let instance = try args.instance(), name = try args.word("snapshot name")
        try args.finish()
        try Engine.deleteSnapshot(instance, name: name) { print($0) }

    case "shot":
        let instance = try args.instance(), file = try args.word("output file")
        try args.finish()
        let png = try Actions.screenshotPNG(instance)
        try png.write(to: URL(fileURLWithPath: file))
        print("wrote \(file) (\(png.count) bytes)")

    case "install":
        let instance = try args.instance(), file = try args.word("app file")
        try args.finish()
        try AppPackage.install(URL(fileURLWithPath: file), on: instance)
        print("installed \(URL(fileURLWithPath: file).lastPathComponent)")

    case "apps":
        let instance = try args.instance()
        try args.finish()
        for app in try GuestApps.list(instance) { print("\(app.name)\t\(app.package)\(app.isOff == true ? "\toff" : "")") }

    case "launch":
        let instance = try args.instance(), package = try args.word("package")
        try args.finish()
        try Actions.launch(instance, packageID: package)
        print("launched \(package)")

    case "uninstall":
        let instance = try args.instance(), package = try args.word("package")
        try args.finish()
        try Actions.uninstall(instance, packageID: package)
        print("uninstalled \(package)")

    case "fps":
        let instance = try args.instance(), package = try args.word("package"), text = try args.word("frame rate")
        try args.finish()
        guard text == "auto" || Int(text) != nil else { throw GawportError.failed("Frame rate is a number or auto.") }
        try Actions.setFrameRate(Int(text), of: package, on: instance)
        print("\(package): \(text)")

    case "free":
        let instance = try args.instance()
        try args.finish()
        let freed = try Actions.freeUp(instance)
        print("freed \(freed.memoryMB) MB of memory and \(freed.diskMB) MB of storage in \(instance.name)")

    case "eco":
        let instance = try args.instance(), isOn = try args.isOn()
        try args.finish()
        guard instance.isRunning else { throw GawportError.failed("\(instance.name) is not running.") }
        try Engine.setBackground(instance, isOn)
        print("eco \(isOn ? "on" : "off") for \(instance.name)")

    case "images":
        try args.finish()
        for image in SystemImage.installed { print("\(image.id)\t\(image.allowsRoot ? "root" : "Play Store")") }

    case "devices":
        try args.finish()
        for device in DeviceModel.all { print("\(device.id)\t\(device.name)") }

    case "gps":
        let instance = try args.instance()
        let place = try Coordinate(args.word("latitude") + " " + args.word("longitude"))
        try args.finish()
        try await EmulatorLink.use(instance) { try await $0.setLocation(place) }
        print("\(instance.name) is at \(place.latitude), \(place.longitude)")

    case "battery":
        let instance = try args.instance(), isCharging = args.flag("--charging"), text = args.optionalWord()
        try args.finish()
        let battery = try await EmulatorLink.use(instance) { link in
            if let text {
                guard let level = Int(text) else { throw GawportError.failed("A battery level is a number, not “\(text)”.") }
                try await link.setBattery(.init(level: level, isCharging: isCharging))
            }
            return try await link.battery()
        }
        print("\(battery.level)%\(battery.isCharging ? ", charging" : "")")

    case "shake":
        let instance = try args.instance()
        try args.finish()
        try await EmulatorLink.use(instance) { try await $0.shake() }

    case "airplane":
        let instance = try args.instance(), isOn = try args.isOn()
        try args.finish()
        try Actions.setAirplaneMode(instance, isOn)

    case "proxy":
        let instance = try args.instance(), text = try args.word("host:port or off")
        try args.finish()
        try Actions.setProxy(instance, text == "off" ? nil : text)
        print("proxy: \(try Actions.proxy(instance) ?? "none")")

    case "root":
        let instance = try args.instance(), isOn = try args.isOn()
        try args.finish()
        try Actions.setRoot(instance, isOn)
        print(isOn ? "adb shell is root" : "adb shell is a normal user")

    case "camera":
        let instance = try args.instance(), text = try args.word("mac or test")
        try args.finish()
        guard ["mac", "test"].contains(text) else { throw GawportError.failed("The camera is mac or test.") }
        store.update(instance.id) { $0.usesMacCamera = text == "mac" }

    case "microphone":
        let instance = try args.instance(), isOn = try args.isOn()
        try args.finish()
        store.update(instance.id) { $0.usesMacMicrophone = isOn }

    case "send":
        let instance = try args.instance()
        var files = [URL(fileURLWithPath: try args.word("file"))]
        while let file = args.optionalWord() { files.append(URL(fileURLWithPath: file)) }
        try args.finish()
        try Actions.send(files, to: instance)
        print("sent \(files.count) to Downloads")

    case "sync":
        let instance = try args.instance()
        try args.finish()
        let count = try SharedFolder.sync(instance)
        print("\(count) changed; folder: \(SharedFolder.macFolder(of: instance).path)")

    case "tap":
        let instance = try args.instance(), x = try args.fraction("x"), y = try args.fraction("y")
        let times = try args.number("--times") ?? 1, every = try args.number("--every") ?? 100
        try args.finish()
        guard times > 0, every >= 20 else { throw GawportError.failed("--times starts at 1 and --every at 20 ms.") }
        try await play(on: instance) { input in
            for i in 0..<times {
                if i > 0 { try await Task.sleep(for: .milliseconds(every / 2)) }
                input.perform(.touch(x: x, y: y, down: true, finger: 1))
                try await Task.sleep(for: .milliseconds(max(every / 2, 30)))
                input.perform(.touch(x: x, y: y, down: false, finger: 1))
            }
        }

    case "macros":
        try args.finish()
        print(Macro.names.isEmpty ? "no macros; record one in the window of a device" : Macro.names.joined(separator: "\n"))

    case "play":
        let instance = try args.instance(), macro = try Macro.load(args.word("macro name"))
        let loops = args.flag("--loop"), times = try args.number("--times") ?? 1
        let speed = try args.decimal("--speed") ?? 1
        try args.finish()
        try await play(on: instance) { input in
            await macro.play(times: loops ? nil : times, speed: speed) { input.perform($0) }
        }

    case "engine":
        if let choice = args.optionalWord() {
            var settings = GawportSettings.load()
            settings.enginePath = choice == "auto" ? nil : URL(fileURLWithPath: choice).standardizedFileURL.path
            try settings.save()
        }
        try args.finish()
        printEngines()

    default:
        throw GawportError.failed(usage)
    }
}

func printStatus(_ instance: Instance) {
    let adb = Engine.adb(instance)
    let booted = instance.isRunning && adb?.isBooted() == true
    Engine.observe(instance, booted: booted)
    let life = LifecycleStore.shared.snapshot(instance.avdName), steps = life.milestones
    print("running: \(instance.isRunning)")
    print("booted:  \(booted)")
    print("phase:   \(life.phase.rawValue)")
    print("progress: \(life.statusLine())")
    if let failure = life.failure {
        print("failure: \(failure.kind.rawValue)" + (failure.message.isEmpty ? "" : " — \(failure.message)"))
        print("recovery: \(failure.recovery.map(\.rawValue).joined(separator: ","))")
    }
    for (label, end) in [("grpc:    ", steps.grpcReadyAt), ("booted:  ", steps.bootCompletedAt),
                         ("frame:   ", steps.firstFrameAt)] {
        if let s = steps.seconds(from: steps.spawnedAt, to: end) { print(label + String(format: "%.2fs", s)) }
    }
    if booted, let adb {
        print("model:   \((try? adb.shell("getprop ro.product.model")) ?? "")")
        print("android: \((try? adb.shell("getprop ro.build.version.release")) ?? "")")
    }
}

func printEngines() {
    let current = EngineBinary.current
    var engines = EngineBinary.installed
    if let current, !engines.contains(current) { engines.insert(current, at: 0) }
    if engines.isEmpty { print("Android Emulator is not installed") }
    for engine in engines {
        print("\(engine == current ? "*" : " ") \(engine.label)  \(engine.url.path)\(engine.standing.map { "  (\($0))" } ?? "")")
    }
}

/// Follows the boot after this command returned, so `status` has its progress.
func spawnMonitor(of instance: Instance, engine: Int32) throws {
    guard let me = Bundle.main.executableURL else { return }
    let process = Process()
    process.executableURL = me
    process.arguments = ["monitor", instance.id, String(engine)]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
}

// Inside Gawport.app the CLI would answer in the Mac's language; scripts read it.
UserDefaults.standard.setVolatileDomain(["AppleLanguages": ["en"]], forName: UserDefaults.argumentDomain)

var words = Array(CommandLine.arguments.dropFirst())
do {
    guard !words.isEmpty else { throw GawportError.failed(usage) }
    let command = words.removeFirst()
    var arguments = Arguments(words)
    try await run(command, &arguments)
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
