import XCTest
@testable import iphoneblog

/// "Beiträge" in a person's profile (hub#236): whether it is there at all, the list and its ways to fail.
@MainActor
final class PersonPostsTests: XCTestCase {
    private static func answer(_ ids: [String], next: String? = nil) throws -> Data {
        let hits = ids.map { ["id": $0, "type": "chat", "room_id": "!a:example.org", "room_name": "Technik", "event_id": "$\($0)",
                              "published": "2026-12-20T10:00:00Z", "snippet": "Kaffee &amp; Kuchen", "score": 0, "more": 0] as [String: Any] }
        return try JSONSerialization.data(withJSONObject: ["hits": hits, "next": next ?? NSNull()] as [String: Any])
    }

    @MainActor private final class Server {
        var pages: [Result<PersonPosts.Page, Error>] = [], asked: [String?] = [], isOff = false
        private(set) lazy var model = PersonPostsModel(load: { [unowned self] before in
            asked.append(before)
            return try pages.removeFirst().get()
        }, isOff: { [unowned self] in isOff })
    }

    private func page(_ ids: [String], next: String? = nil) async throws -> PersonPosts.Page { try await PersonPosts.page(Self.answer(ids, next: next)) }

    // MARK: Whether it is there

    func testOnlyAListIsAYesAndAnErrorChangesNothing() async throws {
        let list = try Self.answer([])
        XCTAssertEqual(PersonPosts.word(list, 200), .yes)
        XCTAssertEqual(PersonPosts.word(Data("<html>".utf8), 200), .no)
        for status in [400, 403, 404] { XCTAssertEqual(PersonPosts.word(list, status), .no, "\(status)") }
        for status in [401, 429, 500, 503] { XCTAssertEqual(PersonPosts.word(Data(), status), .noAnswer, "\(status)") }

        var status = 503, shown: [Bool] = [], asked = 0, now = Date(timeIntervalSince1970: 1_800_000_000)
        let offer = ServerOffer(answerLasts: 86_400)
        offer.attach(.init(ask: { asked += 1; return PersonPosts.word(list, status) }, isMember: { true }, show: { shown.append($0) }, now: { now }))
        func aDayLater(_ answer: Int) async {
            now += 86_400
            status = answer
            _ = await offer.turn()
        }
        await aDayLater(503)
        await aDayLater(404)
        XCTAssertEqual(shown, [], "there before the server said yes")
        await aDayLater(200)
        now += 86_399
        _ = await offer.turn()
        XCTAssertEqual(asked, 3, "asked more than once a day")
        await aDayLater(503)
        XCTAssertEqual(shown, [true], "an error took it away")
        await aDayLater(404)
        XCTAssertEqual(shown, [true, false], "turned off, and still there")
    }

    func testBlockedPeopleAndThoseFromTheOldSlackHaveNoRow() {
        func isShown(_ person: String = "@anna:example.org", offered: Bool = true, blocked: Bool = false) -> Bool {
            PersonPosts.isShown(for: person, offered: offered, blocked: blocked)
        }
        XCTAssertTrue(isShown())
        XCTAssertFalse(isShown(offered: false))
        XCTAssertFalse(isShown(blocked: true))
        XCTAssertFalse(isShown("@slack_u0test:example.org"))
    }

    // MARK: The list

    func testThePersonStandsInTheBodyAndWhereItGoesOnIsSentBackAsItCame() throws {
        XCTAssertFalse(PersonPosts.path.contains("?"))
        func body(_ before: String?) throws -> NSDictionary? {
            try JSONSerialization.jsonObject(with: PersonPosts.body("@anna:example.org", before: before)) as? NSDictionary
        }
        XCTAssertEqual(try body(nil), ["user_id": "@anna:example.org", "limit": 20])
        XCTAssertEqual(try body("1766700000000.1"), ["user_id": "@anna:example.org", "limit": 20, "before": "1766700000000.1"])
    }

    func testAnAnswerBecomesTheSearchsRows() async throws {
        let answer = try await page(["a"])
        let hit = try XCTUnwrap(answer.hits.first)
        XCTAssertEqual(String(hit.snippet.characters), "Kaffee & Kuchen")
        XCTAssertEqual(hit.meta, "#Technik · 20. Dez. 2026")
        XCTAssertEqual(Router.target(for: hit, chat: true), .message(roomID: "!a:example.org", eventID: "$a"))
    }

    func testItPagesToTheEndAndAFailedPageCanBeAskedAgain() async throws {
        let server = Server(), model = server.model
        server.pages = [.success(try await page(["a", "b"], next: "2.0")), .failure(SiteSearchError.failed), .success(try await page(["c"]))]
        await model.start()
        XCTAssertEqual(model.state, .done)
        await model.loadMore()
        XCTAssertTrue(model.moreFailed)
        XCTAssertEqual(model.hits.map(\.id), ["a", "b"], "a failed page took the list away")
        await model.loadMore()
        XCTAssertFalse(model.moreFailed)
        XCTAssertEqual(model.hits.map(\.id), ["a", "b", "c"])
        XCTAssertNil(model.next)
        await model.loadMore()
        XCTAssertEqual(server.asked, [nil, "2.0", "2.0"], "asked past the end")
    }

    func testAnErrorSaysSoAndTheNextTryShowsTheList() async throws {
        let server = Server(), model = server.model
        server.pages = [.failure(SiteSearchError.failed), .success(try await page(["a"]))]
        await model.start()
        XCTAssertEqual(model.state, .failed)
        await model.start()
        XCTAssertEqual(model.state, .done)
        XCTAssertEqual(model.hits.count, 1)
    }

    func testAnEmptyListIsNoErrorAndOnesOwnSaysThatItIsOff() async throws {
        for isOff in [false, true] {
            let server = Server(), model = server.model
            server.isOff = isOff
            server.pages = [.success(PersonPosts.Page())]
            await model.start()
            XCTAssertEqual(model.state, isOff ? .off : .done)
            XCTAssertTrue(model.hits.isEmpty)
        }
    }

    // MARK: The switch

    func testTheSwitchWritesShow() async {
        var content: [String: Any] = [:]
        let setting = AccountSwitch(key: AccountSwitch.Entry.personPosts.key, load: { content }, save: { content = $0 })
        await setting.refresh()
        XCTAssertEqual(setting.isOn, true, "on until somebody turns it off")
        await setting.set(false)
        XCTAssertEqual(content as NSDictionary, ["show": false])
    }
}
