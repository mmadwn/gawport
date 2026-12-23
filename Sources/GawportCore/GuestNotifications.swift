import Foundation

/// A notification on the guest's own shade.
public struct GuestNotification: Equatable, Sendable {
    public let key: String
    public let package: String
    public let title: String
    public let text: String

    public init(key: String, package: String, title: String, text: String) {
        (self.key, self.package, self.title, self.text) = (key, package, title, text)
    }

    /// Those that would make a phone sound: default importance and up. Quiet
    /// ones, like "keyboard configured", are left out.
    public static func parse(_ dump: String) -> [GuestNotification] {
        // One "NotificationRecord(0x...: pkg=... importance=3 key=...: Notification(" per notification.
        dump.components(separatedBy: "NotificationRecord(0x").dropFirst().compactMap { record in
            func value(_ start: String, _ end: Character) -> String? {
                record.range(of: start).map { String(record[$0.upperBound...].prefix { $0 != end }) }
            }
            func extra(_ name: String) -> String {
                // "android.title=String (Hello)": to the end of the line, texts have brackets too.
                guard let line = value("android.\(name)=", "\n"), let open = line.firstIndex(of: "("), line.hasSuffix(")")
                else { return "" }
                return String(line[line.index(after: open)...].dropLast())
            }
            guard let package = value("pkg=", " "), let importance = value("importance=", " ").flatMap(Int.init), importance >= 3,
                  let key = value(" key=", ":") else { return nil }
            let title = extra("title"), text = extra("text")
            return title.isEmpty && text.isEmpty ? nil : GuestNotification(key: key, package: package, title: title, text: text)
        }
    }
}

/// Why macOS does not show Gawport's notifications, and what helps.
public enum NotificationRefusal: Error, LocalizedError, Equatable {
    /// macOS turned the request down without asking anyone, which it does for
    /// an app that is not in the Applications folder.
    case notInstalled
    case declined

    public init(isUndecided: Bool) { self = isUndecided ? .notInstalled : .declined }

    public var errorDescription: String? {
        switch self {
        case .notInstalled: return tr("Move Gawport into the Applications folder and open it from there, then switch this on again.")
        case .declined: return tr("Allow it in System Settings › Notifications › Gawport, then switch this on again.")
        }
    }
}

extension Actions {
    public static func notifications(_ instance: Instance) throws -> [GuestNotification] {
        GuestNotification.parse(try adb(for: instance).shell("dumpsys notification --noredact", timeout: Adb.probeTimeout))
    }

    /// Records the screen for some seconds and brings the file over.
    public static func record(_ instance: Instance, seconds: Int, to file: URL) throws {
        let adb = try adb(for: instance), inGuest = "/data/local/tmp/gawport-record.mp4"
        let result = try adb.run(["shell", "screenrecord --time-limit \(seconds) \(inGuest)"], timeout: Double(seconds) + 30)
        guard result.ok else { throw GawportError.failed(result.combined) }
        defer { _ = try? adb.shell("rm \(inGuest)", timeout: Adb.probeTimeout) }
        let pulled = try adb.run(["pull", inGuest, file.path])
        guard pulled.ok else { throw GawportError.failed(pulled.combined) }
    }
}
