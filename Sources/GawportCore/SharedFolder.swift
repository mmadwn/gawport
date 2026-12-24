import Foundation

/// Keeps a folder on the Mac and one in the guest the same. What changed on
/// one side since the last sync goes to the other; when both changed, the newer
/// file wins. Deletions carry over too, on the Mac by way of the Trash.
public enum SharedFolder {
    public struct File: Codable, Equatable, Sendable {
        /// Whole seconds: that is all adb keeps.
        public var modified: Int
        public var size: Int

        public init(modified: Int, size: Int) { (self.modified, self.size) = (modified, size) }
    }

    public typealias Listing = [String: File]

    public enum Step: Equatable, Sendable {
        case push(String), pull(String), deleteOnMac(String), deleteInGuest(String)
    }

    static let guest = "/sdcard/Gawport Shared"

    public static func macFolder(of instance: Instance) -> URL {
        let name = instance.name.replacingOccurrences(of: "/", with: "-")
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Gawport Shared/\(name)")
    }

    /// Works out what to do from both listings and the one agreed on last time.
    public static func plan(mac: Listing, guest: Listing, last: Listing) -> [Step] {
        Set(mac.keys).union(guest.keys).sorted().compactMap { path in
            let old = last[path]
            switch (mac[path], guest[path]) {
            case (let m?, let g?):
                if m == g { return nil }
                if m == old { return .pull(path) }
                if g == old { return .push(path) }
                return m.modified >= g.modified ? .push(path) : .pull(path)
            case (let m?, nil): return m == old ? .deleteOnMac(path) : .push(path)
            case (nil, let g?): return g == old ? .deleteInGuest(path) : .pull(path)
            case (nil, nil): return nil
            }
        }
    }

    /// Runs one sync and returns how many files moved.
    @discardableResult
    public static func sync(_ instance: Instance) throws -> Int {
        let adb = try Actions.adb(for: instance), folder = macFolder(of: instance)
        let record = GawportPaths.support.appendingPathComponent("shared/\(instance.avdName).json")
        let last = (try? JSONDecoder().decode(Listing.self, from: Data(contentsOf: record))) ?? [:]
        // An empty answer would read as "everything was deleted".
        let made = try adb.run(["shell", "mkdir -p '\(guest)' && echo ready"], timeout: Adb.probeTimeout)
        guard made.ok, made.out == "ready" else { throw GawportError.failed(tr("The storage of the device is not ready yet. Try again in a moment.")) }
        if !last.isEmpty, !FileManager.default.fileExists(atPath: folder.path) {
            throw GawportError.failed(tr("“\(folder.path)” is gone. Put it back, or switch the shared folder off and on."))
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let steps = plan(mac: list(folder), guest: try list(adb), last: last)
        for step in steps { try run(step, adb, folder) }
        if steps.isEmpty, !last.isEmpty || list(folder).isEmpty { return 0 }
        try FileManager.default.createDirectory(at: record.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Only what both sides now agree on; a file that changed meanwhile is new next time.
        let mac = list(folder), now = try list(adb)
        try JSONEncoder().encode(mac.filter { now[$0.key] == $0.value }).write(to: record, options: .atomic)
        return steps.count
    }

    /// Forgets the last sync, so switching off and on again deletes nothing.
    public static func forget(_ instance: Instance) {
        try? FileManager.default.removeItem(at: GawportPaths.support.appendingPathComponent("shared/\(instance.avdName).json"))
    }

    private static func run(_ step: Step, _ adb: Adb, _ folder: URL) throws {
        func check(_ result: CommandResult) throws {
            guard result.ok else { throw GawportError.failed(result.combined) }
        }
        switch step {
        case .push(let path):
            try check(adb.run(["push", folder.appendingPathComponent(path).path, "\(guest)/\(path)"]))
        case .pull(let path):
            let target = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try check(adb.run(["pull", "-a", "\(guest)/\(path)", target.path]))
        case .deleteOnMac(let path):
            try FileManager.default.trashItem(at: folder.appendingPathComponent(path), resultingItemURL: nil)
        case .deleteInGuest(let path):
            try check(adb.run(["shell", "rm -f \(quoted("\(guest)/\(path)"))"], timeout: Adb.probeTimeout))
        }
    }

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func list(_ folder: URL) -> Listing {
        var files: Listing = [:]
        // By path, because it yields paths relative to the folder.
        guard let all = FileManager.default.enumerator(atPath: folder.path) else { return files }
        while let path = all.nextObject() as? String {
            if (path as NSString).lastPathComponent.hasPrefix(".") {
                all.skipDescendants()
                continue
            }
            guard let attributes = all.fileAttributes, attributes[.type] as? FileAttributeType == .typeRegular,
                  let date = attributes[.modificationDate] as? Date, let size = attributes[.size] as? Int else { continue }
            files[path] = File(modified: Int(date.timeIntervalSince1970), size: size)
        }
        return files
    }

    private static func list(_ adb: Adb) throws -> Listing {
        let result = try adb.run(["shell", "cd '\(guest)' && find . -type f ! -path '*/.*' -exec stat -c '%Y %s %n' {} + && echo end"],
                                 timeout: 60)
        guard result.ok, result.out.hasSuffix("end") else { throw GawportError.failed(tr("Could not read the shared folder on the device: \(result.combined)")) }
        return parse(result.out)
    }

    /// Lines of "1766460000 12 ./notes/a b.txt".
    static func parse(_ text: String) -> Listing {
        text.split(whereSeparator: \.isNewline).reduce(into: [:]) { files, line in
            let parts = line.split(separator: " ", maxSplits: 2)
            guard parts.count == 3, let modified = Int(parts[0]), let size = Int(parts[1]), parts[2].hasPrefix("./") else { return }
            files[String(parts[2].dropFirst(2))] = File(modified: modified, size: size)
        }
    }
}
