@testable import iphoneblog
import XCTest

/// The rules for #one (App Review 1.2, ios#292): the first-visit card and the page it links.
@MainActor
final class RulesNoticeTests: XCTestCase {
    func testTheCardShowsOnceOnAFirstVisit() {
        XCTAssertTrue(RulesNotice.shouldShow(alreadyShown: false, environment: [:]))
        XCTAssertFalse(RulesNotice.shouldShow(alreadyShown: true, environment: [:]), "after Verstanden it stays away")
    }

    func testTestRunsKeepItOffUnlessATestAsks() {
        XCTAssertFalse(RulesNotice.shouldShow(alreadyShown: false, environment: ["IPHONEBLOG_NO_PUSH_PROMPT": "1"]))
        XCTAssertTrue(RulesNotice.shouldShow(alreadyShown: false,
                                             environment: ["IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_RULES_NOTICE": "1"]))
    }

    func testTheRulesPageOpensInTheBlogsAppView() throws {
        let url = try XCTUnwrap(LegalPage.rules.url)
        XCTAssertEqual(url.host, "www.iphoneblog.de")
        XCTAssertTrue(url.path.hasPrefix("/regeln"))
    }
}
