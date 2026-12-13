import Foundation

/// Hardware preferences for one instance: the single place that validates
/// limits and maps them to `config.ini`.
public struct InstancePreferences: Equatable, Sendable {
    public static let coreRange = 1...16
    public static let memoryRange = 1024...16384
    public static let widthRange = 320...4096
    public static let heightRange = 320...4096
    public static let dpiRange = 120...640

    public var cores: Int
    public var memoryMB: Int
    public var width: Int
    public var height: Int
    public var dpi: Int

    public init(cores: Int, memoryMB: Int, width: Int, height: Int, dpi: Int) throws {
        self.cores = cores
        self.memoryMB = memoryMB
        self.width = width
        self.height = height
        self.dpi = dpi
        try validate()
    }

    public init(_ instance: Instance) {
        cores = instance.cores
        memoryMB = instance.memoryMB
        width = instance.width
        height = instance.height
        dpi = instance.dpi
    }

    /// Reads the values the emulator will actually use, so out-of-band edits to
    /// `config.ini` are honored instead of silently overwritten.
    public static func load(_ instance: Instance) throws -> InstancePreferences {
        let cfg = try ConfigFile(url: instance.configFile)
        func value(_ key: String, _ fallback: Int) -> Int {
            cfg[key].flatMap(Int.init) ?? fallback
        }
        return try InstancePreferences(
            cores: value("hw.cpu.ncore", instance.cores),
            memoryMB: value("hw.ramSize", instance.memoryMB),
            width: value("hw.lcd.width", instance.width),
            height: value("hw.lcd.height", instance.height),
            dpi: value("hw.lcd.density", instance.dpi))
    }

    public func validate() throws {
        guard Self.coreRange.contains(cores) else {
            throw NemuError.failed("Cores must be between \(Self.coreRange.lowerBound) and \(Self.coreRange.upperBound).")
        }
        guard Self.memoryRange.contains(memoryMB) else {
            throw NemuError.failed("Memory must be between \(Self.memoryRange.lowerBound) and \(Self.memoryRange.upperBound) MB.")
        }
        guard Self.widthRange.contains(width) else {
            throw NemuError.failed("Width must be between \(Self.widthRange.lowerBound) and \(Self.widthRange.upperBound).")
        }
        guard Self.heightRange.contains(height) else {
            throw NemuError.failed("Height must be between \(Self.heightRange.lowerBound) and \(Self.heightRange.upperBound).")
        }
        guard Self.dpiRange.contains(dpi) else {
            throw NemuError.failed("DPI must be between \(Self.dpiRange.lowerBound) and \(Self.dpiRange.upperBound).")
        }
    }

    public func write(to config: inout ConfigFile) {
        config["hw.cpu.ncore"] = String(cores)
        config["hw.ramSize"] = String(memoryMB)
        config["hw.lcd.width"] = String(width)
        config["hw.lcd.height"] = String(height)
        config["hw.lcd.density"] = String(dpi)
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
