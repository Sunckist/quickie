import Foundation

// A minimal test harness: XCTest and Swift Testing need a full Xcode.

@MainActor var failures = 0

@MainActor
func test(_ name: String, _ body: () throws -> Void) {
    let before = failures
    do {
        try body()
    } catch {
        fail("threw \(error)")
    }
    print(failures == before ? "  ok    \(name)" : "  FAIL  \(name)")
}

@MainActor
func fail(_ message: String, file: StaticString = #fileID, line: UInt = #line) {
    failures += 1
    print("        \(file):\(line): \(message)")
}

@MainActor
func expect(_ condition: Bool, _ message: @autoclosure () -> String = "expectation failed",
            file: StaticString = #fileID, line: UInt = #line) {
    if !condition { fail(message(), file: file, line: line) }
}

@MainActor
func expectEqual<T: Equatable>(_ actual: T, _ expected: T, file: StaticString = #fileID, line: UInt = #line) {
    if actual != expected { fail("expected \(expected), got \(actual)", file: file, line: line) }
}

