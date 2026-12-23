import Foundation

// Findings E7 and E8 of the 2026-12-23 audit.

func testOldEngineIsRefused() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.setEngineVersion("36.3.10")
    let refused = box.ctl("boot", "One")
    expect(!refused.ok && refused.combined.contains("37.2.12"),
           "an engine with the streaming crash is refused with the version to get: \(refused.combined)")
    box.setEngineVersion("37.10.0")
    expect(box.ctl("boot", "One", "--wait").out.hasSuffix("ready"), "versions compare as numbers")
    box.ctl("stop", "One")
}

func testLocalBuildFindsItsLibraries() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    let objs = box.home.appendingPathComponent("objs")
    let bin = box.file("objs/qemu/darwin-aarch64/x").deletingLastPathComponent()
        .appendingPathComponent("qemu-system-aarch64")
    try? FileManager.default.copyItem(at: box.sdk.appendingPathComponent("emulator/emulator"), to: bin)
    box.env = ["NEMU_ENGINE_BIN": bin.path]
    box.ctl("boot", "One")
    _ = box.engineArguments
    let dyld = try? String(contentsOf: box.home.appendingPathComponent("engine-dyld"), encoding: .utf8)
    expect(dyld == "\(objs.path)/lib64:\(objs.path)/lib64/qt/lib",
           "a build tree needs no extra environment: \(dyld ?? "nil")")
    box.ctl("stop", "One")
}

func testCrashReasonIsShown() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.env = ["NEMU_STUB_CRASH": "1"]
    box.ctl("boot", "One", "--wait")
    let status = box.ctl("status", "One").out
    expect(status.contains("Library not loaded: @rpath/libfoo.dylib"), "a failed boot says why: \(status)")
}
