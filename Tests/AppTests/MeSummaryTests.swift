import XCTest
import UIKit
@testable import iphoneblog

/// The grey second lines on Ich's overview (MePages.swift): what pushes, in a few words.
final class MeSummaryTests: XCTestCase {
    func testDefaultsReadArticlesAndMentions() {
        let rooms: [(name: String, mode: NotificationPrefs.ChannelMode)] = [("allgemein", .mentions), ("bugs", .mentions)]
        XCTAssertEqual(MeSummary.notifications(newArticles: true, mentions: true, rooms: rooms), "Artikel, Erwähnungen")
    }

    func testARoomOffTheDefaultIsNamed() {
        let rooms: [(name: String, mode: NotificationPrefs.ChannelMode)] = [("allgemein", .mentions), ("bugs", .all), ("market", .mute)]
        XCTAssertEqual(MeSummary.notifications(newArticles: true, mentions: false, rooms: rooms), "Artikel, bugs: Alle, market: Aus")
    }

    func testMoreThanTwoChangedRoomsAreACount() {
        let rooms: [(name: String, mode: NotificationPrefs.ChannelMode)] = [("a", .all), ("b", .all), ("c", .mute)]
        XCTAssertEqual(MeSummary.notifications(newArticles: false, mentions: true, rooms: rooms), "Erwähnungen, 3 Kanäle angepasst")
    }

    func testNothingOnReadsAus() {
        XCTAssertEqual(MeSummary.notifications(newArticles: false, mentions: false, rooms: []), "Aus")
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
