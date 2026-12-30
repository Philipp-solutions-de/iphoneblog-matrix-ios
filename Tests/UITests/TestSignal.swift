import XCTest

/// A sign from the test to the running app: a file whose path the test hands over at the launch and which it
/// makes when the app may go on. For what must not happen before the test has looked, and which a fixed time
/// would let happen too early on a slow machine. App and test share the file by its path, which works in the
/// simulator only.
struct TestSignal {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("signal-\(UUID().uuidString)").path

    func give() {
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: nil), "void: the test could not give its sign at \(path)")
    }
}
