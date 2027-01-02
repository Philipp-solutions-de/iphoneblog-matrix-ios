import XCTest
@testable import iphoneblog

/// Messages imported from Slack in search (hub#50): chat hits with `origin` "slack", labelled
/// "Slack" and found under Foyer; there is no Slack scope of its own (#310).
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

    func testThereIsNoSlackChipFoyerFindsImportedMessages() throws {
        XCTAssertEqual(SiteSearchFilter.allCases.map(\.title), ["Alle", "Beiträge", "Medien", "Links", "Foyer", "Mitglieder"],
                       "no separate Slack scope (#310)")
        XCTAssertEqual(SiteSearchFilter.visible(findsMembers: true), SiteSearchFilter.allCases)
        XCTAssertEqual(SiteSearchFilter.visible(findsMembers: false), SiteSearchFilter.allCases.filter { $0 != .members })
        XCTAssertEqual(SiteSearchFilter.chat.types, [.chat, .discussion])
    }

    func testTheFoyerRequestCarriesNoOrigin() async throws {
        let seen = Seen()
        let model = SiteSearchModel()
        model.setAccount(token: { "t" }, refresh: {})
        model.setTransport { request in
            await seen.add(request)
            return (SlackSearchTests.answer, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        model.filter = .chat
        model.query = "akku"
        for _ in 0..<100 where model.state != .done { try await Task.sleep(for: .milliseconds(20)) }
        let last = await seen.last
        let url = try XCTUnwrap(last?.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "types" }?.value, "chat,discussion")
        XCTAssertNil(items.first { $0.name == "origin" }, "Foyer keeps the imported messages")
        XCTAssertEqual(model.hits.filter(\.isSlack).map(\.label), ["Slack", "Slack", "Slack"],
                       "a Foyer search labels its imported hits")
    }

    func testFoyerCountsImportedMessagesOnce() throws {
        let page = try SiteSearchPage.prepare(Self.answer)
        XCTAssertEqual(SiteSearchFilter.chat.count(in: page.counts), 3, "\"slack\" is a part of \"chat\"")
        XCTAssertEqual(SiteSearchFilter.all.count(in: page.counts), 3)
    }

    func testASlackHitOpensItsRoomAtTheMessageOrItsThread() throws {
        let page = try SiteSearchPage.prepare(Self.answer)
        XCTAssertEqual(Router.target(for: page.hits[0], chat: true), .message(roomID: "!room", eventID: "$A"))
        XCTAssertEqual(Router.target(for: page.hits[1], chat: true), .thread(roomID: "!room", rootEventID: "$Root"))
        XCTAssertEqual(Router.target(for: page.hits[3], chat: true), .message(roomID: "!room", eventID: "$D"))
    }
}

private actor Seen {
    private(set) var last: URLRequest?
    func add(_ request: URLRequest) { last = request }
}
