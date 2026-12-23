import CryptoKit
import Foundation
@testable import GawportApp
import GawportCore

func testSdkIndex() {
    func package(_ path: String, channel: Int = 0, file: String = "a.zip", hosts: String = "") -> String {
        """
        <remotePackage path="\(path)"><revision><major>37</major><minor>3</minor><micro>10</micro></revision>
        <display-name>\(path)</display-name><uses-license ref="terms"/><channelRef ref="channel-\(channel)"/><archives>
        <archive><complete><size>1</size><checksum type="sha1">00</checksum><url>linux.zip</url></complete><host-os>linux</host-os></archive>
        <archive><complete><size>7</size><checksum type="sha1">ab</checksum><url>\(file)</url></complete>\(hosts)</archive>
        </archives></remotePackage>
        """
    }
    let arm = "<host-os>macosx</host-os><host-arch>aarch64</host-arch>", intel = "<host-os>macosx</host-os><host-arch>x64</host-arch>"
    let xml = """
    <?xml version="1.0"?><sdk:repo xmlns:sdk="x"><license id="terms">Read me</license><license id="other">Not used</license>
    \(package("emulator", hosts: arm))\(package("emulator", channel: 3, hosts: arm))\(package("platform-tools", hosts: intel))
    \(package("system-images;android-36.1;google_apis;arm64-v8a"))\(package("system-images;android-36.1;google_apis;x86_64"))
    \(package("system-images;android-30;google_apis;arm64-v8a"))\(package("build-tools;36.0.0", hosts: arm))
    \(package("system-images;android-37.0;google_apis;arm64-v8a", file: "../../evil.zip"))
    </sdk:repo>
    """
    let index = try? SdkIndex.parse(Data(xml.utf8), from: URL(string: "https://example.com/r/")!)
    expect(index?.packages.map(\.id) == ["emulator", "system-images;android-36.1;google_apis;arm64-v8a"],
           "only stable packages for Apple silicon are offered: \(index?.packages.map(\.id) ?? [])")
    expect(index?["emulator"].map { $0.version == "37.3.10" && $0.bytes == 7 } == true, "with their version and the size for this Mac")
    expect(index.map { $0.terms(of: $0.packages) } == "Read me", "and the terms that apply, once")
}

func testMissingEngineIsExplained() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    try? FileManager.default.removeItem(at: box.sdk.appendingPathComponent("emulator"))
    expect(box.ctl("boot", "One").combined.contains("not installed"), "without an engine, boot says so")
}

/// The image without the Play Store was downloaded for 23 minutes and then
/// "could not be unpacked". This is a small archive of the same make: sizes
/// only behind the data, for one entry with 8 bytes, and no word of it in front.
func testUnpackingGoogleArchives() {
    let packed = """
    UEsDBBQACAAIAAAAACEAAAAAAAAAAAAAAAAUAAAAYXJtNjQtdjhhL2J1aWxkLnByb3ArKIACAFBLBwjIu5bkBQAAAAkAAABQSwMEFAAIAAgA
    AAAAIQAAAAAAAAAAAAAAABQAAABhcm02NC12OGEvc3lzdGVtLmltZ+3BMQEAAADCoLjr38AaHkABAADvBlBLBwiauXxtFQAAAAAAAAC4CwAA
    AAAAAFBLAwQUAAgACAAAAAAhAAAAAAAAAAAAAAAAFAAAAGFybTY0LXY4YS92ZW5kb3IuaW1nS08HAwBQSwcILiKd/wUAAAAHAAAAUEsBAhQD
    FAAIAAgAAAAAIci7luQFAAAACQAAABQAAAAAAAAAAAAAAKSBAAAAAGFybTY0LXY4YS9idWlsZC5wcm9wUEsBAhQDLQAIAAgAAAAAIZq5fG3/
    /////////xQAFAAAAAAAAAAAAKSBRwAAAGFybTY0LXY4YS9zeXN0ZW0uaW1nAQAQALgLAAAAAAAAFQAAAAAAAABQSwECFAMUAAgACAAAAAAh
    LiKd/wUAAAAHAAAAFAAAAAAAAAAAAAAApIGmAAAAYXJtNjQtdjhhL3ZlbmRvci5pbWdQSwUGAAAAAAMAAwDaAAAA7QAAAAAA
    """
    let box = Sandbox()
    let archive = box.home.appendingPathComponent("image.zip"), folder = box.home.appendingPathComponent("unpacked")
    try? Data(base64Encoded: packed, options: .ignoreUnknownCharacters)?.write(to: archive)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    do { try SdkInstaller.unpack(archive, into: folder) } catch { expect(false, "it unpacks: \(error.localizedDescription)") }
    func size(_ name: String) -> Int? { (try? Data(contentsOf: folder.appendingPathComponent("arm64-v8a/" + name)))?.count }
    expect(size("build.prop") == 9 && size("system.img") == 3000 && size("vendor.img") == 7, "with every file whole")
    let bad = box.file("bad.zip", "no archive")
    do { try SdkInstaller.unpack(bad, into: folder); expect(false, "a broken archive is refused") } catch {
        expect(!error.localizedDescription.isEmpty, "with the reason")
    }
}

/// Offers adb for download from a server on this Mac, in Google's own format. Runs after `testDelete`, in the
/// throwaway home that it leaves the process with.
private final class Offer {
    let package: SdkPackage, server: FlakyServer
    private let content = Data((0..<400_000).map { _ in UInt8.random(in: 0...255) })
    private let box = Sandbox()

    init?(_ trouble: FlakyServer.Trouble) {
        guard Sdk.managed.path.contains("/gawport-home-") else { expect(false, "downloads go to a throwaway home"); return nil }
        try? FileManager.default.createDirectory(at: box.home.appendingPathComponent("platform-tools"), withIntermediateDirectories: true)
        try? content.write(to: box.home.appendingPathComponent("platform-tools/adb"))
        _ = try? Shell.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "cd '\(box.home.path)' && zip -qr a.zip platform-tools && gzip -kn a.zip"])
        guard let file = try? Data(contentsOf: box.home.appendingPathComponent("a.zip")),
              let zipped = try? Data(contentsOf: box.home.appendingPathComponent("a.zip.gz")),
              let server = FlakyServer(file, zipped, trouble) else { expect(false, "the test server starts"); return nil }
        guard let package = Self.package(bytes: file.count, sha1: Insecure.SHA1.hash(data: file).map { String(format: "%02x", $0) }.joined(), at: server.url)
        else { expect(false, "the package is offered"); return nil }
        (self.server, self.package) = (server, package)
    }

    deinit {
        server.stop()
        try? FileManager.default.removeItem(at: Sdk.managed)
    }

    static func package(bytes: Int, sha1: String, at url: URL) -> SdkPackage? {
        (try? SdkIndex.parse(Data("""
        <r><license id="t">Terms</license><remotePackage path="platform-tools"><revision><major>1</major></revision><display-name>adb</display-name>
        <uses-license ref="t"/><channelRef ref="channel-0"/><archives><archive><complete><size>\(bytes)</size><checksum>\(sha1)</checksum>
        <url>a.zip</url></complete><host-os>macosx</host-os></archive></archives></remotePackage></r>
        """.utf8), from: url))?["platform-tools"]
    }

    var hasArrived: Bool { (try? Data(contentsOf: Sdk.managed.appendingPathComponent("platform-tools/adb"))) == content }
}

/// Steps come from the download's own thread.
private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [SdkInstaller.Step] = []
    func add(_ step: SdkInstaller.Step) { lock.withLock { list.append(step) } }
    var all: [SdkInstaller.Step] { lock.withLock { list } }
    var hasBytes: Bool { all.contains { if case .downloading(let bytes) = $0 { bytes > 0 } else { false } } }
}

/// One lost connection ended the download of Google's image for good.
func testDownloadGoesOnAfterADrop() async {
    guard let offer = Offer(.drops) else { return }
    let steps = Steps(), package = offer.package
    let work = Task { try await SdkInstaller.install(package) { steps.add($0) } }
    let limit = Task { try await Task.sleep(for: .seconds(20)); work.cancel() }
    let result = await work.result
    limit.cancel()
    expect(offer.server.requests > 1 && offer.hasArrived, "it goes on after \(offer.server.requests) requests: \(result)")
    let waits = steps.all.contains { if case .waiting(let bytes) = $0 { bytes > 0 } else { false } }
    expect(waits, "and says that it waits, and with how much: \(steps.all.suffix(6))")
}

/// Whoever cancelled at 90% started from zero the next time.
func testCancelledDownloadGoesOn() async {
    guard let offer = Offer(.stalls) else { return }
    let steps = Steps(), package = offer.package
    let first = Task { try await SdkInstaller.install(package) { steps.add($0) } }
    for _ in 0..<100 where !steps.hasBytes { try? await Task.sleep(for: .milliseconds(50)) }
    first.cancel()
    let result = await first.result
    expect(steps.hasBytes && !offer.hasArrived, "it is cancelled halfway: \(result)")
    // The rest is put away right after.
    try? await Task.sleep(for: .milliseconds(300))
    do { try await SdkInstaller.install(package) { _ in } } catch { expect(false, "the next try works: \(error)") }
    expect(offer.hasArrived && (offer.server.starts.last ?? 0) > 0, "and goes on where it was: \(offer.server.starts)")
}

/// What is wrong is told apart, because the way out differs.
@MainActor
func testSetupFailures() async {
    func run(_ setup: Setup) async {
        setup.install()
        for _ in 0..<200 {
            if case .installing = setup.phase { try? await Task.sleep(for: .milliseconds(50)) } else { return }
        }
    }
    // `testDelete` took it away, and the free space is that of its volume.
    try? FileManager.default.createDirectory(at: FileManager.default.homeDirectoryForCurrentUser, withIntermediateDirectories: true)
    let nowhere = URL(string: "http://127.0.0.1:9/")!
    let huge = Setup(showing: .ready, packages: [Offer.package(bytes: 1 << 58, sha1: "00", at: nowhere)!])
    await run(huge)
    if case .failed(.full(let needed, let free)) = huge.phase { expect(needed == 1 << 60 && free > 0, "with the two sizes") } else {
        expect(false, "a full disk is seen before the download: \(huge.phase)")
    }
    let alone = Setup(showing: .ready, packages: [Offer.package(bytes: 100, sha1: "00", at: nowhere)!])
    await run(alone)
    expect(alone.phase == .failed(.offline), "without a network it says so: \(alone.phase)")

    guard let offer = Offer(.none) else { return }
    let package = offer.package, setup = Setup(showing: .ready, packages: [package])
    setup.report(package, .downloading(package.bytes / 2))
    expect(abs(setup.progress - 0.5) < 0.01, "half of the bytes fill half of the port: \(setup.progress)")
    setup.report(package, .waiting(package.bytes / 2))
    expect(abs(setup.progress - 0.5) < 0.01 && setup.secondsLeft == nil, "waiting takes nothing back and promises nothing")
    await run(setup)
    expect(setup.phase == .done && setup.progress == 1 && offer.hasArrived, "at the end it is full: \(setup.phase) \(setup.progress)")
}

@MainActor
func testDownloadPace() {
    let start = Date(timeIntervalSince1970: 0)
    var pace = Pace()
    pace.add(0, at: start)
    expect(pace.seconds(for: 100) == nil, "one look tells no pace")
    pace.add(20, at: start.addingTimeInterval(2))
    expect(pace.seconds(for: 100) == nil, "nor do two seconds")
    pace.add(50, at: start.addingTimeInterval(5))
    expect(pace.seconds(for: 100) == 10, "10 bytes a second: \(pace.seconds(for: 100) ?? -1)")
    pace.add(50, at: start.addingTimeInterval(24))
    pace.add(50, at: start.addingTimeInterval(30))
    expect(pace.seconds(for: 100) == nil, "a download that stands still has no end in sight")
    expect(timeLeft(350) == "About 6 minutes left" && timeLeft(20) == "Less than a minute left" && timeLeft(7200) == "About 2 hours left", "it is told roughly")
}

/// Like Google's: compresses for whoever allows it, and can start anywhere in
/// what it sends. The first connection may come to trouble halfway.
private final class FlakyServer: @unchecked Sendable {
    enum Trouble { case none, drops, stalls }

    let url: URL
    private let socketID: Int32, plain: Data, zipped: Data, trouble: Trouble
    /// Where each request wanted to start.
    private(set) var starts: [Int] = []
    var requests: Int { starts.count }

    init?(_ plain: Data, _ zipped: Data, _ trouble: Trouble) {
        (self.plain, self.zipped, self.trouble, socketID) = (plain, zipped, trouble, socket(AF_INET, SOCK_STREAM, 0))
        var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let id = socketID
        let ok = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(id, $0, size) == 0 && listen(id, 8) == 0 && getsockname(id, $0, &size) == 0 }
        }
        url = URL(string: "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/")!
        guard ok else { return nil }
        Thread.detachNewThread { [self] in
            while case let client = accept(socketID, nil, nil), client >= 0 {
                serve(client)
                close(client)
            }
        }
    }

    func stop() { close(socketID) }

    private func serve(_ client: Int32) {
        var on: Int32 = 1, request = "", buffer = [UInt8](repeating: 0, count: 4096)
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        while !request.contains("\r\n\r\n") {
            let count = read(client, &buffer, buffer.count)
            guard count > 0 else { return }
            request += String(decoding: buffer[..<count], as: UTF8.self).lowercased()
        }
        func header(_ name: String) -> Substring? { request.split(separator: "\r\n").first { $0.hasPrefix(name + ":") } }
        let compresses = header("accept-encoding")?.contains("gzip") == true
        let body = compresses ? zipped : plain
        let start = header("range")?.split(separator: "=").last?.split(separator: "-").first.flatMap { Int($0) } ?? 0
        starts.append(start)
        let isTroubled = requests == 1 && trouble != .none, end = isTroubled ? body.count / 2 : body.count
        let head = (start > 0 ? "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(start)-\(body.count - 1)/\(body.count)" : "HTTP/1.1 200 OK")
            + "\r\nContent-Length: \(body.count - start)\r\nAccept-Ranges: bytes\r\nETag: \"\(compresses ? "z" : "p")\"\r\nConnection: close"
            + (compresses ? "\r\nContent-Encoding: gzip" : "") + "\r\n\r\n"
        let answer = Data(head.utf8) + (start < end ? body[start..<end] : Data())
        answer.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count, case let n = write(client, bytes.baseAddress! + sent, bytes.count - sent), n > 0 { sent += n }
        }
        // Until the other side gives up.
        if isTroubled, trouble == .stalls { while read(client, &buffer, buffer.count) > 0 {} }
    }
}
