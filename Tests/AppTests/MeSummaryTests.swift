import XCTest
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
