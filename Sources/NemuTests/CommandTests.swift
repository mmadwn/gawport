import Foundation

/// Findings M7 and M8: a missing argument crashed, a bad one was ignored.
func testBadArguments() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    for command in ["prefs", "config", "boot", "stop", "delete", "status", "apps", "launch", "shot", "install"] {
        let result = box.ctl(command)
        expect(result.status == 1 && result.combined.contains("instance name"),
               "\(command) without a name explains itself: \(result.status) \(result.combined.prefix(80))")
    }
    let word = box.ctl("config", "One", "--ram", "lots")
    expect(word.status == 1 && word.combined.contains("--ram"), "a word where a number belongs is refused: \(word.combined)")
    expect(box.ctl("create", "Two", "--ram", "1").status == 1, "create refuses a size the engine cannot use")
    let typo = box.ctl("config", "One", "--memory", "3072")
    expect(typo.status == 1 && typo.combined.contains("--memory"), "an unknown option is refused: \(typo.combined)")
    expect(box.ctl("list").out.contains("2048MB"), "nothing changed along the way")
    expect(box.ctl("config", "One", "--ram", "3072").ok && box.ctl("list").out.contains("3072MB"), "a good value applies")
}

/// Finding E11: entries without files could not be deleted, and a delete left
/// its boot record behind.
func testLeftoversCanBeDeleted() {
    let box = Sandbox()
    box.addInstance(1, name: "Ghost")
    try? FileManager.default.removeItem(at: box.avdRoot.appendingPathComponent("nemu_1.avd"))
    try? FileManager.default.removeItem(at: box.avdRoot.appendingPathComponent("nemu_1.ini"))
    expect(box.ctl("delete", "Ghost").ok && box.ctl("list").out == "no instances", "an entry without files can go")

    box.addInstance(2, name: "Two")
    box.ctl("status", "Two")
    expect(box.ctl("delete", "Two").ok, "an instance is deleted")
    let left = (try? FileManager.default.contentsOfDirectory(
        atPath: box.support.appendingPathComponent("lifecycle").path)) ?? []
    expect(!left.contains("nemu_2.json"), "its boot record goes with it: \(left)")
}

func testFailuresReachTheShell() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    let launch = box.ctl("launch", "One", "com.example.missing")
    expect(launch.status == 1 && launch.combined.contains("com.example.missing"), "a failed launch exits 1: \(launch)")
    let install = box.ctl("install", "One", "bad.apk")
    expect(install.status == 1 && install.combined.contains("NOT_APK"), "a failed install exits 1 and says why")
    box.env = ["NEMU_STUB_CRASH": "1"]
    expect(box.ctl("boot", "One", "--wait").status == 1, "a failed boot exits 1")
}
