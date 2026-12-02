import XCTest
@testable import iphoneblog

/// The brand is spelt "iPhoneBlog" wherever a person reads it (Alex, approved by Thorsten on
/// 2026-11-20): under the icon, as the push title, in Element X's texts. Domains stay lower-case.
/// The beta app adds " β", so nobody mistakes it for the live app (docs/releasing.md).
final class BrandSpellingTests: XCTestCase {
    func testAppNameIsSpeltIPhoneBlog() {
        switch Brand.app {
        case "live": XCTAssertEqual(Brand.appName, "iPhoneBlog")
        case "beta": XCTAssertEqual(Brand.appName, "iPhoneBlog β")
        default: XCTFail("unknown app \(Brand.app)")
        }
    }
}
