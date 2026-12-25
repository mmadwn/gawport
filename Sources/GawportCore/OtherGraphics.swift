import Foundation

/// Android can draw a single app through ANGLE, which turns OpenGL into Vulkan, instead of through the image's own
/// OpenGL. Some games only run that way. It is the choice that Android's developer options offer for each app:
/// two lists of the same length, one of packages and one of what draws them.
///
/// Not for a whole device: the engine saves no state while anything draws with Vulkan.
public enum OtherGraphics {
    private static let packages = "angle_gl_driver_selection_pkgs", values = "angle_gl_driver_selection_values"
    /// The games that this device was given it for. It is kept on the device, so that it goes back in time together
    /// with the lists when a snapshot is loaded, and comes along with a copy.
    private static let given = "gawport_graphics_given"
    static let angle = "angle"

    /// One line of both lists.
    struct Choice: Equatable { var package: String; var value: String }

    /// The games that need it, whose file in `Resources/controls` says `usesAngle`.
    static var games: [String] {
        guard let folder = GawportPaths.bundled("controls", or: "GAWPORT_CONTROLS"),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        struct Game: Decodable { var usesAngle: Bool? }
        return files.filter { file in
            file.pathExtension == "json" && (try? JSONDecoder().decode(Game.self, from: Data(contentsOf: file)))?.usesAngle == true
        }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    /// Sets it for our games once per device, whether they are there yet or not: they may come from the Play Store,
    /// and have to find it at their first start. What somebody chose for one, here or in Android, stays.
    static func giveOnce(to instance: Instance) {
        let games = games
        guard !games.isEmpty, let adb = Engine.adb(instance) else { return }
        do {
            let known = try setting(given, adb), new = games.filter { !known.contains($0) }
            guard !new.isEmpty else { return }
            let old = try choices(adb)
            let added = new.filter { game in !old.contains { $0.package == game } }
            if !added.isEmpty { try write(old + added.map { Choice(package: $0, value: angle) }, adb) }
            try put(given, known + new, adb)
        } catch { GuestHelper.note("the games that need the other graphics did not get them: \(error.localizedDescription)", in: instance.logFile) }
    }

    /// The apps that Android draws with it.
    public static func apps(on instance: Instance) throws -> Set<String> {
        try Set(choices(Actions.adb(for: instance)).filter { $0.value == angle }.map(\.package))
    }

    /// From the next time that the app is opened.
    public static func set(_ isOn: Bool, for package: String, on instance: Instance) throws {
        guard package.range(of: "^[A-Za-z0-9_.]+$", options: .regularExpression) != nil else { throw GawportError.failed(tr("\(package) has no app to open.")) }
        let adb = try Actions.adb(for: instance)
        try write(choices(adb).filter { $0.package != package } + (isOn ? [Choice(package: package, value: angle)] : []), adb)
        // Or one of ours, switched off before it was given, would come back.
        let known = try setting(given, adb)
        if !known.contains(package), games.contains(package) { try put(given, known + [package], adb) }
    }

    // MARK: - The lists

    private static func choices(_ adb: Adb) throws -> [Choice] {
        try pair(setting(packages, adb), setting(values, adb))
    }

    /// Android ignores both lists when one is longer, so then nothing in them counted.
    static func pair(_ packages: [String], _ values: [String]) -> [Choice] {
        packages.count == values.count ? zip(packages, values).map(Choice.init) : []
    }

    private static func write(_ choices: [Choice], _ adb: Adb) throws {
        try put(packages, choices.map(\.package), adb)
        try put(values, choices.map(\.value), adb)
    }

    private static func setting(_ name: String, _ adb: Adb) throws -> [String] {
        let text = try adb.shell("settings get global \(name)", timeout: Adb.probeTimeout).trimmingCharacters(in: .whitespacesAndNewlines)
        return text == "null" ? [] : text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func put(_ name: String, _ list: [String], _ adb: Adb) throws {
        // The device had these words before us, and they go through its shell.
        let text = list.joined(separator: ",").replacingOccurrences(of: "'", with: "")
        _ = try adb.shell(text.isEmpty ? "settings delete global \(name)" : "settings put global \(name) '\(text)'", timeout: Adb.probeTimeout)
    }
}
