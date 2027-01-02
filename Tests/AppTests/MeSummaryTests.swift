import XCTest
import UIKit
import IBChatKit
@testable import iphoneblog

/// The grey second lines on Ich's overview (MePages.swift): what pushes, in a few words.
final class MeSummaryTests: XCTestCase {
    func testDefaultsReadArticlesMentionsAndWhatIFollow() {
        XCTAssertEqual(MeSummary.notifications(newArticles: true, mentions: true, followed: true, rooms: [("allgemein", .normal), ("bugs", .normal)]),
                       "Artikel, Erwähnungen, Gefolgtes")
    }

    func testARoomOffNormalIsNamed() {
        XCTAssertEqual(MeSummary.notifications(newArticles: true, mentions: false, followed: false,
                                               rooms: [("allgemein", .normal), ("bugs", .followed), ("market", .muted)]),
                       "Artikel, bugs: Folgen, market: Stumm")
    }

    func testMoreThanTwoChangedRoomsAreACount() {
        XCTAssertEqual(MeSummary.notifications(newArticles: false, mentions: true, followed: false, rooms: [("a", .followed), ("b", .followed), ("c", .muted)]),
                       "Erwähnungen, 3 Räume angepasst")
    }

    func testNothingOnReadsAus() {
        XCTAssertEqual(MeSummary.notifications(newArticles: false, mentions: false, followed: false, rooms: []), "Aus")
    }

    func testOneNamesTheFeedOnlyForMembersWithOne() {
        XCTAssertEqual(MeSummary.one(hasFeed: true), "Video-Feed, Wiedergabeverlauf")
        XCTAssertEqual(MeSummary.one(hasFeed: false), "Wiedergabeverlauf")
    }
}

/// The overview's icons (#199): the app's outline set, as in the tab bar and on the #one tiles,
/// never the filled ones, and each page its own.
final class MePageIconTests: XCTestCase {
    func testIconsAreOutlineAndDistinct() {
        let pages: [Router.MePage] = [.notifications, .one, .privacy, .account, .about]
        for page in pages {
            XCTAssertFalse(page.symbol.contains(".fill"), "\(page) uses a filled icon")
            XCTAssertNotNil(UIImage(systemName: page.symbol), "\(page.symbol) is no SF Symbol")
        }
        XCTAssertEqual(Set(pages.map(\.symbol)).count, pages.count)
    }
}
