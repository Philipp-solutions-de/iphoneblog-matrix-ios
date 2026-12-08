import XCTest
@testable import iphoneblog

/// Imported archive rooms (SlackArchive): which rooms count as one, their order, where they and
/// their search hits open.
@MainActor
final class SlackArchiveTests: XCTestCase {
    // MARK: Detection, by the room's marker alone

    func testAFrozenMarkerMakesAnArchiveRoomWithItsLabel() {
        let content = Data(#"{"source":"slack","label":"Slack-Archiv 2014–2026","from":"2014-09-04","to":"2026-12-08","frozen":true,"channel":"allgemein","open":true}"#.utf8)
        XCTAssertEqual(SlackArchive.label(fromMarker: content), "Slack-Archiv 2014–2026")
    }

    func testAFrozenMarkerWithoutLabelIsStillOne() {
        XCTAssertEqual(SlackArchive.label(fromMarker: Data(#"{"frozen":true}"#.utf8)), "")
    }

    func testNotFrozenOrBrokenIsNoArchive() {
        XCTAssertNil(SlackArchive.label(fromMarker: Data(#"{"frozen":false,"label":"x"}"#.utf8)))
        XCTAssertNil(SlackArchive.label(fromMarker: Data(#"{"label":"x","open":true}"#.utf8)), "frozen missing")
        XCTAssertNil(SlackArchive.label(fromMarker: Data(#"{"frozen":"true"}"#.utf8)), "frozen must be a boolean")
        XCTAssertNil(SlackArchive.label(fromMarker: Data("nope".utf8)))
        XCTAssertNil(SlackArchive.label(fromMarker: Data()))
    }

    func testTheSpaceAliasIsOnTheAccountsServer() {
        XCTAssertEqual(SlackArchive.spaceAlias(userID: "@a:iphoneblog.de"), "#slack-archiv:iphoneblog.de")
        XCTAssertEqual(SlackArchive.spaceAlias(userID: "@a:localhost:8008"), "#slack-archiv:localhost:8008")
    }

    func testTheMarkerPathIsEscaped() {
        XCTAssertEqual(SlackArchive.markerPath(roomID: "!abc:iphoneblog.de"),
                       "/_matrix/client/v3/rooms/!abc:iphoneblog.de/state/de.iphoneblog.archive/")
        XCTAssertEqual(SlackArchive.markerPath(roomID: "!a/b?c"),
                       "/_matrix/client/v3/rooms/!a%2Fb%3Fc/state/de.iphoneblog.archive/")
    }

    // MARK: Order

    func testRoomsFollowTheSpacesOrderThenName() {
        let rooms = ["macos", "zeta", "allgemein", "alpha", "ios27"].map { SlackArchive.Room(id: "!" + $0, name: $0, label: "") }
        let ordered = SlackArchive.ordered(rooms, spaceOrder: ["!allgemein", "!ios27", "!gone", "!macos"])
        XCTAssertEqual(ordered.map(\.name), ["allgemein", "ios27", "macos", "alpha", "zeta"])
    }

    func testWithoutASpaceTheyGoByName() {
        let rooms = ["rss", "One", "events"].map { SlackArchive.Room(id: "!" + $0, name: $0, label: "") }
        XCTAssertEqual(SlackArchive.ordered(rooms, spaceOrder: []).map(\.name), ["events", "One", "rss"])
    }

    // MARK: Navigation

    func testAnArchiveRoomOpensOnItsOwnNotInTheRoomBar() {
        let router = Router()
        router.archiveRoomIDs = ["!archive"]
        router.currentRoomID = "!live"
        router.tab = .search
        router.openRoom("!archive")
        XCTAssertEqual(router.tab, .chat)
        XCTAssertEqual(router.chatPath, [.room("!archive")])
        XCTAssertEqual(router.currentRoomID, "!live", "the #one room bar keeps its room")
    }

    func testAnArchiveThreadGoesOverItsRoom() {
        let router = Router()
        router.archiveRoomIDs = ["!archive"]
        router.tab = .search
        router.openThread(roomID: "!archive", rootEventID: "$root")
        XCTAssertEqual(router.chatPath, [.room("!archive"), .thread(.init(roomID: "!archive", rootEventID: "$root"))])
        XCTAssertTrue(router.isOnScreen(roomID: "!archive", threadRootEventID: "$root"))
    }

    func testSignOutForgetsTheArchive() {
        let router = Router()
        router.archiveRoomIDs = ["!archive"]
        router.reset()
        XCTAssertTrue(router.archiveRoomIDs.isEmpty)
    }

    // MARK: Search

    static let answer = Data("""
    {"total":2,"counts":{"archive":2},"hits":[
      {"id":"archive:$A","type":"archive","label":"Slack-Archiv","title":"","snippet":"der <mark>Akku</mark>",
       "room_id":"!arch","room_name":"allgemein","event_id":"$A","sender_name":"Ehemaliges Mitglied",
       "published":"2016-03-01T10:00:00Z","more":2},
      {"id":"archive:$B","type":"archive","title":"","snippet":"x","room_id":"!arch","room_name":"macos",
       "event_id":"$B","thread_root":"$Root","sender_name":"Jo"}
    ]}
    """.utf8)

    func testArchiveHitsDecodeLikeChatHits() throws {
        let page = try SiteSearchPage.prepare(Self.answer)
        XCTAssertEqual(page.hits.map(\.kind), [.archive, .archive])
        XCTAssertEqual(page.hits[0].label, "Slack-Archiv")
        XCTAssertEqual(page.hits[1].label, "Slack-Archiv", "the fallback label")
        XCTAssertEqual(page.hits[0].meta, "Ehemaliges Mitglied · #allgemein · 1. März 2016")
        XCTAssertEqual(page.hits[0].more, "und 2 weitere Antworten")
        XCTAssertEqual(SiteSearchFilter.archive.count(in: page.counts), 2)
    }

    func testTheArchiveFilterSitsNextToChatAndAsksForArchiveHits() throws {
        let filters = SiteSearchFilter.allCases
        let chat = try XCTUnwrap(filters.firstIndex(of: .chat))
        XCTAssertEqual(filters.firstIndex(of: .archive), chat + 1)
        XCTAssertEqual(SiteSearchFilter.archive.title, "Slack-Archiv")
        XCTAssertEqual(SiteSearchFilter.archive.types, [.archive])
        XCTAssertEqual(SiteSearchFilter.chat.types, [.chat, .discussion], "chat stays without the archive")
    }

    func testOnlySignedInReadersSeeTheArchiveChip() {
        XCTAssertTrue(SiteSearchFilter.visible(signedIn: true).contains(.archive))
        XCTAssertFalse(SiteSearchFilter.visible(signedIn: false).contains(.archive))
        XCTAssertTrue(SiteSearchFilter.visible(signedIn: false).contains(.chat))
    }

    func testSigningOutLeavesTheArchiveChip() {
        let model = SiteSearchModel()
        model.setAccount(token: { "t" }, refresh: {})
        model.filter = .archive
        model.setAccount(token: nil, refresh: {})
        XCTAssertEqual(model.filter, .all)
    }

    func testAnArchiveHitOpensItsRoomAtTheMessageOrItsThread() throws {
        let page = try SiteSearchPage.prepare(Self.answer)
        XCTAssertEqual(Router.target(for: page.hits[0], chat: true), .message(roomID: "!arch", eventID: "$A"))
        XCTAssertEqual(Router.target(for: page.hits[1], chat: true), .thread(roomID: "!arch", rootEventID: "$Root"))
    }
}
