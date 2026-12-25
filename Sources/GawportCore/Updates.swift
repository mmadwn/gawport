import Foundation

/// Three numbers and nothing else, so an address can be made from it.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    private let parts: [Int]

    public init?(_ text: String) {
        guard text.wholeMatch(of: /[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}/) != nil else { return nil }
        parts = text.split(separator: ".").compactMap { Int($0) }
    }

    /// The one in the bundle, also for `gawport` behind a link. A program that was only compiled has none.
    public static let installed: AppVersion? = {
        let app = Bundle.main.executableURL.map { $0.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }
        return [Bundle.main, app.flatMap(Bundle.init(url:))].lazy.compactMap { $0?.infoDictionary?["CFBundleShortVersionString"] as? String }.compactMap(AppVersion.init).first
    }()

    public var description: String { parts.map(String.init).joined(separator: ".") }
    public static func < (a: AppVersion, b: AppVersion) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

/// A published version of Gawport. Everything in it but the number of the version is somebody else's text:
/// it is only ever shown as text, and no address comes from it.
public struct Release: Equatable, Sendable {
    /// GitHub's answer, as far as it is used.
    struct Answer: Codable {
        var tag_name: String
        var body: String?
        var draft: Bool
        var prerelease: Bool
    }

    public static let repository = "https://github.com/mmadwn/gawport"
    /// All versions, for whoever wants to look there.
    public static let page = URL(string: repository + "/releases")!

    public let version: AppVersion
    /// The first paragraph of the notes.
    public private(set) var summary = ""
    public private(set) var new: [String] = [], fixed: [String] = []

    public var page: URL { URL(string: Self.repository + "/releases/tag/v\(version)")! }
    public var download: URL { URL(string: Self.repository + "/releases/download/v\(version)/Gawport.dmg")! }

    init?(_ answer: Answer) {
        guard !answer.draft, !answer.prerelease, answer.tag_name.hasPrefix("v"), let version = AppVersion(String(answer.tag_name.dropFirst())) else { return nil }
        self.version = version
        read((answer.body ?? "").prefix(20_000).split(omittingEmptySubsequences: false) { $0.isNewline }.map { $0.trimmingCharacters(in: .whitespaces) })
    }

    /// The notes begin with a paragraph. Later, a line that says "What is new" or "What is fixed" has points under it.
    private mutating func read(_ lines: [String]) {
        summary = Self.plain(lines.drop(while: \.isEmpty).prefix { !$0.isEmpty && !Self.isPoint($0) && !$0.hasPrefix("#") && !$0.hasPrefix("**What is") }.joined(separator: " "))
        var list: WritableKeyPath<Release, [String]>?
        for line in lines where !line.isEmpty {
            if Self.isPoint(line) {
                let point = Self.plain(String(line.dropFirst(2)))
                if let list, !point.isEmpty, self[keyPath: list].count < 30 { self[keyPath: list].append(point) }
            } else {
                list = ["What is new": \.new, "What is fixed": \.fixed][line.trimmingCharacters(in: CharacterSet(charactersIn: "#*: "))]
            }
        }
    }

    private static func isPoint(_ line: String) -> Bool { line.hasPrefix("- ") || line.hasPrefix("* ") }

    /// The words without their Markdown: no pictures, no HTML, no addresses, and no characters that cannot be seen.
    private static func plain(_ markdown: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let text = try? AttributedString(markdown: markdown, options: options) else { return "" }
        let words = text.runs.filter { $0.imageURL == nil && $0.inlinePresentationIntent?.contains(.inlineHTML) != true }.map { String(text[$0.range].characters) }.joined()
        let seen = String(String.UnicodeScalarView(words.unicodeScalars.filter { ![.control, .format].contains($0.properties.generalCategory) }))
            .trimmingCharacters(in: .whitespaces)
        return seen.count > 500 ? seen.prefix(500) + "…" : seen
    }
}

/// Asks GitHub which version is the newest, and remembers the answer for a day, also for other copies of Gawport.
public enum Updates {
    public enum Failure: Error { case unreachable, tooManyQuestions, strangeAnswer }

    static let feed = URL(string: "https://api.github.com/repos/mmadwn/gawport/releases/latest")!
    static let pause: TimeInterval = 24 * 3600
    /// Our notes have about three thousand characters.
    static let mostBytes = 256 << 10

    private struct Record: Codable {
        var askedAt: Date?
        var answer: Release.Answer?
        var skipped: String?
    }

    static var file: URL { GawportPaths.support.appendingPathComponent("updates.json") }

    /// What GitHub said last.
    public static var newest: Release? { load().answer.flatMap(Release.init) }
    /// The version that somebody does not want to hear of.
    public static var skipped: AppVersion? {
        get { load().skipped.flatMap(AppVersion.init) }
        set { change { $0.skipped = newValue?.description } }
    }

    /// True once in 24 hours, whatever becomes of the question. A clock that was set back does not stop it for longer.
    public static func takeTurn(at now: Date = Date()) -> Bool {
        var isDue = false
        let isKept = change { record in
            isDue = record.askedAt.map { !(0..<pause).contains(now.timeIntervalSince($0)) } ?? true
            if isDue { record.askedAt = now }
        }
        // Where nothing can be written down, it would ask again and again.
        return isDue && isKept
    }

    /// The one request that Gawport itself makes. macOS would add the person's languages and a name with
    /// the versions of the app and the system, so both are given here.
    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Gawport", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        return request
    }

    public static func ask() async throws -> Release { try await ask(feed) }

    static func ask(_ url: URL) async throws -> Release {
        // Without cookies, a cache, or anything else that stays.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var data = Data()
        do {
            let (bytes, response) = try await session.bytes(for: request(url))
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: break
            case 403, 429: throw Failure.tooManyQuestions
            default: throw Failure.strangeAnswer
            }
            for try await byte in bytes {
                guard data.count < mostBytes else { throw Failure.strangeAnswer }
                data.append(byte)
            }
        } catch is URLError { throw Failure.unreachable }
        guard let answer = try? JSONDecoder().decode(Release.Answer.self, from: data), let release = Release(answer) else { throw Failure.strangeAnswer }
        change { $0.answer = answer }
        return release
    }

    private static func load() -> Record {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) } ?? Record()
    }

    /// Several copies of Gawport take turns.
    @discardableResult
    private static func change(_ change: (inout Record) -> Void) -> Bool {
        try? GawportPaths.ensure()
        let turn = open(GawportPaths.support.appendingPathComponent("updates.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard turn >= 0 else { return false }
        defer { close(turn) }
        flock(turn, LOCK_EX)
        var record = load()
        change(&record)
        return (try? JSONEncoder().encode(record).write(to: file, options: .atomic)) != nil
    }
}
