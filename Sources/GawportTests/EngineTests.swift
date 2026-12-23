import Foundation
import GawportCore

// Findings E7 and E8 of the 2026-12-23 audit.

func testOldEngineIsRefused() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.setEngineVersion("36.3.10")
    let refused = box.ctl("boot", "One")
    expect(!refused.ok && refused.combined.contains("37.2.12"),
           "an engine with the streaming crash is refused with the version to get: \(refused.combined)")
    let accepted = ["37.2.11", "37.2.12", "37.10.0", "38.0.0"].filter { version in
        box.setEngineVersion(version)
        return EngineBinary(url: box.sdk.appendingPathComponent("emulator/emulator")).isSupported
    }
    expect(accepted == ["37.2.12", "37.10.0", "38.0.0"], "versions compare as numbers: \(accepted)")
    box.setEngineVersion("37.10.0")
    let started = box.ctl("boot", "One")
    expect(!started.combined.contains("37.2.12"), "and a boot takes one that is new enough: \(started.combined)")
    box.ctl("stop", "One")
}

/// The newest engine used to win, tested or not.
func testTestedEngineIsPreferred() {
    let box = Sandbox()
    box.file("later/emulator/source.properties", "Pkg.Revision=37.10.0\n")
    let later = box.home.appendingPathComponent("later/emulator/emulator")
    try? FileManager.default.copyItem(at: box.sdk.appendingPathComponent("emulator/emulator"), to: later)
    box.env = ["ANDROID_HOME": box.home.appendingPathComponent("later").path]
    /// The engine in use, and what `gawport engine` says about it.
    func used(_ args: String...) -> String {
        let line = box.run(["engine"] + args).out.split(separator: "\n").first { $0.hasPrefix("*") } ?? "none"
        return line.dropFirst(2).components(separatedBy: "  ").enumerated().filter { $0.offset != 1 }.map(\.element).joined(separator: " ")
    }
    expect(used() == "Android Emulator 37.3.10 (tested)", "a tested engine comes before a later one: \(used())")
    expect(box.ctl("engine").out.contains("37.10.0  \(later.path)  (untested)"), "which is marked: \(box.ctl("engine").out)")
    expect(used(later.path) == "Android Emulator 37.10.0 (untested)", "a picked one is used anyway: \(used())")
    box.ctl("engine", "auto")
    let tested = EngineBinary(url: box.sdk.appendingPathComponent("emulator/emulator")), untested = EngineBinary(url: later)
    expect(EngineBinary.wayBack(from: tested, automatic: tested) == nil && EngineBinary.wayBack(from: untested, automatic: tested) == .use,
           "a tested engine that is there is not downloaded again")
    expect(EngineBinary.wayBack(from: untested, automatic: untested) == .download && EngineBinary.wayBack(from: nil, automatic: nil) == .download,
           "without one it is")
    box.setEngineVersion("37.4.0")
    expect(used() == "Android Emulator 37.10.0 (untested)", "without a tested one, the newest: \(used())")
    box.setEngineVersion("36.3.10")
    expect(used() == "Android Emulator 37.10.0 (untested)", "and not one that is too old: \(used())")
    expect(box.ctl("engine").out.contains("(too old, needs 37.2.12)"), "which says so")
    box.setEngineVersion("37.2.12")
    expect(used() == "Android Emulator 37.2.12", "the oldest that works is taken, but nobody says that it was tested: \(used())")
    let oldest = EngineBinary(url: tested.url)
    expect(EngineBinary.wayBack(from: oldest, automatic: oldest) == nil && Support.systemDetails(version: "", engine: oldest).hasSuffix("37.2.12"),
           "and no other one is asked for")
}

func testLocalBuildFindsItsLibraries() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    let objs = box.home.appendingPathComponent("objs")
    let bin = box.file("objs/qemu/darwin-aarch64/x").deletingLastPathComponent()
        .appendingPathComponent("qemu-system-aarch64")
    try? FileManager.default.copyItem(at: box.sdk.appendingPathComponent("emulator/emulator"), to: bin)
    box.env = ["GAWPORT_ENGINE_BIN": bin.path]
    box.ctl("boot", "One")
    _ = box.engineArguments
    let dyld = try? String(contentsOf: box.home.appendingPathComponent("engine-dyld"), encoding: .utf8)
    expect(dyld == "\(objs.path)/lib64:\(objs.path)/lib64/qt/lib",
           "a build tree needs no extra environment: \(dyld ?? "nil")")
    expect(box.ctl("engine").out.contains("* Local build  \(bin.path)  (untested)"), "and does not count as tested")
    box.ctl("stop", "One")
}

func testCrashReasonIsShown() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.env = ["GAWPORT_STUB_CRASH": "1"]
    box.ctl("boot", "One", "--wait")
    let status = box.ctl("status", "One").out
    expect(status.contains("Library not loaded: @rpath/libfoo.dylib"), "a failed boot says why: \(status)")
}

func testProblemReport() {
    expect(Support.newIssue.absoluteString == "https://github.com/mmadwn/gawport/issues/new/choose", "a report starts at the forms")
    let box = Sandbox(), engine = box.sdk.appendingPathComponent("emulator/emulator")
    let memory = ProcessInfo.processInfo.physicalMemory >> 30
    let details = Support.systemDetails(version: "0.2.1", engine: EngineBinary(url: engine))
    expect(details.hasPrefix("Gawport 0.2.1, macOS ") && details.hasSuffix(", \(memory) GB, Android Emulator 37.3.10 (tested)")
           && details.components(separatedBy: ", ").count == 6 && !details.contains("unknown") && !details.contains("\n"),
           "one line says what runs where: \(details)")
    box.setEngineVersion("37.4.5")
    expect(Support.systemDetails(version: "", engine: EngineBinary(url: engine)).hasSuffix("37.4.5 (untested)"), "with an untested engine")
    expect(Support.systemDetails(version: "", engine: nil).hasSuffix("Android Emulator not installed"), "and without any")
}

/// Seen in a fresh account: Android asked to allow this Mac, and the app only
/// said "booting" until it gave up.
func testApprovalIsAskedFor() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    let unapproved = box.file("unapproved")
    box.ctl("boot", "One")
    func status(contains text: String) -> Bool { wait { box.ctl("status", "One").out.contains(text) } }
    expect(status(contains: "choose Allow"), "a guest that waits for approval says what to do: \(box.ctl("status", "One").out)")
    try? FileManager.default.removeItem(at: unapproved)
    expect(status(contains: "phase:   ready"), "and is ready once it is given")
    expect(!box.ctl("status", "One").out.contains("failure"), "without the failure lingering")
    box.ctl("stop", "One")
}

/// Half a minute lies between the engine and a booted Android. The step in the middle was not told apart.
func testAndroidAnswersBeforeItIsUp() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    let booting = box.file("booting")
    func life() -> String { (try? String(contentsOf: box.support.appendingPathComponent("lifecycle/gawport_1.json"), encoding: .utf8)) ?? "" }
    box.ctl("boot", "One")
    wait { life().contains("adbReadyAt") }
    expect(life().contains("adbReadyAt") && !life().contains("bootCompletedAt"), "the step is seen while Android starts: \(life())")
    try? FileManager.default.removeItem(at: booting)
    wait { life().contains("bootCompletedAt") }
    expect(box.ctl("status", "One").out.contains("phase:   ready"), "and the start goes on to its end")
    box.ctl("stop", "One")
}

/// The engine refuses frames from a temporary folder other than its own, so a
/// player stayed dark when `gawport` had booted with another TMPDIR.
func testEngineSharesTheTemporaryFolder() {
    let box = Sandbox()
    box.addInstance(1, name: "One")
    box.env = ["TMPDIR": "/private/tmp"]
    box.ctl("boot", "One")
    _ = box.engineArguments
    let folder = try? String(contentsOf: box.home.appendingPathComponent("engine-tmpdir"), encoding: .utf8)
    expect(folder == NSTemporaryDirectory(), "the engine gets the app's temporary folder: \(folder ?? "nil")")
    box.ctl("stop", "One")
}
