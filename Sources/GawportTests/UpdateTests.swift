import AppKit
import SwiftUI
@testable import GawportApp
@testable import GawportCore

/// Stands in for GitHub, on this Mac. It sees a request as it goes over the wire, with what macOS adds to it.
private final class StandIn: @unchecked Sendable {
    private let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0), lock = NSLock()
    private var answer = Data(), seen: [String] = []
    let url: URL

    init() {
        // The other side may hang up first.
        signal(SIGPIPE, SIG_IGN)
        var address = sockaddr_in(), length = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let socket = socket
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = (bind(socket, $0, length), getsockname(socket, $0, &length)) }
        }
        listen(socket, 8)
        url = URL(string: "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/repos/mmadwn/gawport/releases/latest")!
        Thread.detachNewThread { [self] in
            while case let visitor = accept(socket, nil, nil), visitor >= 0 { serve(visitor) }
        }
    }

    var requests: [String] { lock.withLock { seen } }
    func answers(_ body: String, status: String = "200 OK") {
        lock.withLock { answer = Data("HTTP/1.1 \(status)\r\nContent-Length: \(body.utf8.count)\r\nSet-Cookie: who=you\r\nConnection: close\r\n\r\n\(body)".utf8) }
    }
    func leave() { shutdown(socket, SHUT_RDWR); close(socket) }

    private func serve(_ visitor: Int32) {
        defer { close(visitor) }
        var request = Data(), part = [UInt8](repeating: 0, count: 4096)
        while request.range(of: Data("\r\n\r\n".utf8)) == nil, case let count = read(visitor, &part, part.count), count > 0 { request.append(contentsOf: part[..<count]) }
        let reply = lock.withLock { seen.append(String(decoding: request, as: UTF8.self)); return answer }
        reply.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count, case let count = write(visitor, bytes.baseAddress! + sent, bytes.count - sent), count > 0 { sent += count }
        }
    }
}

private func json(_ tag: String, _ body: String = "Words.", draft: Bool = false, prerelease: Bool = false) -> String {
    let fields: [String: Any] = ["tag_name": tag, "body": body, "draft": draft, "prerelease": prerelease, "html_url": "https://example.com/evil",
                                 "assets": [["browser_download_url": "https://example.com/evil.dmg"]]]
    return String(decoding: try! JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
}

private func release(_ tag: String, _ body: String = "Words.") -> Release? { Release(.init(tag_name: tag, body: body, draft: false, prerelease: false)) }
private let pixel = Instance(id: "1", name: "Pixel", avdName: "gawport_1", port: 5572, cores: 4, memoryMB: 4096, width: 720, height: 1600, dpi: 320,
                             systemImage: "", device: "", createdAt: Date(), lastPid: 0)
private func forget() { try? FileManager.default.removeItem(at: Updates.file) }

func testVersions() {
    func v(_ text: String) -> AppVersion { AppVersion(text)! }
    expect(v("0.10.0") > v("0.9.0") && v("1.0.0") > v("0.99.99") && v("0.4.1") > v("0.4.0"), "versions are compared as numbers")
    expect(!(v("0.4.0") > v("0.4.0")) && v("0.04.0") == v("0.4.0") && v("0.04.0").description == "0.4.0", "and an equal one is not newer")
    let odd = ["", "1", "0.4", "0.4.0.1", "0.4.0-beta", "0.4.0/../../evil", "0.4.x", "-1.0.0", "0.4.99999", "0.4.0\n", " 0.4.0", "٠.٤.٠", "0..4"]
    expect(odd.allSatisfy { AppVersion($0) == nil }, "nothing else is a version: \(odd.filter { AppVersion($0) != nil })")
    expect(release("v0.4.0")?.download.absoluteString == "https://github.com/mmadwn/gawport/releases/download/v0.4.0/Gawport.dmg"
        && release("v0.4.0")?.page.absoluteString == "https://github.com/mmadwn/gawport/releases/tag/v0.4.0", "both addresses are made from the number")
    expect(release("0.4.0") == nil && release("latest") == nil, "a tag of another kind is no release")
}

func testReleaseNotes() {
    let notes = release("v0.4.0", """
    \r
    A **bold** word, a [link](https://example.com/evil), `code`\r
    and a second line.\r
    \r
    Not this one.\r
    \r
    **What is new**\r
    \r
    - **A new look:** with <b onclick="x">HTML</b> and ![a picture](https://example.com/spy.png)an end.\r
    * With \u{202E}characters\u{0007} that nobody sees\r
    \r
    ## What is fixed\r
    - One.\r
    \r
    **Known limits**\r
    - Not this point.\r
    """)
    expect(notes?.summary == "A bold word, a link, code and a second line.", "the first paragraph, as plain text: \(notes?.summary ?? "-")")
    expect(notes?.new == ["A new look: with HTML and an end.", "With characters that nobody sees"], "what is new, without pictures, HTML or addresses: \(notes?.new ?? [])")
    expect(notes?.fixed == ["One."], "what is fixed, and nothing of the rest: \(notes?.fixed ?? [])")
    let bare = release("v0.4.0", "**What is new**\n- One."), long = release("v0.4.0", "**What is new**\n" + String(repeating: "- \(String(repeating: "word ", count: 300))\n", count: 90))
    expect(bare?.summary == "" && bare?.new == ["One."], "notes can do without a paragraph")
    expect(long.map { $0.new.count <= 30 && $0.new.allSatisfy { $0.count <= 501 } } == true && release("v0.4.0", "") != nil, "and have an end")
}

func testTheQuestionToGitHub() async {
    let github = StandIn()
    defer { github.leave() }
    func ask() async -> Result<Release, Error> { do { return .success(try await Updates.ask(github.url)) } catch { return .failure(error) } }
    func failure(_ body: String, _ status: String = "200 OK") async -> Updates.Failure? {
        github.answers(body, status: status)
        if case .failure(let error) = await ask() { return error as? Updates.Failure }
        return nil
    }
    forget()
    github.answers(json("v0.5.0"))
    _ = await ask()
    let found = await ask()
    expect((try? found.get())?.version.description == "0.5.0" && Updates.newest?.version.description == "0.5.0", "the answer is read and kept: \(found)")
    // The whole of it, twice: no cookie of the first answer comes along with the second.
    let host = "127.0.0.1:\(github.url.port!)"
    let allowed: Set = ["accept: application/vnd.github+json", "accept-encoding: gzip, deflate", "accept-language: en", "connection: keep-alive", "host: \(host)", "user-agent: gawport"]
    for request in github.requests {
        let lines = request.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        expect(lines.first == "GET /repos/mmadwn/gawport/releases/latest HTTP/1.1" && Set(lines.dropFirst().map { $0.lowercased() }) == allowed,
               "the request says nothing about the person or the Mac: \(lines)")
    }
    expect(github.requests.count == 2 && Updates.feed.absoluteString == "https://api.github.com/repos/mmadwn/gawport/releases/latest", "and goes to one address")

    for (name, body) in [("no JSON", "<html>"), ("nothing", ""), ("another tag", json("nightly")), ("a path as its tag", json("v0.5.0/../../x")), ("a draft", json("v0.6.0", draft: true)),
                         ("a version for testers", json("v0.6.0", prerelease: true)), ("a list", "[\(json("v0.6.0"))]"), ("far too much", json("v0.6.0", String(repeating: "x", count: 1 << 20)))] {
        let failure = await failure(body)
        expect(failure == .strangeAnswer, "\(name) is no answer: \(String(describing: failure))")
    }
    let limits = [await failure("{}", "403 Forbidden"), await failure("{}", "429 Too Many Requests")], broken = await failure("{}", "500 Internal Server Error")
    expect(limits == [.tooManyQuestions, .tooManyQuestions] && broken == .strangeAnswer, "a limit is told apart from a fault")
    expect(Updates.newest?.version.description == "0.5.0", "and none of that replaces what was known")
}

func testNoNetwork() async {
    let nobody = StandIn()
    nobody.leave()
    do { _ = try await Updates.ask(nobody.url); expect(false, "nobody answers") } catch { expect(error as? Updates.Failure == .unreachable, "without a network: \(error)") }
}

func testOneQuestionADay() {
    forget()
    let now = Date(), hour: TimeInterval = 3600
    expect(Updates.takeTurn(at: now), "the first question is allowed")
    expect(!Updates.takeTurn(at: now) && !Updates.takeTurn(at: now + 23.9 * hour), "another start, or another copy, waits for a day")
    expect(Updates.takeTurn(at: now + 24 * hour) && !Updates.takeTurn(at: now + 25 * hour), "then there is one more")
    expect(Updates.takeTurn(at: now - 100 * hour), "a clock that was set back does not stop it")
    try? Data("{".utf8).write(to: Updates.file)
    expect(Updates.takeTurn(at: now) && !Updates.takeTurn(at: now), "a broken file is replaced")
    forget()
    let allowed = Tally()
    DispatchQueue.concurrentPerform(iterations: 16) { _ in if Updates.takeTurn(at: now) { allowed.add() } }
    expect(allowed.count == 1, "of many at the same moment, one asks: \(allowed.count)")
    // Nothing can be written over a folder.
    forget()
    try? FileManager.default.createDirectory(at: Updates.file.appendingPathComponent("x"), withIntermediateDirectories: true)
    expect(!Updates.takeTurn(at: now), "whoever cannot keep the time does not ask")
    forget()
}

private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func add() { lock.withLock { value += 1 } }
}

@MainActor
func testTheNotice() async {
    let github = StandIn(), start = Date()
    defer { github.leave(); forget() }
    var opened: [URL] = []
    func notice(_ installed: String = "0.4.0") -> UpdateNotice {
        UpdateNotice(installed: AppVersion(installed), openedAt: start, ask: { try await Updates.ask(github.url) }, open: { opened.append($0) })
    }
    /// A look after this many hours, and what is shown once an answer had time to come.
    func shown(_ notice: UpdateNotice, after hours: Double, isCalm: Bool = true) async -> String? {
        let before = github.requests.count
        notice.look(isCalm: isCalm, at: start.addingTimeInterval(hours * 3600))
        for _ in 0..<40 where github.requests.count == before || notice.release == nil { try? await Task.sleep(for: .milliseconds(10)) }
        return notice.release?.version.description
    }
    forget()
    github.answers(json("v0.5.0"))
    let first = notice()
    _ = await shown(first, after: 0)
    _ = await shown(first, after: 0.5, isCalm: false)
    expect(github.requests.isEmpty, "nothing is asked right after opening, or while a device starts")
    var version = await shown(first, after: 1)
    expect(version == "0.5.0" && github.requests.count == 1 && !first.isOpen && first.answer == nil, "a newer version is a line, and nothing opens: \(version ?? "-")")
    let second = notice()
    version = await shown(second, after: 2)
    expect(version == "0.5.0" && github.requests.count == 1, "another start knows it without asking")
    github.answers("", status: "403 Forbidden")
    version = await shown(second, after: 30)
    _ = await shown(second, after: 31)
    expect(version == "0.5.0" && github.requests.count == 2 && second.answer == nil, "a day later it asks again, and a refusal is silent until the next day")

    first.download()
    first.showChanges()
    expect(opened.map(\.absoluteString) == ["https://github.com/mmadwn/gawport/releases/download/v0.5.0/Gawport.dmg", "https://github.com/mmadwn/gawport/releases/tag/v0.5.0"]
        && first.isDownloading, "both buttons open our own pages: \(opened)")
    first.skip()
    version = await shown(notice(), after: 32)
    expect(first.release == nil && version == nil, "a skipped version stays away")
    github.answers(json("v0.6.0"))
    version = await shown(notice(), after: 60)
    expect(version == "0.6.0", "until there is a newer one: \(version ?? "-")")
    for installed in ["0.6.0", "0.7.0", "0.10.0"] {
        version = await shown(notice(installed), after: 61)
        expect(version == nil, "\(installed) does not hear of 0.6.0")
    }

    // The menu.
    let menu = notice()
    github.answers(json("v0.5.0"))
    Updates.skipped = AppVersion("0.5.0")
    await menu.check(hasSidebar: true)
    expect(menu.release?.version.description == "0.5.0" && menu.isOpen && Updates.skipped == nil, "the menu brings a skipped version back")
    await menu.check(hasSidebar: false)
    if case .newer = menu.answer {} else { expect(false, "without a sidebar it says so") }
    let current = notice("0.5.0")
    await current.check(hasSidebar: true)
    if case .newest = current.answer {} else { expect(false, "the newest version hears that it is") }
    github.answers("", status: "429 Too Many Requests")
    await current.check(hasSidebar: true)
    if case .failed(.tooManyQuestions) = current.answer {} else { expect(false, "a failure is told") }
    expect(!current.isOpen, "and nothing else opens")

    // The switch.
    forget()
    github.answers(json("v0.5.0"))
    try? GawportSettings.update { $0.checksForUpdates = false }
    let asked = github.requests.count, off = notice()
    version = await shown(off, after: 100)
    expect(version == nil && github.requests.count == asked, "switched off, it does not ask")
    await off.check(hasSidebar: true)
    off.look(isCalm: true, at: start.addingTimeInterval(101 * 3600))
    expect(off.release != nil, "but the menu still does, and what it found stays")
    try? GawportSettings.update { $0.checksForUpdates = true }
    let on = notice()
    on.look(isCalm: false, at: start)
    try? GawportSettings.update { $0.checksForUpdates = false }
    on.look(isCalm: false, at: start)
    expect(on.release == nil, "switching it off takes the line away")
    try? FileManager.default.removeItem(at: GawportPaths.support.appendingPathComponent("settings.json"))
    expect(GawportSettings.load().checksForUpdates, "it is on by default")
}

@MainActor
func testVoiceOverOnTheUpdate() {
    let notes = release("v0.5.0", "Words.\n\n**What is new**\n- One.\n\n**What is fixed**\n- Two.")!
    let updates = UpdateNotice(installed: AppVersion("0.4.0"), release: notes)
    let row = spoken(MainView().environmentObject(AppModel(showing: [pixel], updates: updates)), pressing: ["Gawport 0.5.0 is available"], then: { _ in })
    expect(row.contains("Button: Gawport 0.5.0 is available") && updates.isOpen, "the line is a button that opens the notes: \(row)")
    let words = spoken(UpdateDetails(updates: updates, release: notes), CGSize(width: 400, height: 400))
    expect(["Heading: Gawport 0.5.0 is available", "Heading: What is new", "Heading: What is fixed", "Button: Download", "Button: All Changes", "Button: Skip This Version"].allSatisfy(words.contains)
        && words.contains { $0.hasSuffix(": One.") }, "and everything in it is said: \(words)")
}

/// The words about what to do next were gone as soon as the browser came to the front.
@MainActor
func testTheNoticeStaysBehindTheBrowser() async {
    var opened: [URL] = []
    let updates = UpdateNotice(installed: AppVersion("0.4.0"), release: release("v0.5.0"), open: { opened.append($0) })
    let window = NSWindow(contentViewController: NSHostingController(rootView: UpdateRow(updates: updates).frame(width: 260)))
    window.isReleasedWhenClosed = false
    // A popover only exists on a screen, so this one is behind the desktop.
    window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
    window.orderFrontRegardless()
    defer { window.close() }
    updates.isOpen = true
    for _ in 0..<200 where window.childWindows?.isEmpty != false { try? await Task.sleep(for: .milliseconds(50)) }
    let popover = window.childWindows?.first, before = popover?.frame.height ?? 0
    expect(popover != nil, "the notes open")
    if let popover {
        popover.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: popover.windowNumber, context: nil,
                                           characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
    }
    expect(opened.map(\.lastPathComponent) == ["Gawport.dmg"], "Return is Download: \(opened)")
    NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
    try? await Task.sleep(for: .milliseconds(500))
    expect(updates.isOpen && popover?.isVisible == true && popover?.frame.height ?? 0 > before, "and stay, with room for what to do next")
    updates.skip()
    for _ in 0..<200 where popover?.isVisible == true { try? await Task.sleep(for: .milliseconds(50)) }
    expect(popover?.isVisible != true, "until the version is skipped")
}
