import Foundation
import NemuCore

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
