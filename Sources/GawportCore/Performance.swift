import Foundation

/// Hardware settings that belong together, sized to this Mac.
public enum PerformanceProfile: String, CaseIterable, Sendable {
    /// Several instances at once, or an older Mac.
    case economy
    case balanced
    /// One demanding game at 120 Hz.
    case high

    /// Leaves the display's size alone: that is a matter of the game, not of speed.
    public func applied(to hardware: InstancePreferences, cores: Int = ProcessInfo.processInfo.activeProcessorCount,
                        memoryMB: Int = Int(ProcessInfo.processInfo.physicalMemory >> 20)) -> InstancePreferences {
        var result = hardware
        switch self {
        case .economy: (result.cores, result.memoryMB, result.refreshRate) = (2, 2048, 60)
        case .balanced: (result.cores, result.memoryMB, result.refreshRate) = (4, 4096, 60)
        case .high:
            // macOS and the engine's own threads need room next to the guest.
            (result.cores, result.memoryMB, result.refreshRate) = (min(max(cores - 4, 4), 8), min(max(memoryMB / 3, 4096), 8192), 120)
        }
        return result
    }
}

/// What turns the guest's Vulkan into Metal.
public enum GraphicsDriver: String, Codable, CaseIterable, Sendable {
    /// The engine's choice: KosmicKrisp from macOS 26 on, else MoltenVK.
    case automatic
    /// Runs more games.
    case kosmickrisp
    /// Faster at very high resolutions.
    case moltenvk

    public static let thisMacOS = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

    /// KosmicKrisp is built on what Metal can do since macOS 26.
    public func isAvailable(onMacOS version: Int = thisMacOS) -> Bool { self != .kosmickrisp || version >= 26 }

    func validate(onMacOS version: Int) throws {
        guard isAvailable(onMacOS: version) else { throw GawportError.failed(tr("The graphics driver KosmicKrisp needs macOS 26 or later.")) }
    }

    /// `ANDROID_EMU_VK_ICD` looks like the right name, but the engine overwrites it.
    public func environment(onMacOS version: Int = thisMacOS) -> [String: String] {
        self == .automatic || !isAvailable(onMacOS: version) ? [:] : ["ANDROID_EMU_VK_SELECT_ICD": rawValue]
    }
}

extension Engine {
    /// Gives the instance's threads what the rest of the Mac leaves over, or
    /// treats it like any other app again. It keeps running either way.
    public static func setBackground(_ instance: Instance, _ isBackground: Bool) throws {
        guard let pid = EngineProcess.pid(of: instance) else { return }
        let result = try Shell.run(URL(fileURLWithPath: "/usr/sbin/taskpolicy"),
                                   [isBackground ? "-b" : "-B", "-p", String(pid)], timeout: 5)
        guard result.ok else { throw GawportError.failed(result.combined) }
    }

    /// Frame rates a display can show evenly. Android ignores any other.
    public static func frameRates(at refreshRate: Int) -> [Int] {
        (1...4).filter { refreshRate % $0 == 0 }.map { refreshRate / $0 }.filter { $0 >= 30 }
    }

    /// Android 15 and later hold games at 60 FPS whatever the display can do.
    /// Lifts that to the instance's refresh rate, or sets the rate chosen for
    /// the app; does nothing for apps that are not games.
    public static func matchFrameRate(_ instance: Instance, of package: String) {
        guard let display = try? InstancePreferences.load(instance).refreshRate else { return }
        let chosen = GawportSettings.load().frameRates[package]
        guard chosen != nil || display > 60 else { return }
        // Chosen on a display with another rate: the next lower one that fits.
        let rate = frameRates(at: display).first { $0 <= chosen ?? display } ?? display
        _ = try? adb(instance)?.shell("cmd game set --fps \(rate) \(package)", timeout: Adb.probeTimeout)
    }
}

extension Actions {
    /// Chooses an app's frame rate on every instance; nil follows the display.
    public static func setFrameRate(_ rate: Int?, of package: String, on instance: Instance) throws {
        let possible = try Engine.frameRates(at: InstancePreferences.load(instance).refreshRate)
        if let rate, !possible.contains(rate) {
            throw GawportError.failed("This display can show \(possible.map(String.init).joined(separator: ", ")) FPS, not \(rate).")
        }
        do {
            _ = try adb(for: instance).shell(rate.map { "cmd game set --fps \($0) \(package)" } ?? "cmd game reset \(package)",
                                             timeout: Adb.probeTimeout)
        } catch let error where error.localizedDescription.contains("not of game type") {
            throw GawportError.failed(tr("Android only sets the frame rate of games, and \(package) does not call itself one."))
        }
        try GawportSettings.update { $0.frameRates[package] = rate }
        if rate == nil { Engine.matchFrameRate(instance, of: package) }
    }

    public struct Freed: Sendable {
        public let memoryMB: Int
        public let diskMB: Int
    }

    /// Closes apps in the guest's background and clears app caches. The space
    /// is free for the guest again; the disk file on the Mac does not shrink,
    /// because the engine's disk does not pass on what the guest deletes.
    public static func freeUp(_ instance: Instance) throws -> Freed {
        let adb = try adb(for: instance)
        func free() throws -> (memory: Int, disk: Int) {
            let out = try adb.shell("grep MemAvailable /proc/meminfo; df -k /data | tail -1", timeout: Adb.probeTimeout)
            let lines = out.split(separator: "\n").map { $0.split(separator: " ") }
            guard lines.count == 2, lines[0].count > 1, lines[1].count > 3,
                  let memory = Int(lines[0][1]), let disk = Int(lines[1][3]) else { throw GawportError.failed(tr("Unexpected answer: \(out)")) }
            return (memory / 1024, disk / 1024)
        }
        let before = try free()
        _ = try adb.shell("am kill-all; pm trim-caches 999G", timeout: 60)
        Thread.sleep(forTimeInterval: 2)
        let after = try free()
        return Freed(memoryMB: max(0, after.memory - before.memory), diskMB: max(0, after.disk - before.disk))
    }
}
