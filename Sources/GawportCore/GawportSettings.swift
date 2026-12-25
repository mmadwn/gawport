import Foundation

/// Choices that hold for every instance, shared by the app and `gawport`.
public struct GawportSettings: Codable, Equatable, Sendable {
    /// Nil leaves the choice to `EngineBinary.automatic`.
    public var enginePath: String?
    /// Instances that are not being played give way to the one that is.
    public var slowsBackground = false
    /// Asks GitHub for a newer Gawport, once a day.
    public var checksForUpdates = true
    /// Frame rates chosen per app. Others follow the instance's display.
    public var frameRates: [String: Int] = [:]

    private static var file: URL { GawportPaths.support.appendingPathComponent("settings.json") }

    public init() {}

    /// Every field is optional in the file, so an older one keeps its choices.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enginePath = try c.decodeIfPresent(String.self, forKey: .enginePath)
        slowsBackground = try c.decodeIfPresent(Bool.self, forKey: .slowsBackground) ?? false
        checksForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checksForUpdates) ?? true
        frameRates = try c.decodeIfPresent([String: Int].self, forKey: .frameRates) ?? [:]
    }

    public static func load() -> GawportSettings {
        guard let data = try? Data(contentsOf: file) else { return GawportSettings() }
        return (try? JSONDecoder().decode(GawportSettings.self, from: data)) ?? GawportSettings()
    }

    public func save() throws {
        try GawportPaths.ensure()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.file, options: .atomic)
    }

    /// Changes the settings as they are on disk now.
    public static func update(_ change: (inout GawportSettings) -> Void) throws {
        var settings = load()
        change(&settings)
        try settings.save()
    }
}
