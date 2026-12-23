import Foundation

/// Hardware preferences for one instance: the single place that validates
/// limits and maps them to `config.ini`.
public struct InstancePreferences: Equatable, Sendable {
    public static let coreRange = 1...16
    public static let memoryRange = 1024...16384
    public static let widthRange = 320...4096
    public static let heightRange = 320...4096
    public static let dpiRange = 120...640
    /// Above 60, games also need their own override; see `Engine.matchFrameRate`.
    public static let refreshRates = [60, 90, 120]

    public var cores: Int
    public var memoryMB: Int
    public var width: Int
    public var height: Int
    public var dpi: Int
    public var refreshRate: Int

    /// What a new instance gets.
    public static var standard: InstancePreferences {
        InstancePreferences(unchecked: 4, 4096, 720, 1600, 320, 60)
    }

    private init(unchecked cores: Int, _ memoryMB: Int, _ width: Int, _ height: Int, _ dpi: Int, _ refreshRate: Int) {
        (self.cores, self.memoryMB) = (cores, memoryMB)
        (self.width, self.height, self.dpi, self.refreshRate) = (width, height, dpi, refreshRate)
    }

    public init(cores: Int, memoryMB: Int, width: Int, height: Int, dpi: Int, refreshRate: Int = 60) throws {
        self.cores = cores
        self.memoryMB = memoryMB
        self.width = width
        self.height = height
        self.dpi = dpi
        self.refreshRate = refreshRate
        try validate()
    }

    /// Reads the values the emulator will actually use, so out-of-band edits to
    /// `config.ini` are honored instead of silently overwritten.
    public static func load(_ instance: Instance) throws -> InstancePreferences {
        let cfg = try ConfigFile(url: instance.configFile)
        func value(_ key: String, _ fallback: Int) -> Int {
            cfg[key].flatMap(megabytes) ?? fallback
        }
        return try InstancePreferences(
            cores: value("hw.cpu.ncore", instance.cores),
            memoryMB: value("hw.ramSize", instance.memoryMB),
            width: value("hw.lcd.width", instance.width),
            height: value("hw.lcd.height", instance.height),
            dpi: value("hw.lcd.density", instance.dpi),
            refreshRate: value("hw.lcd.vsync", 60))
    }

    /// Newer emulators also write sizes as "4096M" or "4G".
    static func megabytes(_ text: String) -> Int? {
        let digits = text.prefix { $0.isNumber }
        guard let number = Int(digits) else { return nil }
        return text.dropFirst(digits.count).uppercased().hasPrefix("G") ? number * 1024 : number
    }

    public func validate() throws {
        guard Self.coreRange.contains(cores) else {
            throw GawportError.failed(tr("Cores must be between \(Self.coreRange.lowerBound) and \(Self.coreRange.upperBound)."))
        }
        guard Self.memoryRange.contains(memoryMB) else {
            throw GawportError.failed(tr("Memory must be between \(Self.memoryRange.lowerBound) and \(Self.memoryRange.upperBound) MB."))
        }
        guard Self.widthRange.contains(width) else {
            throw GawportError.failed(tr("Width must be between \(Self.widthRange.lowerBound) and \(Self.widthRange.upperBound)."))
        }
        guard Self.heightRange.contains(height) else {
            throw GawportError.failed(tr("Height must be between \(Self.heightRange.lowerBound) and \(Self.heightRange.upperBound)."))
        }
        guard Self.dpiRange.contains(dpi) else {
            throw GawportError.failed(tr("DPI must be between \(Self.dpiRange.lowerBound) and \(Self.dpiRange.upperBound)."))
        }
        guard Self.refreshRates.contains(refreshRate) else {
            throw GawportError.failed(tr("Refresh rate must be 60, 90 or 120."))
        }
    }

    public func write(to config: inout ConfigFile) {
        config["hw.cpu.ncore"] = String(cores)
        config["hw.ramSize"] = String(memoryMB)
        config["hw.lcd.width"] = String(width)
        config["hw.lcd.height"] = String(height)
        config["hw.lcd.density"] = String(dpi)
        config["hw.lcd.vsync"] = String(refreshRate)
    }

    public func applied(to instance: Instance) -> Instance {
        var updated = instance
        updated.cores = cores
        updated.memoryMB = memoryMB
        updated.width = width
        updated.height = height
        updated.dpi = dpi
        return updated
    }
}

/// A partial update. Explicit fields win over a named preset, and the
/// overridden preset values are reported instead of silently discarded.
public struct PreferencesPatch: Equatable, Sendable {
    public var cores: Int?
    public var memoryMB: Int?
    public var width: Int?
    public var height: Int?
    public var dpi: Int?
    public var refreshRate: Int?

    public init(cores: Int? = nil, memoryMB: Int? = nil, width: Int? = nil,
                height: Int? = nil, dpi: Int? = nil, refreshRate: Int? = nil) {
        self.cores = cores
        self.memoryMB = memoryMB
        self.width = width
        self.height = height
        self.dpi = dpi
        self.refreshRate = refreshRate
    }
}

public struct SettingsConflict: Equatable, Sendable {
    public enum Field: String, Sendable {
        case cores, memory, width, height, dpi
    }

    public let field: Field
    public let explicit: Int
    public let preset: Int

    public init(field: Field, explicit: Int, preset: Int) {
        self.field = field
        self.explicit = explicit
        self.preset = preset
    }
}

public struct SettingsRequest: Sendable {
    public var explicit: PreferencesPatch
    public var preset: ResolutionPreset?

    public init(explicit: PreferencesPatch = PreferencesPatch(),
                preset: ResolutionPreset? = nil) {
        self.explicit = explicit
        self.preset = preset
    }

    /// Applies the preset, then the explicit fields on top of it.
    public func resolve(over base: InstancePreferences) throws
        -> (preferences: InstancePreferences, conflicts: [SettingsConflict]) {
        var result = base
        var conflicts: [SettingsConflict] = []

        if let preset {
            result.width = preset.width
            result.height = preset.height
            result.dpi = preset.dpi
            if let w = explicit.width, w != preset.width {
                conflicts.append(SettingsConflict(field: .width, explicit: w, preset: preset.width))
            }
            if let h = explicit.height, h != preset.height {
                conflicts.append(SettingsConflict(field: .height, explicit: h, preset: preset.height))
            }
            if let d = explicit.dpi, d != preset.dpi {
                conflicts.append(SettingsConflict(field: .dpi, explicit: d, preset: preset.dpi))
            }
        }

        if let value = explicit.cores { result.cores = value }
        if let value = explicit.memoryMB { result.memoryMB = value }
        if let value = explicit.width { result.width = value }
        if let value = explicit.height { result.height = value }
        if let value = explicit.dpi { result.dpi = value }
        if let value = explicit.refreshRate { result.refreshRate = value }

        try result.validate()
        return (result, conflicts)
    }
}

/// Hardware settings as someone types them. Nothing is dropped on the way: what
/// is not a number, or is out of range, is an error that names the field.
public struct HardwareDraft: Equatable, Sendable {
    public var cores: String
    public var memoryMB: String
    public var width: String
    public var height: String
    public var dpi: String
    public var refreshRate: Int

    public init(_ hardware: InstancePreferences) {
        (cores, memoryMB) = (String(hardware.cores), String(hardware.memoryMB))
        (width, height, dpi) = (String(hardware.width), String(hardware.height), String(hardware.dpi))
        refreshRate = hardware.refreshRate
    }

    /// The preset these numbers spell out, if any.
    public var preset: ResolutionPreset? {
        get { ResolutionPreset.all.first { [String($0.width), String($0.height), String($0.dpi)] == [width, height, dpi] } }
        set {
            guard let newValue else { return }
            (width, height, dpi) = (String(newValue.width), String(newValue.height), String(newValue.dpi))
        }
    }

    /// Fills in a profile and keeps the display's size.
    public mutating func apply(_ profile: PerformanceProfile) {
        let filled = HardwareDraft(profile.applied(to: .standard))
        (cores, memoryMB, refreshRate) = (filled.cores, filled.memoryMB, filled.refreshRate)
    }

    /// Whether the numbers are this profile's; the refresh rate may differ.
    public func has(_ profile: PerformanceProfile) -> Bool {
        let filled = HardwareDraft(profile.applied(to: .standard))
        return (cores, memoryMB) == (filled.cores, filled.memoryMB)
    }

    public mutating func show(_ device: DeviceModel) {
        (width, height, dpi) = (String(device.width), String(device.height), String(device.dpi))
    }

    public func shows(_ device: DeviceModel) -> Bool {
        [width, height, dpi] == [String(device.width), String(device.height), String(device.dpi)]
    }

    public func parsed() throws -> InstancePreferences {
        func number(_ text: String, _ field: String) throws -> Int {
            guard let value = Int(text.trimmingCharacters(in: .whitespaces)) else {
                throw GawportError.failed(tr("\(field) needs a whole number, not “\(text)”."))
            }
            return value
        }
        return try InstancePreferences(
            cores: number(cores, "CPU cores"), memoryMB: number(memoryMB, "Memory"), width: number(width, "Width"),
            height: number(height, "Height"), dpi: number(dpi, "DPI"), refreshRate: refreshRate)
    }
}
