import Foundation
import GawportCore

// How the windows name things that the engine and Google name for developers.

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
        case .portInUse: return LaunchFailure.portInUse
        case .noRoom: return room?.words ?? title
        case .engineExited: return tr("Android quit while it was starting. Try again first. If that does not help, start it fresh: apps and accounts stay.")
        case .died: return tr("Android ended by itself. What was open and not saved is lost, and apps and accounts stay. Start it again, or look at the log for the reason.")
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

/// "60%"
func percentage(_ part: Double) -> String { part.formatted(.percent.precision(.fractionLength(0))) }

/// "10 GB": what somebody has to make room for needs no decimals. Never less than it is.
func roughSize(_ bytes: Int64) -> String {
    let unit: Int64 = bytes >= 1_000_000_000 ? 1_000_000_000 : 1_000_000
    return size((bytes + unit - 1) / unit * unit)
}

func size(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    // Not "Zero KB".
    formatter.allowsNonnumericFormatting = false
    return formatter.string(fromByteCount: bytes)
}
