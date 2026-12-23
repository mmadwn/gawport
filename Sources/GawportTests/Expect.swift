import Foundation

/// A test runner without dependencies: machines with only the Command Line
/// Tools have neither XCTest nor Testing. Checks run one after another on one
/// thread, which is what makes the unprotected counters safe.
nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0

func expect(_ condition: @autoclosure () -> Bool, _ message: String,
            file: StaticString = #filePath, line: UInt = #line) {
    checks += 1
    if !condition() {
        failures += 1
        FileHandle.standardError.write(Data("FAIL \(file):\(line): \(message)\n".utf8))
    }
}
