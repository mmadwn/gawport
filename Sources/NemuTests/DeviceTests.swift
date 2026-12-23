import Foundation
import NemuCore

func testSharedFolderPlan() {
    typealias F = SharedFolder.File
    let old = F(modified: 100, size: 1), new = F(modified: 200, size: 2), newer = F(modified: 300, size: 3)
    func plan(mac: F?, guest: F?, last: F?) -> [SharedFolder.Step] {
        func only(_ f: F?) -> SharedFolder.Listing { f.map { ["a": $0] } ?? [:] }
        return SharedFolder.plan(mac: only(mac), guest: only(guest), last: only(last))
    }
    expect(plan(mac: old, guest: old, last: nil).isEmpty, "equal files stay")
    expect(plan(mac: new, guest: nil, last: nil) == [.push("a")], "a new file on the Mac goes over")
    expect(plan(mac: nil, guest: new, last: nil) == [.pull("a")], "a new file in the guest comes back")
    expect(plan(mac: old, guest: new, last: old) == [.pull("a")], "a change in the guest comes back")
    expect(plan(mac: old, guest: new, last: new) == [.push("a")], "an older file put there on purpose still counts as a change")
    expect(plan(mac: new, guest: newer, last: old) == [.pull("a")], "after two changes the newer one wins")
    expect(plan(mac: old, guest: nil, last: old) == [.deleteOnMac("a")], "a deletion in the guest carries over")
    expect(plan(mac: nil, guest: old, last: old) == [.deleteInGuest("a")], "and one on the Mac")
    expect(plan(mac: new, guest: nil, last: old) == [.push("a")], "but a changed file is never deleted")
    expect(plan(mac: nil, guest: new, last: old) == [.pull("a")], "on either side")
}

func testDeviceInput() {
    expect((try? Coordinate("-6.2088, 106.8456")) == (try? Coordinate(latitude: -6.2088, longitude: 106.8456)),
           "a place copied from a map is read")
    expect((try? Coordinate("91, 0")) == nil && (try? Coordinate("Jakarta")) == nil && (try? Coordinate("1,2,3")) == nil,
           "a place that is none is refused")

    let list = """
    id: 26 or "pixel_7"
        Name: Pixel 7
        OEM : Google
    ---------
    id: 44 or "tv_1080p"
        Name: Television (1080p)
        Tag : android-tv
    ---------
    id: 1 or "Galaxy Nexus"
        Name: Galaxy Nexus
    """
    expect(DeviceModel.parse(list).map(\.name) == ["Pixel 7"], "only current phones and tablets are offered")
    expect(SystemImage(id: "system-images;android-36.1;google_apis;arm64-v8a")?.allowsRoot == true
           && SystemImage(id: Engine.playImage)?.allowsRoot == false && SystemImage(id: "platforms;android-36") == nil,
           "only images without the Play Store allow root")
}

func testDeviceCommands() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    for bad in ["1;reboot:80", "host", "host:99999", "a b:80", "$(id):80"] {
        expect(!box.ctl("proxy", "One", bad).ok, "“\(bad)” is not a proxy")
    }
    expect(box.ctl("root", "One", "on").combined.contains("Play Store"), "root on a locked image says what to do")
    box.ctl("camera", "One", "mac")
    box.ctl("microphone", "One", "on")
    box.ctl("boot", "One")
    let args = box.engineArguments
    expect(args.contains("webcam0") && args.contains("-allow-host-audio"), "the Mac's camera and microphone are passed on: \(args)")
    box.ctl("stop", "One")
    box.ctl("camera", "One", "test")
    try? FileManager.default.removeItem(at: box.home.appendingPathComponent("engine-args"))
    box.ctl("boot", "One")
    expect(!box.engineArguments.contains("webcam0"), "and not without being asked")
    box.ctl("stop", "One")
}
