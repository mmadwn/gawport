import Foundation

/// An Android system image installed in an SDK.
public struct SystemImage: Equatable, Hashable, Sendable {
    /// "system-images;android-36.1;google_apis;arm64-v8a"
    public let id: String
    public let release: String
    public let kind: String

    public init?(id: String) {
        let parts = id.split(separator: ";").map(String.init)
        guard parts.count == 4, parts[0] == "system-images", parts[3] == "arm64-v8a" else { return nil }
        (self.id, release, kind) = (id, parts[1].replacingOccurrences(of: "android-", with: ""), parts[2])
    }

    /// Where it sits in an SDK.
    var path: String { "system-images/android-\(release)/\(kind)/arm64-v8a" }

    public var hasPlayStore: Bool { kind.contains("playstore") }
    /// Google locks the images with the Play Store; the others are debug builds.
    public var allowsRoot: Bool { !hasPlayStore }

    /// Images this Mac can run, newest first, those with the Play Store before the others.
    public static var installed: [SystemImage] {
        let fm = FileManager.default
        func folders(_ url: URL) -> [String] { (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] }
        let found = Sdk.roots.flatMap { root -> [SystemImage] in
            let images = root.appendingPathComponent("system-images")
            return folders(images).flatMap { release in
                folders(images.appendingPathComponent(release)).compactMap { kind in
                    let image = images.appendingPathComponent("\(release)/\(kind)/arm64-v8a/system.img")
                    return fm.fileExists(atPath: image.path)
                        ? SystemImage(id: "system-images;\(release);\(kind);arm64-v8a") : nil
                }
            }
        }
        return Set(found).sorted {
            switch $0.release.compare($1.release, options: .numeric) {
            case .orderedSame: return $0.hasPlayStore && !$1.hasPlayStore
            case let order: return order == .orderedDescending
            }
        }
    }
}

/// A phone or tablet and its screen, from Android Studio's list. Only the
/// screen: the guest does not pretend to be this device.
public struct DeviceModel: Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    let width: Int, height: Int, dpi: Int

    private init(_ id: String, _ name: String, _ width: Int, _ height: Int, _ dpi: Int) {
        (self.id, self.name, self.width, self.height, self.dpi) = (id, name, width, height, dpi)
    }

    public func applied(to hardware: InstancePreferences) -> InstancePreferences {
        var result = hardware
        (result.width, result.height, result.dpi) = (width, height, dpi)
        return result
    }

    public static let all = [
        DeviceModel("small_phone", "Small Phone", 720, 1280, 320),
        DeviceModel("medium_phone", "Medium Phone", 1080, 2400, 420),
        DeviceModel("pixel_6", "Pixel 6", 1080, 2400, 420),
        DeviceModel("pixel_6_pro", "Pixel 6 Pro", 1440, 3120, 560),
        DeviceModel("pixel_7", "Pixel 7", 1080, 2400, 420),
        DeviceModel("pixel_7_pro", "Pixel 7 Pro", 1440, 3120, 560),
        DeviceModel("pixel_8", "Pixel 8", 1080, 2400, 420),
        DeviceModel("pixel_8_pro", "Pixel 8 Pro", 1344, 2992, 480),
        DeviceModel("pixel_9", "Pixel 9", 1080, 2424, 420),
        DeviceModel("pixel_9_pro", "Pixel 9 Pro", 1280, 2856, 480),
        DeviceModel("pixel_9_pro_xl", "Pixel 9 Pro XL", 1344, 2992, 480),
        DeviceModel("medium_tablet", "Medium Tablet", 2560, 1600, 320),
        DeviceModel("pixel_tablet", "Pixel Tablet", 2560, 1600, 320),
    ]
}

extension SystemImage {
    /// "16" for the release "36.1": people know Android by this number.
    public var android: String {
        guard let level = Int(release.prefix(while: \.isNumber)) else { return release }
        switch level {
        case 33...: return String(level - 20)
        case 31, 32: return "12"
        case 28...30: return String(level - 19)
        default: return release
        }
    }

    /// "Android 16 with the Play Store". The release is only added when another one would read the same.
    public func title(among others: [SystemImage] = []) -> String {
        let isShared = others.contains { $0.release != release && $0.android == android }
        let name = isShared ? "\(android) (\(release))" : android
        return hasPlayStore ? tr("Android \(name) with the Play Store") : tr("Android \(name) without the Play Store, with root")
    }

    /// What an instance needs and this Mac does not have.
    static func isMissing(_ id: String) -> GawportError {
        .failed(tr("This device needs \(SystemImage(id: id)?.title() ?? id), which is not on this Mac. Download it in Settings."))
    }
}

extension Actions {
    /// Turns adb's shell into root or back. Only debug images allow it.
    public static func setRoot(_ instance: Instance, _ isRoot: Bool) throws {
        guard SystemImage(id: instance.systemImage)?.allowsRoot == true else {
            throw GawportError.failed(tr("\(instance.name) has the Play Store, and Google keeps such versions of Android locked. For root access, create a device without it."))
        }
        let adb = try adb(for: instance)
        _ = try adb.run([isRoot ? "root" : "unroot"], timeout: Adb.probeTimeout)
        // adbd restarts to change user.
        _ = try adb.run(["wait-for-device"], timeout: Adb.probeTimeout)
        guard try isRootShell(instance) == isRoot else { throw GawportError.failed(tr("Android did not change the root access.")) }
    }

    public static func isRootShell(_ instance: Instance) throws -> Bool {
        try adb(for: instance).shell("id -u", timeout: Adb.probeTimeout) == "0"
    }

    public static func setAirplaneMode(_ instance: Instance, _ isOn: Bool) throws {
        _ = try adb(for: instance).shell("cmd connectivity airplane-mode \(isOn ? "enable" : "disable")", timeout: Adb.probeTimeout)
    }

    public static func airplaneMode(_ instance: Instance) throws -> Bool {
        try adb(for: instance).shell("cmd connectivity airplane-mode", timeout: Adb.probeTimeout).contains("enabled")
    }

    /// Sends the guest's web traffic through "host:port"; nil goes direct.
    /// "localhost" means this Mac, which the guest knows as 10.0.2.2.
    public static func setProxy(_ instance: Instance, _ proxy: String?) throws {
        let value = try proxy.map(proxyAddress) ?? ":0"
        _ = try adb(for: instance).shell("settings put global http_proxy \(value)", timeout: Adb.probeTimeout)
    }

    public static func proxy(_ instance: Instance) throws -> String? {
        let value = try adb(for: instance).shell("settings get global http_proxy", timeout: Adb.probeTimeout)
        return ["", "null", ":0"].contains(value) ? nil : value
    }

    /// The value ends up in a shell command, so only an address gets through.
    static func proxyAddress(_ text: String) throws -> String {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let port = Int(parts[1]), (1...65535).contains(port),
              parts[0].range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil else {
            throw GawportError.failed(tr("A proxy looks like 192.168.1.10:8080, not “\(text)”."))
        }
        return "\(["localhost", "127.0.0.1"].contains(parts[0]) ? "10.0.2.2" : String(parts[0])):\(port)"
    }

    /// Puts files into the guest's Downloads.
    public static func send(_ files: [URL], to instance: Instance) throws {
        let adb = try adb(for: instance)
        for file in files {
            let result = try adb.run(["push", file.path, "/sdcard/Download/"])
            guard result.ok else { throw GawportError.failed(result.combined) }
        }
    }
}

/// A place on Earth, as maps apps write it: "-6.2088, 106.8456".
public struct Coordinate: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) throws {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else {
            throw GawportError.failed(tr("Latitude runs from -90 to 90 and longitude from -180 to 180."))
        }
        (self.latitude, self.longitude) = (latitude, longitude)
    }

    public init(_ text: String) throws {
        let numbers = text.split { $0 == "," || $0.isWhitespace }.map { Double($0) }
        guard numbers.count == 2, let latitude = numbers[0], let longitude = numbers[1] else {
            throw GawportError.failed(tr("A place looks like -6.2088, 106.8456, not “\(text)”."))
        }
        try self.init(latitude: latitude, longitude: longitude)
    }
}
