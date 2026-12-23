import Foundation
import GawportCore

// How the windows name things that the engine and Google name for developers.

extension SystemImage {
    /// "16" for the release "36.1": people know Android by this number.
    var android: String {
        guard let level = Int(release.prefix(while: \.isNumber)) else { return release }
        switch level {
        case 33...: return String(level - 20)
        case 31, 32: return "12"
        case 28...30: return String(level - 19)
        default: return release
        }
    }

    /// "Android 16 with the Play Store". The release is only added when another one would read the same.
    func title(among others: [SystemImage] = []) -> String {
        let isShared = others.contains { $0.release != release && $0.android == android }
        let name = isShared ? "\(android) (\(release))" : android
        return hasPlayStore ? tr("Android \(name) with the Play Store") : tr("Android \(name) without the Play Store, with root")
    }
}

extension ResolutionPreset {
    var title: String {
        switch name {
        case "720p": return tr("Phone, HD")
        case "1080p": return tr("Phone, Full HD")
        case "1440p": return tr("Phone, Quad HD")
        case "720p-land": return tr("Landscape, HD")
        case "1080p-land": return tr("Landscape, Full HD")
        case "1440p-land": return tr("Landscape, Quad HD")
        case "720p-land-ld": return tr("Landscape, HD, fits more")
        case "1080p-land-ld": return tr("Landscape, Full HD, fits more")
        case "1440p-land-ld": return tr("Landscape, Quad HD, fits more")
        default: return label
        }
    }
}

extension DeviceModel {
    var title: String {
        switch id {
        case "small_phone": return tr("Small Phone")
        case "medium_phone": return tr("Medium Phone")
        case "medium_tablet": return tr("Medium Tablet")
        default: return name
        }
    }
}

extension LaunchFailure {
    /// What happened, for people who do not know the engine. Its own words are in `message`.
    var reason: String {
        switch kind {
        case .portInUse: return tr("Another program on this Mac uses the connection that this device needs. Quit other Android emulators, then try again.")
        case .engineExited: return tr("Android quit while it was starting. Try again first. If that does not help, start it fresh: apps and accounts stay.")
        case .bootTimeout: return tr("Android was not ready after 4 minutes. Try again first. If that does not help, start it fresh: apps and accounts stay.")
        case .adbUnavailable:
            return Sdk.adb == nil ? tr("A part of Google's tools is missing. Quit Gawport and open it again to download it.")
                : tr("Android asks whether this Mac may control it. Open the device in Gawport and choose Allow.")
        case .spawn, .unknown: return tr("This Mac could not start Android. Try again, or look at the log for the reason.")
        }
    }
}

/// "12 s", "1 min 5 s".
func shortTime(_ seconds: Double) -> String {
    let seconds = max(0, Int(seconds.rounded()))
    return seconds < 60 ? tr("\(seconds) s") : tr("\(seconds / 60) min \(seconds % 60) s")
}

/// "About 6 minutes left": no more exact than anyone can know.
func timeLeft(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded())
    if minutes < 1 { return tr("Less than a minute left") }
    if minutes == 1 { return tr("About a minute left") }
    return minutes < 90 ? tr("About \(minutes) minutes left") : tr("About \(Int((seconds / 3600).rounded())) hours left")
}

func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
