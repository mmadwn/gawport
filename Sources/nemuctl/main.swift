import Foundation
import NemuCore

let store = InstanceStore.shared

func find(_ needle: String) -> Instance? {
    guard let inst = store.get(needle) else {
        FileHandle.standardError.write(Data("No instance named \(needle)\n".utf8))
        return nil
    }
    return inst
}

func printUsage() {
    print("""
    nemuctl — Android emulator instance manager

      nemuctl list
      nemuctl create <name> [--cores N] [--ram MB] [--width W] [--height H] [--dpi D] [--hz 60|90|120]
      nemuctl config <name> [--cores N] [--ram MB] [--width W] [--height H] [--dpi D] [--hz 60|90|120]
                         [--preset 720p|1080p|1440p]
      nemuctl presets
      nemuctl prefs <name>
      nemuctl boot <name> [--windowed] [--cold] [--snapshot NAME] [--wait]
      nemuctl stop <name>
      nemuctl delete <name>
      nemuctl rename <name> <new name>
      nemuctl status <name>
      nemuctl snapshots <name>
      nemuctl snapshot-save <name> <snapshot>
      nemuctl snapshot-delete <name> <snapshot>
      nemuctl shot <name> <out.png>
      nemuctl install <name> <app.apk>
      nemuctl apps <name>
      nemuctl launch <name> <package>
      nemuctl engine [<path>|auto]    show or pick the emulator build
    """)
}

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { printUsage(); exit(1) }
args.removeFirst()

func option(_ name: String) -> String? {
    guard let idx = args.firstIndex(of: name), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

switch command {
case "list":
    if store.all.isEmpty { print("no instances") }
    for inst in store.all {
        let state = Engine.refresh(inst).isRunning ? "running" : "stopped"
        print("\(inst.id)\t\(inst.name)\t\(inst.avdName)\t\(inst.width)x\(inst.height)\t\(inst.cores)c/\(inst.memoryMB)MB\t\(state)\tport \(inst.port)")
    }

case "create":
    guard let name = args.first, !name.hasPrefix("--") else { printUsage(); exit(1) }
    do {
        let inst = try Engine.create(
            name: name,
            cores: Int(option("--cores") ?? "4") ?? 4,
            memoryMB: Int(option("--ram") ?? "4096") ?? 4096,
            width: Int(option("--width") ?? "720") ?? 720,
            height: Int(option("--height") ?? "1600") ?? 1600,
            dpi: Int(option("--dpi") ?? "320") ?? 320,
            refreshRate: Int(option("--hz") ?? "60") ?? 60
        )
        print("created \(inst.id) \(inst.name) (\(inst.avdName)), port \(inst.port)")
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }

case "presets":
    for preset in ResolutionPreset.all {
        print("\(preset.name)\t\(preset.label)")
    }

case "prefs":
    guard let inst = find(args[0]) else { exit(1) }
    do {
        let prefs = try InstancePreferences.load(inst)
        print("cores:   \(prefs.cores)  (\(InstancePreferences.coreRange))")
        print("memory:  \(prefs.memoryMB) MB  (\(InstancePreferences.memoryRange))")
        print("display: \(prefs.width)x\(prefs.height) @ \(prefs.dpi)  (w \(InstancePreferences.widthRange), h \(InstancePreferences.heightRange), dpi \(InstancePreferences.dpiRange))")
        print("refresh: \(prefs.refreshRate) Hz  (\(InstancePreferences.refreshRates))")
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }

case "config":
    guard let inst = find(args[0]) else { exit(1) }
    var preset: ResolutionPreset?
    if let wanted = option("--preset") {
        guard let found = ResolutionPreset.named(wanted) else {
            FileHandle.standardError.write(Data("Unknown preset \(wanted). Use nemuctl presets.\n".utf8))
            exit(1)
        }
        preset = found
    }
    do {
        let current = try InstancePreferences.load(inst)
        let request = SettingsRequest(
            explicit: PreferencesPatch(
                cores: option("--cores").flatMap { Int($0) },
                memoryMB: option("--ram").flatMap { Int($0) },
                width: option("--width").flatMap { Int($0) },
                height: option("--height").flatMap { Int($0) },
                dpi: option("--dpi").flatMap { Int($0) },
                refreshRate: option("--hz").flatMap { Int($0) }),
            preset: preset)
        let (prefs, conflicts) = try request.resolve(over: current)
        for conflict in conflicts {
            print("conflict \(conflict.field.rawValue): explicit \(conflict.explicit) overrides preset \(conflict.preset)")
        }
        let updated = try Engine.updateSettings(inst, to: prefs)
        print("\(updated.name): \(updated.cores)c/\(updated.memoryMB)MB \(updated.width)x\(updated.height)@\(updated.dpi) \(prefs.refreshRate)Hz")
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }

case "boot":
    guard let inst = find(args[0]) else { exit(1) }
    do {
        let pid = try Engine.boot(inst, headless: !args.contains("--windowed"),
                                  cold: args.contains("--cold"),
                                  snapshot: option("--snapshot"))
        print("booted pid \(pid) on \(inst.serial)")
        if args.contains("--wait") {
            Engine.runBootMonitor(inst)
            print(LifecycleStore.shared.snapshot(inst.avdName).phase == .ready ? "ready" : "timeout")
        } else {
            spawnMonitor(named: inst.name)
        }
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }

case "monitor":
    guard let inst = find(args[0]) else { exit(1) }
    Engine.runBootMonitor(inst)

case "stop":
    guard let inst = find(args[0]) else { exit(1) }
    Engine.stop(inst) { phase in print(phase) }
    print("stopped \(inst.name)")

case "delete":
    guard let inst = find(args[0]) else { exit(1) }
    do {
        try Engine.delete(inst)
        print("deleted \(inst.name)")
    } catch {
        FileHandle.standardError.write(Data("delete failed: \(error.localizedDescription)\n".utf8))
        exit(1)
    }

case "snapshot-save":
    guard args.count >= 2, let inst = find(args[0]) else { printUsage(); exit(1) }
    do {
        try Engine.saveSnapshot(inst, name: args[1]) { print($0) }
    } catch {
        FileHandle.standardError.write(Data("snapshot save failed: \(error.localizedDescription)\n".utf8))
        exit(1)
    }

case "snapshot-delete":
    guard args.count >= 2, let inst = find(args[0]) else { printUsage(); exit(1) }
    do {
        try Engine.deleteSnapshot(inst, name: args[1]) { print($0) }
    } catch {
        FileHandle.standardError.write(Data("snapshot delete failed: \(error.localizedDescription)\n".utf8))
        exit(1)
    }

case "snapshots":
    guard let inst = find(args.first ?? "") else { exit(1) }
    let infos = Engine.snapshotInfos(inst)
    if infos.isEmpty { print("no snapshots") }
    for info in infos { print(info.label) }

case "rename":
    guard args.count >= 2, let inst = find(args[0]) else { printUsage(); exit(1) }
    do {
        let updated = try Engine.rename(inst, to: args[1])
        print("renamed \(inst.name) -> \(updated.name)")
    } catch {
        FileHandle.standardError.write(Data("rename failed: \(error.localizedDescription)\n".utf8))
        exit(1)
    }

case "status":
    guard let inst = find(args[0]) else { exit(1) }
    let adb = Engine.adb(inst)
    let booted = adb?.isBooted() ?? false
    let running = Engine.refresh(inst).isRunning
    LifecycleStore.shared.observe(inst.avdName, running: running,
                                   grpcOpen: Engine.grpcReady(inst), booted: booted)
    let life = LifecycleStore.shared.snapshot(inst.avdName)
    print("running: \(running)")
    print("booted:  \(adb?.isBooted() ?? false)")
    print("phase:   \(life.phase.rawValue)")
    print("progress: \(life.statusLine())")
    if let failure = life.failure {
        print("failure: \(failure.kind.rawValue) — \(failure.message)")
        print("recovery: \(failure.recovery.map(\.rawValue).joined(separator: ","))")
    }
    if let s = life.milestones.seconds(from: life.milestones.spawnedAt, to: life.milestones.grpcReadyAt) {
        print(String(format: "grpc:    %.2fs", s))
    }
    if let b = life.milestones.seconds(from: life.milestones.spawnedAt, to: life.milestones.bootCompletedAt) {
        print(String(format: "booted:  %.2fs", b))
    }
    if let f = life.milestones.seconds(from: life.milestones.spawnedAt, to: life.milestones.firstFrameAt) {
        print(String(format: "frame:   %.2fs", f))
    }
    if let adb, adb.isBooted() {
        print("model:   \((try? adb.shell("getprop ro.product.model")) ?? "")")
        print("android: \((try? adb.shell("getprop ro.build.version.release")) ?? "")")
    }

case "shot":
    guard args.count >= 2, let inst = find(args[0]) else { exit(1) }
    do {
        let png = try Actions.screenshotPNG(inst)
        try png.write(to: URL(fileURLWithPath: args[1]))
        print("wrote \(args[1]) (\(png.count) bytes)")
    } catch {
        FileHandle.standardError.write(Data("screenshot failed: \(error.localizedDescription)\n".utf8))
        exit(1)
    }

case "install":
    guard args.count >= 2, let inst = find(args[0]) else { exit(1) }
    let apk = URL(fileURLWithPath: args[1])
    do {
        let result = try Actions.install(inst, apk: apk)
        print(result.combined)
        exit(result.ok ? 0 : 1)
    } catch {
        FileHandle.standardError.write(Data("install failed: \(error.localizedDescription)\n".utf8))
        exit(1)
    }

case "apps":
    guard let inst = find(args[0]), let adb = Engine.adb(inst) else { exit(1) }
    print((try? adb.thirdPartyPackages().joined(separator: "\n")) ?? "")

case "launch":
    guard args.count >= 2, let inst = find(args[0]) else { exit(1) }
    let result = try? Actions.launch(inst, packageID: args[1])
    print(result?.combined ?? "launch failed")

case "engine":
    if let choice = args.first {
        var settings = NemuSettings.load()
        settings.enginePath = choice == "auto" ? nil : URL(fileURLWithPath: choice).standardizedFileURL.path
        do { try settings.save() } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
    let current = EngineBinary.current
    for engine in EngineBinary.installed + [current].compactMap({ $0 }).filter({ !EngineBinary.installed.contains($0) }) {
        let note = engine.isSupported ? "" : "  (too old, needs \(EngineBinary.minimumVersion))"
        print("\(engine == current ? "*" : " ") \(engine.label)  \(engine.url.path)\(note)")
    }
    if current == nil { print("no engine installed") }

default:
    printUsage()
    exit(1)
}

private func spawnMonitor(named name: String) {
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    guard exe.lastPathComponent == "nemuctl" else { return }
    let process = Process()
    process.executableURL = exe
    process.arguments = ["monitor", name]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try? process.run()
}
