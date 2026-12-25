import Foundation
import GawportInput

/// Reads the sources, so a text without a translation fails here instead of
/// showing up in English in the middle of an Indonesian window.
func testTranslations() {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let table = root.appendingPathComponent("Resources/id.lproj/Localizable.strings")
    guard let translated = NSDictionary(contentsOf: table) as? [String: String] else { return expect(false, "the table is readable") }
    /// Every placeholder looks alike: the source does not show its type.
    func shape(_ text: String) -> String {
        text.replacingOccurrences(of: "%(lld|@)", with: "\u{1}", options: .regularExpression).replacingOccurrences(of: "%%", with: "%")
    }
    let known = Set(translated.keys.map(shape))
    var used = Set<String>(), missing: [String] = []
    for module in ["GawportApp", "GawportCore", "GawportInput", "GawportGRPC"] {
        let folder = root.appendingPathComponent("Sources/\(module)")
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where file.hasSuffix(".swift") {
            guard let source = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8) else { continue }
            for text in localizedTexts(in: source) where used.insert(text).inserted && !known.contains(text) {
                missing.append("\(file): \(text.replacingOccurrences(of: "\u{1}", with: "…"))")
            }
        }
    }
    // The names of ready-made controls are looked up too.
    let controls = root.appendingPathComponent("Resources/controls")
    for file in (try? FileManager.default.contentsOfDirectory(atPath: controls.path)) ?? [] {
        let labels = (try? Keymap.read(controls.appendingPathComponent(file)))?.controls.map(\.label) ?? []
        for text in labels where used.insert(text).inserted && !known.contains(text) { missing.append("\(file): \(text)") }
    }
    expect(used.count > 200, "the sources were read: \(used.count)")
    expect(missing.isEmpty, "every text has an Indonesian one, missing:\n" + missing.joined(separator: "\n"))
    let unused = translated.keys.filter { !used.contains(shape($0)) }.sorted()
    expect(unused.isEmpty, "every translation is used, left over:\n" + unused.joined(separator: "\n"))
    for (key, value) in translated {
        func placeholders(_ text: String) -> [String] {
            text.components(separatedBy: "%").dropFirst().filter { !$0.isEmpty }.map { $0.hasPrefix("lld") ? "lld" : String($0.prefix(1)) }.sorted()
        }
        if placeholders(key) != placeholders(value) { expect(false, "“\(key)” keeps its placeholders") }
    }
}

/// Texts that are looked up: the first argument of SwiftUI's views and of `tr`.
/// A placeholder stands for each interpolation.
private func localizedTexts(in source: String) -> [String] {
    let start = try! NSRegularExpression(pattern: #"\b(Text|Button|Toggle|Section|Picker|Menu|Label|LabeledContent|TextField|CommandMenu|slider|number|tr|help|perform|Problem|run)\(\s*"|(failure:|prompt: Text\()\s*""#)
    let whole = NSRange(source.startIndex..., in: source)
    return start.matches(in: source, range: whole).compactMap { match in
        var rest = source[Range(match.range, in: source)!.upperBound...], text = ""
        while let character = rest.popFirst(), character != "\"" {
            guard character == "\\" else { text.append(character); continue }
            guard rest.popFirst() == "(" else { continue }
            var depth = 1
            while depth > 0, let c = rest.popFirst() { depth += c == "(" ? 1 : c == ")" ? -1 : 0 }
            text.append("\u{1}")
        }
        return text.contains { $0.isLetter && $0.isASCII } ? text : nil
    }
}
