import XCTest
@testable import iphoneblog

/// Messages imported from Slack in search (hub#50): chat hits with `origin` "slack", and a
/// "Slack" scope that asks for `origin=slack`.
@MainActor
final class SlackSearchTests: XCTestCase {
    static let answer = Data("""
    {"total":3,"counts":{"chat":3,"slack":2},"hits":[
      {"id":"chat:$A","type":"chat","origin":"slack","label":"Foyer","title":"","snippet":"der <mark>Akku</mark>",
       "room_id":"!room","room_name":"Allgemein","event_id":"$A","sender_name":"Ehemaliges Mitglied",
       "published":"2016-03-01T10:00:00Z","more":2},
      {"id":"chat:$B","type":"chat","origin":"slack","title":"","snippet":"x","room_id":"!room","room_name":"Software",
       "event_id":"$B","thread_root":"$Root","sender_name":"Jo"},
      {"id":"chat:$C","type":"chat","label":"Foyer","title":"","snippet":"y","room_id":"!room","event_id":"$C"},
      {"id":"archive:$D","type":"archive","label":"Slack-Archiv","title":"","snippet":"z","room_id":"!room",
       "room_name":"Allgemein","event_id":"$D","sender_name":"Tom B."}
    ]}
    """.utf8)

    func testSlackHitsAreChatHitsLabelledSlack() throws {
        let page = try SiteSearchPage.prepare(Self.answer)
        XCTAssertEqual(page.hits.map(\.kind), [.chat, .chat, .chat, .archive])
        XCTAssertEqual(page.hits.map(\.isSlack), [true, true, false, true])
        XCTAssertEqual(page.hits.map(\.label), ["Slack", "Slack", "Foyer", "Slack"],
                       "the app's own label, also over the server's older \"Slack-Archiv\"")
        XCTAssertEqual(page.hits[3].meta, "Tom B. · #Allgemein")
        XCTAssertEqual(page.hits[0].meta, "Ehemaliges Mitglied · #Allgemein · 1. März 2016")
        XCTAssertEqual(page.hits[0].more, "und 2 weitere Antworten")
    }

    func testTheSlackFilterSitsNextToFoyerAndAsksForSlackOnly() throws {
        let filters = SiteSearchFilter.allCases
        let chat = try XCTUnwrap(filters.firstIndex(of: .chat))
        XCTAssertEqual(filters.firstIndex(of: .slack), chat + 1)
        XCTAssertEqual(SiteSearchFilter.slack.title, "Slack")
        if SiteSearchFilter.slackByOrigin {
            XCTAssertEqual(SiteSearchFilter.slack.types, [.chat])
            XCTAssertEqual(SiteSearchFilter.slack.origin, "slack")
        } else {
            // Until the search API filters by origin (hub#50): its type `archive`.
            XCTAssertEqual(SiteSearchFilter.slack.types, [.archive])
            XCTAssertNil(SiteSearchFilter.slack.origin)
        }
        XCTAssertNil(SiteSearchFilter.chat.origin, "Foyer keeps the imported messages")
        XCTAssertEqual(SiteSearchFilter.chat.types, [.chat, .discussion])
    }

    func testTheSlackRequestCarriesOrigin() throws {
        let client = SiteSearchClient(endpoint: URL(string: "https://example.org/_iphoneblog/v1/search")!, token: { nil }, refresh: {})
        let request = try XCTUnwrap(client.request(query: "akku", types: [.chat], origin: "slack", page: 1, token: "t"))
        let items = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "types" }?.value, "chat")
        XCTAssertEqual(items.first { $0.name == "origin" }?.value, "slack")
        let plain = try XCTUnwrap(client.request(query: "akku", types: nil, page: 1, token: nil))
        XCTAssertFalse(plain.url?.absoluteString.contains("origin") ?? true)
    }

    func testTheSlackChipCountsItsOwn() throws {
        let page = try SiteSearchPage.prepare(Self.answer)
        XCTAssertEqual(SiteSearchFilter.slack.count(in: page.counts), 2)
        XCTAssertEqual(SiteSearchFilter.slack.count(in: ["archive": 5]), 5, "the older type's count")
        XCTAssertEqual(SiteSearchFilter.slack.count(in: [:]), 0)
    }

    func testOnlySignedInReadersSeeTheSlackChip() {
        XCTAssertTrue(SiteSearchFilter.visible(signedIn: true).contains(.slack))
        XCTAssertFalse(SiteSearchFilter.visible(signedIn: false).contains(.slack))
        XCTAssertTrue(SiteSearchFilter.visible(signedIn: false).contains(.chat))
    }

    func testSigningOutLeavesTheSlackChip() {
        let model = SiteSearchModel()
        model.setAccount(token: { "t" }, refresh: {})
        model.filter = .slack
        model.setAccount(token: nil, refresh: {})
        XCTAssertEqual(model.filter, .all)
    }

    func testASlackHitOpensItsRoomAtTheMessageOrItsThread() throws {
        let page = try SiteSearchPage.prepare(Self.answer)
        XCTAssertEqual(Router.target(for: page.hits[0], chat: true), .message(roomID: "!room", eventID: "$A"))
        XCTAssertEqual(Router.target(for: page.hits[1], chat: true), .thread(roomID: "!room", rootEventID: "$Root"))
        XCTAssertEqual(Router.target(for: page.hits[3], chat: true), .message(roomID: "!room", eventID: "$D"))
    }
}
