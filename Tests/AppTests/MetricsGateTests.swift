import StoreKit
import XCTest
@testable import iphoneblog

/// Speed reports leave TestFlight and Xcode builds only, never an App Store copy (GDPR).
final class MetricsGateTests: XCTestCase {
    func testOnlyTestFlightAndXcodeReport() {
        XCTAssertTrue(MetricsReporter.mayReport(.sandbox))
        XCTAssertTrue(MetricsReporter.mayReport(.xcode))
        XCTAssertFalse(MetricsReporter.mayReport(.production))
        XCTAssertFalse(MetricsReporter.mayReport(nil))
    }

    /// The "Ladezeit beim letzten Start" line in Ich follows the same rule.
    func testStartTimingLineOnlyInTestBuilds() {
        XCTAssertTrue(MetricsReporter.isTestBuild(.sandbox))
        XCTAssertTrue(MetricsReporter.isTestBuild(.xcode))
        XCTAssertFalse(MetricsReporter.isTestBuild(.production))
        XCTAssertFalse(MetricsReporter.isTestBuild(nil))
    }
}
