import XCTest
@testable import iphoneblog

/// The read-articles list (ios#414): the format the web chat shares (chat-web#125,
/// `{"up_to": <event ID>, "read": [<event IDs>]}`), where `up_to` moves, which IDs leave `read`,
/// and where the Blog room's receipt goes.
final class ArticleReadsTests: XCTestCase {
    private typealias Rules = ArticleReads

    private func article(_ id: String, ts: Int64, link: String? = nil) -> ArticleReads.Article {
        ArticleReads.Article(id: id, ts: ts, key: link.flatMap(URL.init(string:)).map(DiscussionStore.key(for:)))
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

    /// The newest card read gets the receipt, though older ones are unread: their dots stay,
    /// the receipt clears their notifications (Thorsten, 2026-12-15).
    func testReceiptGoesOnTheNewestArticleRead() {
        XCTAssertEqual(Rules.receiptTarget(read: ["$b", "$d"], times: times, current: 1_500), "$d")
        XCTAssertNil(Rules.newUpTo(newestFirst: window, read: ["$d"]), "the dots of a, b, c stay")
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
