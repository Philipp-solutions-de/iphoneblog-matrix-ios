import XCTest
@testable import iphoneblog

/// The app reads its test switches in one place, TestSwitches (ios#408).
final class TestSwitchesTests: XCTestCase {
    func testReadsTheProcessEnvironment() {
        XCTAssertEqual(TestSwitches.environment, ProcessInfo.processInfo.environment)
        XCTAssertNil(TestSwitches.value("IPHONEBLOG_NO_SUCH_SWITCH_408"))
        XCTAssertFalse(TestSwitches.isOn("IPHONEBLOG_NO_SUCH_SWITCH_408"))
        XCTAssertFalse(TestSwitches.hasArgument("-IPHONEBLOG_NO_SUCH_ARGUMENT_408"))
    }

    func testUnitTestsKnowTheyAreTests() {
        XCTAssertTrue(TestSwitches.isRunningTests)
    }

    /// No other file in App/Sources reads the environment or the launch arguments. The exception
    /// is MatrixClientFactory, which the extensions compile without TestSwitches.
    func testNoOtherAppSourceReadsTheProcess() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Sources")
        let allowed: Set = ["TestSwitches.swift", "MatrixClientFactory.swift"]
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var checked = 0
        var readers: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            checked += 1
            guard !allowed.contains(file.lastPathComponent) else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            for pattern in ["processInfo.environment", "processInfo.arguments", "CommandLine.arguments"]
                where text.contains(pattern) {
                readers.append("\(file.lastPathComponent): \(pattern)")
            }
        }
        XCTAssertGreaterThan(checked, 50, "found App/Sources at \(sources.path)")
        XCTAssertEqual(readers, [], "read test switches through TestSwitches")
    }
}
