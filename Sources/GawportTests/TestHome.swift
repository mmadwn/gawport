import Darwin
import Foundation
@testable import GawportCore

/// Runs the tests in a process of their own, with a new and empty folder as its home, and never returns.
/// Paths are settled by the first question for them, some while a program loads, so only a program that
/// starts there is sure to never see the devices of whoever runs the tests. This process does nothing
/// else, and it removes the folder that it made. The tests never remove their home.
func runInTestHome() {
    guard ProcessInfo.processInfo.environment["GAWPORT_TEST_HOME"] == nil else { return endWithParent() }
    let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("gawport-home-\(UUID().uuidString)")
    let tests = Process()
    tests.executableURL = Bundle.main.executableURL
    tests.arguments = Array(CommandLine.arguments.dropFirst())
    // Also without the way to a real Android SDK, or to somebody's choice of engine.
    tests.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("ANDROID_") && !$0.key.hasPrefix("GAWPORT_") }
        .merging(["HOME": home.path, "CFFIXED_USER_HOME": home.path, "GAWPORT_TEST_HOME": home.path,
                  // As on a Mac with a lot of room, whatever this one has.
                  "GAWPORT_FREE_SPACE": String(1 << 40)]) { $1 }
    do {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        try tests.run()
    } catch {
        print("nothing was tested: \(error.localizedDescription)")
        exit(1)
    }
    tests.waitUntilExit()
    try? FileManager.default.removeItem(at: home)
    exit(tests.terminationReason == .exit ? tests.terminationStatus : 1)
}

/// Whoever stops the tests stops the process that they see.
private func endWithParent() {
    let parent = getppid()
    Thread.detachNewThread {
        while getppid() == parent { usleep(500_000) }
        _exit(1)
    }
}

/// Every place that Gawport reads or writes is in that folder. The first test, and the only one that ends
/// the run: the others would be at work on real devices.
func testNothingReal() {
    let home = ProcessInfo.processInfo.environment["GAWPORT_TEST_HOME"] ?? "-"
    let real = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? "-"
    let places = [GawportPaths.support, GawportPaths.logs, GawportPaths.instances, GawportPaths.keymaps, GawportPaths.avdRoot, GawportPaths.engineHome,
                  FileManager.default.homeDirectoryForCurrentUser, URL(fileURLWithPath: NSHomeDirectory())] + Sdk.roots
    let outside = places.map(\.path).filter { !"\($0)/".hasPrefix(home + "/") || "\($0)/".hasPrefix(real + "/") }
    expect(outside.isEmpty, "every place is in the home of the tests: \(outside)")
    // Preferences follow the name of a program and not its home: a window of a trial copy wrote its place
    // into those of the real app. Nothing is written to find out, because that would stay behind.
    let preferences = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
    expect(preferences != "com.mmadwn.gawport", "the preferences are not those of the app: \(preferences)")
    if preferences == "com.mmadwn.gawport" { _exit(1) }
    if !outside.isEmpty { _exit(1) }
}
