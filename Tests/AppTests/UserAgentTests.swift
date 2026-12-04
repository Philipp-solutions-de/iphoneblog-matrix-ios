import XCTest
@testable import iphoneblog

/// The User-Agent must be visible ASCII: MAS answered "iPhoneBlog β/1.0.0 iOS" on /oauth2/token
/// with a plain-text 400, and no one could sign in with build 475 (2026-12-04).
final class UserAgentTests: XCTestCase {
    func testBetaNameIsSpelledOut() {
        XCTAssertEqual(MatrixClientFactory.userAgent(appName: "iPhoneBlog β", version: "1.0.0"), "iPhoneBlog Beta/1.0.0 iOS")
    }

    func testLiveNameIsUnchanged() {
        XCTAssertEqual(MatrixClientFactory.userAgent(appName: "iPhoneBlog", version: "1.0.0"), "iPhoneBlog/1.0.0 iOS")
    }

    func testOtherBytesAreDropped() {
        XCTAssertEqual(MatrixClientFactory.userAgent(appName: "Über\tApp", version: "2"), "berApp/2 iOS")
    }

    /// Whatever this build is called, its User-Agent goes through.
    func testThisBuildsUserAgentIsVisibleASCII() {
        let agent = MatrixClientFactory.userAgent(appName: Brand.appName, version: Bundle.main.shortVersion)
        XCTAssertTrue(agent.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value < 0x7F }, agent)
        XCTAssertTrue(agent.hasPrefix("iPhoneBlog"), agent)
    }
}
