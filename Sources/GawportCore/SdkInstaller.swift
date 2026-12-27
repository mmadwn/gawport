import CryptoKit
import Foundation
import os

/// One thing Google offers for download: the emulator, adb, or an Android image.
public struct SdkPackage: Identifiable, Equatable, Sendable {
    /// "emulator" or "system-images;android-36.1;google_apis;arm64-v8a"
    public let id: String
    public let title: String
    public let version: String
    public let bytes: Int64
    let url: URL
    let sha1: String
    let licenseID: String

    /// Where it goes in an SDK. The archive holds the last folder of this path.
    var path: String { id.replacingOccurrences(of: ";", with: "/") }

    public func isInstalled(in sdk: URL = Sdk.managed) -> Bool {
        FileManager.default.fileExists(atPath: sdk.appendingPathComponent(path).path)
    }

    /// An engine that came out after the last one Gawport was tested with.
    public var isUntestedEngine: Bool { id == "emulator" && EngineBinary.isUntested(version) }

    /// `EngineBinary.testedVersion` as Google's index listed it in December
    /// 2026. The two change together.
    static func testedEngine(in folder: URL) -> SdkPackage {
        SdkPackage(id: "emulator", title: "Android Emulator", version: EngineBinary.testedVersion, bytes: 420_629_851,
                   url: folder.appendingPathComponent("emulator-darwin_aarch64-16970787.zip"),
                   sha1: "3ec739595d44092e835f006d806dd380bc8d6dd7", licenseID: "android-sdk-license")
    }
}

/// What Google offers, from the index its own tools read. Gawport passes nothing
/// on itself: every file comes from Google to the user, under Google's terms.
public struct SdkIndex: Sendable {
    public let packages: [SdkPackage]
    let licenses: [String: String]
    /// The engine that setup downloads: the tested one, also when Google lists
    /// a later one. Once the tested one is gone, whatever Google lists.
    public private(set) var engine: SdkPackage?

    public static let base = URL(string: "https://dl.google.com/android/repository/")!

    /// The terms of these packages, each text once.
    public func terms(of packages: [SdkPackage]) -> String {
        var seen = Set<String>()
        return packages.map(\.licenseID).filter { seen.insert($0).inserted }.compactMap { licenses[$0] }
            .joined(separator: "\n\n———\n\n")
    }

    public subscript(id: String) -> SdkPackage? { packages.first { $0.id == id } }

    /// Everything a first instance needs that is not there yet.
    public func missing() -> [SdkPackage] {
        [EngineBinary.isInstalled ? nil : engine,
         Sdk.adb == nil ? self["platform-tools"] : nil,
         SystemImage.installed.isEmpty ? self[Engine.playImage] : nil].compactMap { $0 }
    }

    public var images: [SdkPackage] { packages.filter { SystemImage(id: $0.id) != nil } }

    public static func fetch(from base: URL = base) async throws -> SdkIndex {
        var packages: [SdkPackage] = [], licenses: [String: String] = [:]
        for file in ["repository2-3.xml", "sys-img/google_apis_playstore/sys-img2-3.xml", "sys-img/google_apis/sys-img2-3.xml"] {
            let url = base.appendingPathComponent(file)
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw GawportError.failed(tr("Google's download server did not answer. Try again later."))
            }
            let part = try parse(data, from: url.deletingLastPathComponent())
            packages += part.packages
            licenses.merge(part.licenses) { $1 }
        }
        var index = SdkIndex(packages: packages, licenses: licenses)
        index.engine = index["emulator"]
        if index.engine?.version != EngineBinary.testedVersion {
            let tested = SdkPackage.testedEngine(in: base)
            // Asked now, because the size and the terms are shown before the download.
            if licenses[tested.licenseID] != nil, await !isGone(tested.url) { index.engine = tested }
        }
        return index
    }

    private static func isGone(_ url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        return (try? await URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode == 404
    }

    /// Reads the stable releases that run on Apple silicon.
    public static func parse(_ data: Data, from folder: URL) throws -> SdkIndex {
        let document = try XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever)
        func text(_ node: XMLNode, _ path: String) -> String? { try? node.nodes(forXPath: path).first?.stringValue }
        var licenses: [String: String] = [:]
        for node in try document.nodes(forXPath: "//*[local-name()='license']") {
            if let id = (node as? XMLElement)?.attribute(forName: "id")?.stringValue { licenses[id] = node.stringValue }
        }
        let packages = try document.nodes(forXPath: "//*[local-name()='remotePackage']").compactMap { node -> SdkPackage? in
            guard let id = (node as? XMLElement)?.attribute(forName: "path")?.stringValue,
                  ["emulator", "platform-tools"].contains(id) || SystemImage(id: id).map({ $0.version >= [34] && !$0.kind.contains("tablet") }) == true,
                  text(node, "channelRef/@ref") == "channel-0", let title = text(node, "display-name"),
                  let license = text(node, "uses-license/@ref"),
                  let archive = try? node.nodes(forXPath: """
                  archives/archive[(not(host-os) or host-os='macosx') and (not(host-arch) or host-arch='aarch64')]/complete
                  """).first,
                  let size = text(archive, "size").flatMap(Int64.init), let sha1 = text(archive, "checksum"),
                  let file = text(archive, "url"), !file.contains("/"), !file.contains("..") else { return nil }
            let version = ["major", "minor", "micro"].compactMap { text(node, "revision/\($0)") }.joined(separator: ".")
            return SdkPackage(id: id, title: title, version: version, bytes: size, url: folder.appendingPathComponent(file),
                              sha1: sha1, licenseID: license)
        }
        return SdkIndex(packages: packages, licenses: licenses)
    }
}

extension SystemImage {
    /// "36.1" as [36, 1], for comparing. Previews have none.
    var version: [Int] { release.split(separator: ".").map { Int($0) ?? 0 } }
}

private func >= (a: [Int], b: [Int]) -> Bool { !a.lexicographicallyPrecedes(b) }

/// Downloads packages into Gawport's own SDK, next to Android Studio's if any.
public enum SdkInstaller {
    public enum Step: Equatable, Sendable {
        case downloading(Int64)
        /// The connection is lost. The download goes on by itself once it is back.
        case waiting(Int64)
        case checking
        /// With the part that is on the disk.
        case unpacking(Double)
    }

    /// An archive and what comes out of it lie side by side for a moment.
    /// On a new Mac the first device then has to start on what is left; unpacked, they are not twice their size.
    public static func space(for packages: [SdkPackage], andDevice: Bool = false) -> Int64 {
        let bytes = packages.map(\.bytes).reduce(0, +)
        guard andDevice else { return bytes * 4 }
        // The engine that comes with them is the one that Gawport makes the disks for.
        let isOurs = packages.contains { $0.id == "emulator" } || EngineBinary.current?.isTested == true
        return max(bytes * 4, bytes * 2 + Room.forFirstDevice(isOurs: isOurs))
    }

    /// The space these need when this Mac has less, and what it has.
    public static func shortage(for packages: [SdkPackage], andDevice: Bool = false) -> (needed: Int64, free: Int64)? {
        let home = FileManager.default.homeDirectoryForCurrentUser, needed = space(for: packages, andDevice: andDevice)
        if andDevice { return Room.free > needed ? nil : (needed, Room.free) }
        let space = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let free = free(space?.volumeAvailableCapacityForImportantUsage, space?.volumeAvailableCapacity)
        return free > needed ? nil : (needed, free)
    }

    /// Whether an error means that the Mac did not reach Google.
    public static func isOffline(_ error: Error) -> Bool {
        let lost: [URLError.Code] = [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                                     .dnsLookupFailed, .timedOut, .dataNotAllowed, .internationalRoamingOff]
        return (error as? URLError).map { lost.contains($0.code) } ?? false
    }

    public static func install(_ package: SdkPackage, progress: @escaping @Sendable (Step) -> Void) async throws {
        let fm = FileManager.default, target = Sdk.managed.appendingPathComponent(package.path)
        let parent = target.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        if let short = shortage(for: [package]) {
            let size = ByteCountFormatter.string(fromByteCount: short.needed, countStyle: .file)
            throw GawportError.failed(tr("\(package.title) needs \(size) of free space."))
        }

        let scratch = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: parent, create: true)
        defer { try? fm.removeItem(at: scratch) }
        let archive = scratch.appendingPathComponent("package.zip")
        try await Download(package.url, to: archive, progress: progress).run()

        progress(.checking)
        guard try sha1(of: archive) == package.sha1 else {
            throw GawportError.failed(tr("\(package.title) arrived damaged. Try again."))
        }
        progress(.unpacking(0))
        let content = scratch.appendingPathComponent(target.lastPathComponent)
        do { try unpack(archive, into: scratch) { progress(.unpacking($0)) } } catch {
            throw GawportError.failed(tr("\(package.title) could not be unpacked: \(error.localizedDescription)"))
        }
        try Task.checkCancellation()
        if fm.fileExists(atPath: target.path) {
            // Its files are in use by every running instance.
            guard EngineProcess.running().isEmpty else { throw GawportError.failed(tr("Stop all devices first, then update.")) }
            _ = try fm.replaceItemAt(target, withItemAt: content)
        } else {
            try fm.moveItem(at: content, to: target)
        }
    }

    /// The first number includes what macOS would clear away. It is 0 when
    /// macOS cannot tell, as seen on a fresh one, so the plain number counts too.
    public static func free(_ important: Int64?, _ plain: Int?) -> Int64 {
        max(important ?? 0, plain.map(Int64.init) ?? .max)
    }

    /// `tar` goes by the index at the end of a ZIP. `ditto` reads from entry to
    /// entry and gets lost in Google's images of more than 4 GB, where nothing
    /// in front of the data says how long the trailer behind it is.
    public static func unpack(_ archive: URL, into folder: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) throws {
        // `tar` says nothing on its way, and Google's images take minutes. What is on the disk does.
        let whole = Double(max(contentSize(of: archive), 1)), watch = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        watch.schedule(deadline: .now() + 0.5, repeating: 0.5)
        watch.setEventHandler { progress(min(Double(size(of: folder, without: archive)) / whole, 1)) }
        watch.resume()
        defer { watch.cancel() }
        let result = try Shell.run(tar, ["-xf", archive.path, "-C", folder.path])
        guard result.ok else { throw GawportError.failed(result.combined) }
    }

    private static let tar = URL(fileURLWithPath: "/usr/bin/tar")

    /// Of all files in an archive once they are unpacked.
    static func contentSize(of archive: URL) -> Int64 {
        let list = (try? Shell.run(tar, ["-tvf", archive.path], env: ["LC_ALL": "C"]))?.out ?? ""
        // -rw-r--r--  0 0      0        3000 Jan  1  1980 arm64-v8a/system.img
        return list.split(separator: "\n").reduce(0) { sum, line in
            let fields = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            return sum + (fields.count > 4 ? Int64(fields[4]) ?? 0 : 0)
        }
    }

    private static func size(of folder: URL, without archive: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { sum, file in
            file.lastPathComponent == archive.lastPathComponent ? sum : sum + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
    }

    private static func sha1(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = Insecure.SHA1()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// One file over HTTP. Goes on where it stopped when the connection drops,
/// for which it has to come as it is: Google compresses some packages for
/// whoever allows it, and nobody can start in the middle of that.
private final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let url: URL, file: URL
    private let progress: @Sendable (SdkInstaller.Step) -> Void
    private let lock = NSLock()
    private var waiting: CheckedContinuation<Void, Error>?
    private var task: URLSessionDownloadTask?
    private var isCancelled = false
    private var bytes: Int64 = 0
    /// What is left of downloads that were cancelled or given up, so that the next try goes on there.
    private static let unfinished = OSAllocatedUnfairLock<[URL: Data]>(initialState: [:])
    private static func keep(_ rest: Data?, of url: URL) { unfinished.withLock { $0[url] = rest } }

    init(_ url: URL, to file: URL, progress: @escaping @Sendable (SdkInstaller.Step) -> Void) {
        (self.url, self.file, self.progress) = (url, file, progress)
    }

    func run() async throws {
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        var rest = Self.unfinished.withLock { $0.removeValue(forKey: url) }, isOld = rest != nil, tries = 0
        while true {
            do {
                return try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { continuation in
                        let task = rest.map(session.downloadTask(withResumeData:)) ?? session.downloadTask(with: request)
                        let stop = lock.withLock {
                            (waiting, self.task) = (continuation, task)
                            return isCancelled
                        }
                        if stop { task.cancel() } else { task.resume() }
                    }
                } onCancel: {
                    lock.withLock {
                        isCancelled = true
                        task?.cancel { [url] rest in Self.keep(rest, of: url) }
                    }
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                let isOffline = SdkInstaller.isOffline(error)
                rest = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data ?? (isOffline ? rest : nil)
                // The file behind an earlier try may be gone by now, and then it starts over, once.
                let startsOver = isOld && rest == nil
                isOld = false
                if startsOver { continue }
                tries += 1
                // Without resume data it would start from zero over and over.
                guard rest != nil, tries < 20 else {
                    Self.keep(rest, of: url)
                    throw error
                }
                progress(.waiting(lock.withLock { bytes }))
                do { try await Task.sleep(for: .seconds(min(tries * 2, 20))) } catch {
                    Self.keep(rest, of: url)
                    throw error
                }
            }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.withLock {
            waiting?.resume(with: result)
            waiting = nil
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        lock.withLock { bytes = totalBytesWritten }
        progress(.downloading(totalBytesWritten))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file at `location` is gone once this returns.
        guard (downloadTask.response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true else {
            return finish(.failure(GawportError.failed(tr("Google's download server did not answer. Try again later."))))
        }
        finish(Result { try FileManager.default.moveItem(at: location, to: file) })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
