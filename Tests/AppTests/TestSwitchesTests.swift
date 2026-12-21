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
        // The checkout these tests run in. CI builds the bundle on one Mac and may run it on
        // another, where #filePath (the building Mac's checkout) does not exist; build.sh passes
        // its own root. Run from Xcode, #filePath is this checkout.
        let root = ProcessInfo.processInfo.environment["IPHONEBLOG_SOURCE_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("App/Sources")
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sources.path, isDirectory: &isFolder), isFolder.boolValue else {
            return XCTFail("no App/Sources at \(sources.path): this test cannot check anything")
        }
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
