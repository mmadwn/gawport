import AppKit
@testable import GawportApp
@testable import GawportCore

/// Devices, apps and a disk to show. All names are made up.
@MainActor
enum Samples {
    static func device(_ id: Int, _ name: String, _ width: Int = 720, _ height: Int = 1600, cores: Int = 4, memoryMB: Int = 4096,
                       image: String = "system-images;android-36.1;google_apis_playstore;arm64-v8a") -> Instance {
        Instance(id: String(id), name: name, avdName: "gawport_\(id)", port: 5570 + 2 * id, cores: cores, memoryMB: memoryMB,
                 width: width, height: height, dpi: 320, systemImage: image, device: "medium_phone", createdAt: Date(), lastPid: 0)
    }

    static let pixel = device(1, "Pixel"), racing = device(2, "Racing", 1600, 720, cores: 6, memoryMB: 5461)
    static let tablet = device(3, "Work Tablet", 2560, 1600, cores: 2, memoryMB: 2048)
    static let longName = "Second account for the weekend raid with everyone from the office"

    /// More of everything than anyone should have.
    static let twelve = [
        device(1, longName, 1080, 2424, cores: 16, memoryMB: 16384), device(2, longName + " (2)", 2560, 1440), tablet,
        device(4, "Pneumonoultramicroscopicsilicovolcanoconiosis"), device(5, "A"), racing, device(7, "仕事用のタブレット", 1600, 2560),
        device(8, "Testing, do not delete"), device(9, "Pixel"), device(10, "Pixel"), device(11, "Square", 1080, 1080), device(12, "Old one", 320, 480),
    ]

    static let apps = ["com.example.chess", "com.example.verylongpublisher.somegame.global", "org.example.notes", "org.example.podcasts",
                       "org.example.puzzle.blocks", "org.example.racing.dash"]
    static let fortyApps = (1...40).map { $0 % 3 == 0 ? "com.example.averylongpublishername.international.somegame\($0).global.release" : "org.example.app\($0)" }

    // MARK: States

    static func life(_ phase: InstancePhase, spawned: TimeInterval = 26, engineReady: TimeInterval? = 2, failure: LaunchFailure? = nil) -> LifecycleSnapshot {
        let start = Date(timeIntervalSinceNow: -spawned)
        return LifecycleSnapshot(avd: "", phase: phase, milestones: BootMilestones(
            spawnedAt: start, grpcReadyAt: engineReady.map { start.addingTimeInterval($0) },
            bootCompletedAt: phase == .ready ? start.addingTimeInterval(26) : nil), failure: failure)
    }

    static func running(_ apps: [String] = apps, _ picture: NSImage) -> AppModel.Live {
        .init(isRunning: true, life: life(.ready), apps: apps, preview: picture.tiffRepresentation)
    }

    static let starting = AppModel.Live(isRunning: true, life: life(.booting, spawned: 9))
    static let stopped = AppModel.Live(life: life(.stopped))
    static let failed = AppModel.Live(life: life(.failed, failure: LaunchFailure(kind: .engineExited, message: """
        The engine ended with code 134. dyld: Library not loaded: @rpath/libsomething_with_a_long_name.dylib, referenced from \
        qemu-system-aarch64-headless, tried in every folder that it knows, and also in the ones it does not. Reason: image not found.
        """)))

    // MARK: Disk

    private static let home = FileManager.default.homeDirectoryForCurrentUser

    /// Runs before every scene, only ever in the throwaway home.
    static func resetHome() {
        guard home.path.contains("/gawport-gallery-") else { fatalError("the gallery writes to a throwaway home only") }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? [] {
            try? FileManager.default.removeItem(at: home.appendingPathComponent(name))
        }
        try? GawportPaths.ensure()
        fillSdk()
        for device in [pixel, racing] { write(device, refreshRate: device.id == "2" ? 120 : 60) }
        OfflineGoogle.answers = true
    }

    static func fillSdk(engine: String = "37.3.10", images: [String] = ["android-36.1/google_apis_playstore"]) {
        put("sdk/emulator/emulator", "", isProgram: true)
        put("sdk/emulator/source.properties", "Pkg.Revision=\(engine)\n")
        put("sdk/platform-tools/adb", "#!/bin/sh\nexit 1\n", isProgram: true)
        for image in images { put("sdk/system-images/\(image)/arm64-v8a/system.img", "") }
    }

    static func removeSdk() { try? FileManager.default.removeItem(at: GawportPaths.support.appendingPathComponent("sdk")) }

    /// The hardware form reads what the engine would read.
    static func write(_ device: Instance, refreshRate: Int = 60) {
        var config = ConfigFile(contents: "")
        (try? InstancePreferences(cores: device.cores, memoryMB: device.memoryMB, width: device.width, height: device.height,
                                  dpi: device.dpi, refreshRate: refreshRate))?.write(to: &config)
        try? FileManager.default.createDirectory(at: device.avdDir, withIntermediateDirectories: true)
        try? config.lines.joined(separator: "\n").write(to: device.configFile, atomically: true, encoding: .utf8)
    }

    private static func put(_ path: String, _ text: String, isProgram: Bool = false) {
        let file = GawportPaths.support.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: file, atomically: true, encoding: .utf8)
        if isProgram { chmod(file.path, 0o755) }
    }

    // MARK: Google

    static let terms = "Terms and Conditions\n\nThis text stands in for Google's license.\n\n" + (1...30).map {
        "\($0). A paragraph of about the length that such a license has, so that the box around it has to scroll and its lines wrap where they would."
    }.joined(separator: "\n\n")

    /// What a new Mac has to download, in Google's own format.
    static func index(_ file: String) -> Data {
        func package(_ path: String, _ version: String, _ bytes: Int) -> String {
            let numbers = version.split(separator: "."), names = ["major", "minor", "micro"]
            return """
            <remotePackage path="\(path)"><revision>\(zip(names, numbers).map { "<\($0)>\($1)</\($0)>" }.joined())</revision>
            <display-name>\(path)</display-name><uses-license ref="terms"/><channelRef ref="channel-0"/><archives><archive>
            <complete><size>\(bytes)</size><checksum>00</checksum><url>a.zip</url></complete></archive></archives></remotePackage>
            """
        }
        func images(_ kind: String) -> String {
            ["37.2", "37.0", "36.1"].map { package("system-images;android-\($0);\(kind);arm64-v8a", "3", 1_960_000_000) }.joined()
        }
        let list = file.contains("repository2") ? package("emulator", "37.3.10", 420_600_000) + package("platform-tools", "37.0.3", 16_600_000)
            : images(file.contains("playstore") ? "google_apis_playstore" : "google_apis")
        return Data("<r><license id=\"terms\">\(terms)</license>\(list)</r>".utf8)
    }

    static var packages: [SdkPackage] {
        let base = SdkIndex.base
        let tools = (try? SdkIndex.parse(index("repository2"), from: base))?.packages ?? []
        return tools + ((try? SdkIndex.parse(index("playstore"), from: base))?.packages.suffix(1) ?? [])
    }
}

/// Stands between the views and the network. Nothing gets out.
final class OfflineGoogle: URLProtocol {
    /// Off, a request waits for good.
    nonisolated(unsafe) static var answers = true

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard Self.answers, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { return }
        let data = DispatchQueue.main.sync { MainActor.assumeIsolated { Samples.index(url.path) } }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
