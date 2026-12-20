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

    /// ios#491: the answer lives in the app group, which the share extension reads too; the
    /// app's own defaults held it before 1.1 and still count, and carry over into the group.
    func testTheAnswerIsSharedAndAnOldAnswerCarriesOver() throws {
        let group = try XCTUnwrap(UserDefaults(suiteName: "rules-test-group-\(UUID().uuidString)"))
        let legacy = try XCTUnwrap(UserDefaults(suiteName: "rules-test-legacy-\(UUID().uuidString)"))
        XCTAssertFalse(RulesAgreement.shown(group: group, legacy: legacy), "seen before anything happened")
        legacy.set(true, forKey: RulesAgreement.key)
        XCTAssertTrue(RulesAgreement.shown(group: group, legacy: legacy), "the answer from before 1.1 is lost")
        XCTAssertFalse(group.bool(forKey: RulesAgreement.key))
        RulesAgreement.carryOver(group: group, legacy: legacy)
        XCTAssertTrue(group.bool(forKey: RulesAgreement.key), "the old answer did not reach the group")
        let other = try XCTUnwrap(UserDefaults(suiteName: "rules-test-group-\(UUID().uuidString)"))
        RulesAgreement.markShown(group: other)
        XCTAssertTrue(RulesAgreement.shown(group: other, legacy: try XCTUnwrap(UserDefaults(suiteName: "rules-test-empty-\(UUID().uuidString)"))),
                      "a first post from the share extension does not count")
    }

    func testTheRulesPageOpensInTheBlogsAppView() throws {
        let url = try XCTUnwrap(LegalPage.rules.url)
        XCTAssertEqual(url.host, "www.iphoneblog.de")
        XCTAssertTrue(url.path.hasPrefix("/regeln"))
    }
}
