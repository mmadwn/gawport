import Foundation

/// A test runner without dependencies: machines with only the Command Line
/// Tools have neither XCTest nor Testing. Checks run one after another on one
/// thread, which is what makes the unprotected counters safe.
nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0

/// Waits for what comes sooner or later. The limit is for a test that fails: on a busy Mac, a
/// program can need ten seconds to start.
@discardableResult
func wait(_ seconds: Double = 60, until isTrue: () -> Bool) -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    while !isTrue() {
        guard Date() < end else { return false }
        usleep(50_000)
    }
    return true
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String,
            file: StaticString = #filePath, line: UInt = #line) {
    checks += 1
    if !condition() {
        failures += 1
        FileHandle.standardError.write(Data("FAIL \(file):\(line): \(message)\n".utf8))
    }
}
