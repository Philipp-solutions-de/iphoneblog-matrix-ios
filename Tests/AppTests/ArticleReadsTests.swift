import XCTest
@testable import iphoneblog

/// The read-articles list (ios#414): the format the web chat shares (chat-web#125,
/// `{"up_to": <event ID>, "read": [<event IDs>]}`), where `up_to` moves, which IDs leave `read`,
/// and where the Blog room's receipt goes.
final class ArticleReadsTests: XCTestCase {
    private typealias Rules = ArticleReads

    private func article(_ id: String, ts: Int64, link: String? = nil, quiet: Bool = false) -> ArticleReads.Article {
        ArticleReads.Article(id: id, ts: ts, key: link.flatMap(URL.init(string:)).map(DiscussionStore.key(for:)), quiet: quiet)
    }

    // MARK: Format

    func testFormatRoundTrips() throws {
        let stored = ArticleReads.Stored(upTo: "$up", read: ["$b", "$a"])
        let data = try JSONSerialization.data(withJSONObject: Rules.content(nil, stored))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["up_to"] as? String, "$up")
        XCTAssertEqual(json["read"] as? [String], ["$b", "$a"])
        XCTAssertEqual(Set(json.keys), ["up_to", "read"])
        XCTAssertEqual(Rules.parse(json), stored)
    }

    func testParseTakesEachIDOnceInOrderAndDropsJunk() {
        let parsed = Rules.parse(["up_to": "$up", "read": ["$b", "$a", "$b", 7, "kein", "$c"]])
        XCTAssertEqual(parsed, ArticleReads.Stored(upTo: "$up", read: ["$b", "$a", "$c"]))
        XCTAssertNil(Rules.parse(["up_to": "kein"]).upTo)
    }

    func testParseOfNothingIsEmpty() {
        XCTAssertEqual(Rules.parse(nil), ArticleReads.Stored(upTo: nil, read: []))
        XCTAssertEqual(Rules.parse(["read": "$a"]).read, [])
    }

    func testContentKeepsOtherKeys() {
        let content = Rules.content(["web": "x", "read": ["$old"]], ArticleReads.Stored(upTo: "$up", read: ["$new"]))
        XCTAssertEqual(content["web"] as? String, "x")
        XCTAssertEqual(content["up_to"] as? String, "$up")
        XCTAssertEqual(content["read"] as? [String], ["$new"])
    }

    // MARK: Which events are articles

    func testOnlyMainTimelineArticlesCount() {
        let root: [String: Any] = ["event_id": "$a", "origin_server_ts": 2_000,
                                   "content": ["body": "x", "de.iphoneblog.article": ["link": "https://www.iphoneblog.de/2026/12/15/Artikel/"]]]
        let found = Rules.article(root)
        XCTAssertEqual(found?.id, "$a")
        XCTAssertEqual(found?.ts, 2_000)
        XCTAssertEqual(found?.key, "/2026/12/15/artikel/")
        let reply: [String: Any] = ["event_id": "$r", "origin_server_ts": 2_000,
                                    "content": ["body": "x", "m.relates_to": ["rel_type": "m.thread", "event_id": "$a"]]]
        XCTAssertNil(Rules.article(reply))
        let edit: [String: Any] = ["event_id": "$e", "origin_server_ts": 2_000,
                                   "content": ["de.iphoneblog.article": [:], "m.relates_to": ["rel_type": "m.replace", "event_id": "$a"]]]
        XCTAssertNil(Rules.article(edit))
        XCTAssertNil(Rules.article(["event_id": "$m", "origin_server_ts": 2_000, "content": ["body": "Hallo"]]))
    }

    // MARK: Where up_to goes

    /// Newest first: d c b a, all after `up_to`.
    private var window: [ArticleReads.Article] {
        [article("$d", ts: 4_000), article("$c", ts: 3_000), article("$b", ts: 2_000), article("$a", ts: 1_500)]
    }

    func testUpToGoesOnTheNewestArticleBelowWhichAllAreRead() {
        XCTAssertEqual(Rules.newUpTo(newestFirst: window, read: ["$a", "$b", "$d"])?.id, "$b")
        XCTAssertEqual(Rules.newUpTo(newestFirst: window, read: ["$a", "$b", "$c", "$d"])?.id, "$d")
    }

    func testUpToStaysWhileTheOldestIsUnread() {
        XCTAssertNil(Rules.newUpTo(newestFirst: window, read: ["$b", "$c", "$d"]))
        XCTAssertNil(Rules.newUpTo(newestFirst: [], read: []))
    }

    // MARK: Quiet posts (hub#166), the same cases as chat-web's test/articlereads.test.ts

    private func isQuiet(_ json: String) throws -> Bool {
        Rules.isQuiet(try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]))
    }

    func testQuietIsOnlyAPostThatMentionsAndNotTheRoom() throws {
        XCTAssertTrue(try isQuiet(#"{"m.mentions": {}}"#))
        XCTAssertTrue(try isQuiet(#"{"m.mentions": {"user_ids": ["@a:localhost"]}}"#))
        XCTAssertTrue(try isQuiet(#"{"m.mentions": {"room": "true"}}"#))
        XCTAssertTrue(try isQuiet(#"{"m.mentions": {"room": 1}}"#))
        XCTAssertFalse(try isQuiet(#"{"m.mentions": {"room": true}}"#))
        // No field, or junk: counted as announced, as before the rule.
        for json in ["{}", #"{"m.mentions": null}"#, #"{"m.mentions": 1}"#, #"{"m.mentions": []}"#] {
            XCTAssertFalse(try isQuiet(json), json)
        }
    }

    func testTheEventSaysWhetherItIsQuiet() {
        func event(_ content: [String: Any]) -> [String: Any] {
            ["event_id": "$a", "origin_server_ts": 2_000,
             "content": content.merging(["de.iphoneblog.article": ["title": "x"]]) { a, _ in a }]
        }
        XCTAssertEqual(Rules.article(event(["m.mentions": [String: Any]()]))?.quiet, true)
        XCTAssertEqual(Rules.article(event(["m.mentions": ["room": true]]))?.quiet, false)
        XCTAssertEqual(Rules.article(event([:]))?.quiet, false)
    }

    func testAPostWithoutTheFieldStaysAsItWas() {
        let window = [article("$a", ts: 3_000)]
        XCTAssertEqual(Rules.unread(window, read: []).map(\.id), ["$a"])
        XCTAssertNil(Rules.newUpTo(newestFirst: window, read: []))
    }

    func testAQuietPostBetweenTwoUnreadOnes() {
        let window = [article("$c", ts: 4_000), article("$q", ts: 3_000, quiet: true), article("$a", ts: 2_000)]
        XCTAssertEqual(Rules.unread(window, read: []).map(\.id), ["$c", "$a"], "the quiet one is not unread, both others are")
        XCTAssertNil(Rules.newUpTo(newestFirst: window, read: []), "up_to waits for the older one")
        XCTAssertEqual(Rules.newUpTo(newestFirst: window, read: ["$a"])?.id, "$q")
        XCTAssertEqual(Rules.pruned(["$a"], newestFirst: window, target: "$q"), [])
        XCTAssertEqual(Rules.unread(window, read: ["$a"]).map(\.id), ["$c"])
    }

    func testAQuietPostAsTheNewest() {
        let window = [article("$q", ts: 3_000, quiet: true), article("$a", ts: 2_000)]
        XCTAssertEqual(Rules.unread(window, read: []).map(\.id), ["$a"])
        XCTAssertNil(Rules.newUpTo(newestFirst: window, read: []))
        XCTAssertEqual(Rules.newUpTo(newestFirst: window, read: ["$a"])?.id, "$q")
    }

    /// As accounts have it today: `up_to` stands right before quiet posts, one of them opened.
    func testUpToMovesPastQuietPosts() {
        let window = [article("$q3", ts: 5_000, quiet: true), article("$a", ts: 4_000),
                      article("$q2", ts: 3_000, quiet: true), article("$q1", ts: 2_000, quiet: true)]
        XCTAssertEqual(Rules.newUpTo(newestFirst: window, read: ["$q2"])?.id, "$q2")
        XCTAssertEqual(Rules.pruned(["$q2"], newestFirst: window, target: "$q2"), [])
        XCTAssertEqual(Rules.unread(window, read: ["$q2"]).map(\.id), ["$a"])
    }

    /// The first count puts `up_to` on the newest article, a quiet one too: nothing is unread, and
    /// the next announced article is new.
    func testAfterAFirstCountOnAQuietPostTheNextArticleIsNew() {
        XCTAssertEqual(Rules.unread([], read: []), [])
        XCTAssertEqual(Rules.unread([article("$next", ts: 4_000)], read: []).map(\.id), ["$next"])
        XCTAssertNil(Rules.newUpTo(newestFirst: [article("$next", ts: 4_000)], read: []))
    }

    // MARK: Pruning

    func testIDsAtOrBeforeUpToLeaveRead() {
        XCTAssertEqual(Rules.pruned(["$d", "$a", "$b"], newestFirst: window, target: "$b"), ["$d"])
        XCTAssertEqual(Rules.pruned(["$d", "$c"], newestFirst: window, target: "$d"), [])
    }

    func testIDsTheWindowDoesNotHoldLeave() {
        // At or before `up_to` already, or no article at all.
        XCTAssertEqual(Rules.pruned(["$gone", "$d"], newestFirst: window, target: nil), ["$d"])
    }

    // MARK: The receipt

    private var times: [String: Int64] { ["$a": 1_500, "$b": 2_000, "$c": 3_000, "$d": 4_000] }

    /// The newest card read gets the receipt, though older ones are unread: they stay so,
    /// the receipt clears their notifications (Thorsten, 2026-12-15).
    func testReceiptGoesOnTheNewestArticleRead() {
        XCTAssertEqual(Rules.receiptTarget(read: ["$b", "$d"], times: times, current: 1_500), "$d")
        XCTAssertNil(Rules.newUpTo(newestFirst: window, read: ["$d"]), "a, b, c stay unread")
    }

    func testReceiptNeverMovesBack() {
        XCTAssertNil(Rules.receiptTarget(read: ["$b"], times: times, current: 3_000))
        XCTAssertNil(Rules.receiptTarget(read: ["$c"], times: times, current: 3_000))
        XCTAssertEqual(Rules.receiptTarget(read: ["$c"], times: times, current: nil), "$c")
        XCTAssertNil(Rules.receiptTarget(read: ["$unknown"], times: times, current: nil))
    }

    func testPathIsTheBlogRoomsAccountData() {
        XCTAssertEqual(Rules.path(userID: "@leser:localhost", roomID: "!blog:localhost"),
                       "/_matrix/client/v3/user/%40leser%3Alocalhost/rooms/%21blog%3Alocalhost/account_data/de.iphoneblog.read_articles")
    }
}
