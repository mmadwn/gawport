import Foundation

/// What a problem report needs.
public enum Support {
    public static let newIssue = URL(string: "https://github.com/mmadwn/gawport/issues/new/choose")!

    /// Gawport, the Mac and the engine in one line. In English in every
    /// language of the app, as it goes into a report.
    public static func systemDetails(version: String, engine: EngineBinary? = .current) -> String {
        let info = ProcessInfo.processInfo, os = info.operatingSystemVersion
        let macOS = [os.majorVersion, os.minorVersion, os.patchVersion].map(String.init).joined(separator: ".")
        let engine = engine.map { ($0.version ?? "local build") + ($0.isTested ? " (tested)" : $0.isUntested ? " (untested)" : "") } ?? "not installed"
        return ["Gawport \(version)", "macOS \(macOS)", system("hw.model"), system("machdep.cpu.brand_string"),
                "\(info.physicalMemory >> 30) GB", "Android Emulator \(engine)"].joined(separator: ", ")
    }

    private static func system(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return "unknown" }
        var value = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return "unknown" }
        return String(decoding: value.prefix { $0 != 0 }, as: UTF8.self)
    }
}
