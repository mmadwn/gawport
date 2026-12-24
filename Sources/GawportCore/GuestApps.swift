import Foundation

/// An app as the launcher shows it.
public struct GuestApp: Codable, Equatable, Identifiable, Sendable {
    public let package: String
    /// In the guest's language; the package when it is not known.
    public let name: String
    /// Another one after every install of the app. Empty when it is not known.
    public let version: String
    /// Came with Android, so it cannot be uninstalled.
    public let isSystem: Bool
    /// Calls itself a game. Android sets the frame rate of nothing else. Nil when the helper did not say.
    public var isGame: Bool?
    /// Switched off: on the device, and doing nothing there until somebody switches it on. Nil when it is on.
    public var isOff: Bool?

    public var id: String { package }
}

/// The apps of an instance with their names and icons, kept on the Mac so that
/// they show at once, also while it is stopped.
public enum GuestApps {
    private struct Record: Codable {
        /// Differs as soon as an app or the language of the guest did.
        var state: String
        var apps: [GuestApp]
        /// The engine in which the helper failed at this state. It would fail again until something changes.
        var failedIn: Int32?
    }

    private static func folder(_ instance: Instance) -> URL {
        GawportPaths.support.appendingPathComponent("apps/\(instance.avdName)")
    }

    private static func record(_ instance: Instance) -> Record? {
        (try? Data(contentsOf: folder(instance).appendingPathComponent("apps.json")))
            .flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    /// The apps when they were last listed.
    public static func lastSeen(_ instance: Instance) -> [GuestApp] { record(instance)?.apps ?? [] }

    /// A PNG of 192 pixels, or nil when the app has none. It fills its square,
    /// so cut it to a shape where it is shown.
    public static func icon(of app: GuestApp, on instance: Instance) -> URL? {
        let file = iconFile(app, in: folder(instance))
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    private static func iconFile(_ app: GuestApp, in folder: URL) -> URL {
        folder.appendingPathComponent("\(app.package)-\(app.version).png")
    }

    /// The apps of a running instance, by name. Cheap while nothing changed.
    /// Without the helper these are the installed packages, without icons.
    public static func list(_ instance: Instance) throws -> [GuestApp] {
        let adb = try Actions.adb(for: instance)
        // An install changes the path of its app, even one of the same version.
        let state = try adb.shell("(getprop persist.sys.locale; pm list packages -f -e) | md5sum", timeout: Adb.probeTimeout)
        let last = record(instance), engine = EngineProcess.pid(of: instance) ?? 0
        if let last, last.state == state, last.failedIn == nil || last.failedIn == engine { return last.apps }
        do {
            let found = try parse(GuestHelper.call("apps", on: adb))
            let apps = found.map(\.app).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            try keep(Record(state: state, apps: apps), icons: found, in: folder(instance))
            return apps
        } catch {
            GuestHelper.note("the apps have no names and icons: \(error.localizedDescription)", in: instance.logFile)
            // Those that are still installed keep what was known about them.
            let installed = try Set(adb.packages()), known = (last?.apps ?? []).filter { installed.contains($0.package) }
            let new = try adb.packages("-3").filter { package in !known.contains { $0.package == package } }
            let apps = known + new.map { GuestApp(package: $0, name: $0, version: "", isSystem: false) }
            try? keep(Record(state: state, apps: apps, failedIn: engine), icons: nil, in: folder(instance))
            return apps
        }
    }

    /// Without icons, those that are there stay.
    private static func keep(_ record: Record, icons: [(app: GuestApp, icon: Data)]?, in folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for (app, icon) in icons ?? [] where !icon.isEmpty { try icon.write(to: iconFile(app, in: folder), options: .atomic) }
        try JSONEncoder().encode(record).write(to: folder.appendingPathComponent("apps.json"), options: .atomic)
        guard let icons else { return }
        // Icons of versions that are gone.
        let current = Set(icons.map { iconFile($0.app, in: folder).lastPathComponent })
        for file in try fm.contentsOfDirectory(atPath: folder.path) where file.hasSuffix(".png") && !current.contains(file) {
            try? fm.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    static func forget(_ instance: Instance) { try? FileManager.default.removeItem(at: folder(instance)) }

    /// Reads what `Helper.listApps` writes: fields of a length and its bytes,
    /// five to an app, up to an empty one. The guest is not to be trusted with
    /// the names of files on the Mac.
    static func parse(_ data: Data) throws -> [(app: GuestApp, icon: Data)] {
        func require(_ isFine: Bool) throws {
            guard isFine else { throw GawportError.failed("the guest helper sent a list that is damaged") }
        }
        let start = data.range(of: Data("gawport-apps".utf8))
        try require(start != nil)
        var rest = data[start!.upperBound...]
        func field() throws -> Data {
            try require(rest.count >= 4)
            let length = rest.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            rest = rest.dropFirst(4)
            try require(rest.count >= length)
            defer { rest = rest.dropFirst(length) }
            return rest.prefix(length)
        }
        func text() throws -> String { String(decoding: try field(), as: UTF8.self) }

        var found: [(app: GuestApp, icon: Data)] = []
        while case let package = try text(), !package.isEmpty {
            let name = try text().split(whereSeparator: \.isWhitespace).joined(separator: " "), version = try text()
            try require(package.range(of: "^[A-Za-z0-9_.]+$", options: .regularExpression) != nil
                        && version.range(of: "^[0-9-]+$", options: .regularExpression) != nil)
            let kinds = try text().split(separator: " ")
            found.append((GuestApp(package: package, name: name.isEmpty ? package : name, version: version,
                                   isSystem: kinds.contains("system"), isGame: kinds.contains("game") ? true : kinds.contains("other") ? false : nil,
                                   isOff: kinds.contains("off") ? true : nil),
                          Data(try field())))
        }
        try require(!found.isEmpty)
        return found
    }
}
