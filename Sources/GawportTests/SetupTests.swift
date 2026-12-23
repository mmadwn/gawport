import CryptoKit
import Foundation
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

/// CI stopped here with "adb needs 1.6 MB of free space" on an empty disk.
func testFreeSpace() {
    expect(SdkInstaller.free(0, 50) == 50, "0 means that macOS does not know, not that the disk is full")
    expect(SdkInstaller.free(90, 50) == 90 && SdkInstaller.free(nil, 50) == 50, "what macOS can clear away counts as free")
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

/// One lost connection ended the download of Google's image for good. Runs
/// after `testDelete`, in the throwaway home that it leaves the process with.
func testDownloadGoesOnAfterADrop() async {
    guard Sdk.managed.path.contains("/gawport-home-") else { return expect(false, "downloads go to a throwaway home") }
    defer { try? FileManager.default.removeItem(at: Sdk.managed) }
    let box = Sandbox()
    let content = Data((0..<400_000).map { _ in UInt8.random(in: 0...255) })
    try? FileManager.default.createDirectory(at: box.home.appendingPathComponent("platform-tools"), withIntermediateDirectories: true)
    try? content.write(to: box.home.appendingPathComponent("platform-tools/adb"))
    _ = try? Shell.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "cd '\(box.home.path)' && zip -qr a.zip platform-tools && gzip -kn a.zip"])
    guard let file = try? Data(contentsOf: box.home.appendingPathComponent("a.zip")),
          let zipped = try? Data(contentsOf: box.home.appendingPathComponent("a.zip.gz")),
          let server = LocalServer({ flakyAnswer($0, $1, file, zipped) }) else { return expect(false, "the test server starts") }
    defer { server.stop() }
    let sha1 = Insecure.SHA1.hash(data: file).map { String(format: "%02x", $0) }.joined()
    let index = try? SdkIndex.parse(Data("""
    <r><license id="t">Terms</license><remotePackage path="platform-tools"><revision><major>1</major></revision><display-name>adb</display-name>
    <uses-license ref="t"/><channelRef ref="channel-0"/><archives><archive><complete><size>\(file.count)</size><checksum>\(sha1)</checksum>
    <url>a.zip</url></complete><host-os>macosx</host-os></archive></archives></remotePackage></r>
    """.utf8), from: server.url)
    guard let package = index?["platform-tools"] else { return expect(false, "the package is offered") }

    let work = Task { try await SdkInstaller.install(package) { _ in } }
    let limit = Task { try await Task.sleep(for: .seconds(20)); work.cancel() }
    let result = await work.result
    limit.cancel()
    let arrived = try? Data(contentsOf: Sdk.managed.appendingPathComponent("platform-tools/adb"))
    expect(server.requests > 1 && arrived == content, "it goes on after \(server.requests) requests: \(result)")
}

/// Setup downloaded whatever was newest that day.
func testSetupKeepsTheTestedEngine() async {
    guard Sdk.managed.path.contains("/gawport-home-") else { return expect(false, "setup looks at a throwaway home") }
    /// The engine that setup downloads while Google lists `version`.
    func engine(listed version: String, isGone: Bool = false, license: String = "android-sdk-license") async -> SdkPackage? {
        let number = version.split(separator: ".")
        let index = """
        <r><license id="\(license)">Terms</license><remotePackage path="emulator">
        <revision><major>\(number[0])</major><minor>\(number[1])</minor><micro>\(number[2])</micro></revision><display-name>Listed</display-name>
        <uses-license ref="\(license)"/><channelRef ref="channel-0"/><archives><archive><complete><size>7</size><checksum>ab</checksum>
        <url>listed.zip</url></complete><host-os>macosx</host-os><host-arch>aarch64</host-arch></archive></archives></remotePackage></r>
        """
        let server = LocalServer { request, _ in
            let file = request.split(separator: " ")[1].split(separator: "/").last ?? ""
            let isThere = file.hasSuffix(".xml") || file == "emulator-darwin_aarch64-16970787.zip" && !isGone
            let body = request.hasPrefix("get") && isThere ? Data(index.utf8) : Data()
            return Data("HTTP/1.1 \(isThere ? "200 OK" : "404 Not Found")\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body
        }
        guard let server else { return nil }
        defer { server.stop() }
        let found = try? await SdkIndex.fetch(from: server.url)
        expect(found?["emulator"]?.version == version, "the latest one is still offered: \(version)")
        expect(found.map { $0.terms(of: $0.missing()) } == "Terms", "with the same terms")
        return found?.missing().first
    }
    let same = await engine(listed: "37.3.10")
    expect(same?.title == "Listed" && same?.bytes == 7, "the tested engine comes from Google's list: \(same.debugDescription)")
    let later = await engine(listed: "38.1.2")
    expect(later?.version == "37.3.10" && later?.bytes == 420_629_851 && later?.isUntestedEngine == false,
           "also when a later one is listed: \(later.debugDescription)")
    let gone = await engine(listed: "38.1.2", isGone: true)
    expect(gone?.version == "38.1.2" && gone?.isUntestedEngine == true, "until Google drops it: \(gone.debugDescription)")
    let renamed = await engine(listed: "38.1.2", license: "new-license")
    expect(renamed?.version == "38.1.2", "or the terms it came with: \(renamed.debugDescription)")
}

/// Like Google's: compresses for whoever allows it, and can start anywhere in
/// what it sends. The first connection is lost halfway.
private func flakyAnswer(_ request: String, _ number: Int, _ plain: Data, _ zipped: Data) -> Data {
    func header(_ name: String) -> Substring? { request.split(separator: "\r\n").first { $0.hasPrefix(name + ":") } }
    let compresses = header("accept-encoding")?.contains("gzip") == true
    let body = compresses ? zipped : plain
    let start = header("range")?.split(separator: "=").last?.split(separator: "-").first.flatMap { Int($0) } ?? 0
    let end = number == 1 ? body.count / 2 : body.count
    let head = (start > 0 ? "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(start)-\(body.count - 1)/\(body.count)" : "HTTP/1.1 200 OK")
        + "\r\nContent-Length: \(body.count - start)\r\nAccept-Ranges: bytes\r\nETag: \"\(compresses ? "z" : "p")\"\r\nConnection: close"
        + (compresses ? "\r\nContent-Encoding: gzip" : "") + "\r\n\r\n"
    return Data(head.utf8) + (start < end ? body[start..<end] : Data())
}

/// Sends what `answer` makes of a request in lower case and its number.
private final class LocalServer: @unchecked Sendable {
    let url: URL
    private let socketID: Int32, answer: @Sendable (String, Int) -> Data
    private(set) var requests = 0

    init?(_ answer: @escaping @Sendable (String, Int) -> Data) {
        (self.answer, socketID) = (answer, socket(AF_INET, SOCK_STREAM, 0))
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
        requests += 1
        answer(request, requests).withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count, case let n = write(client, bytes.baseAddress! + sent, bytes.count - sent), n > 0 { sent += n }
        }
    }
}
