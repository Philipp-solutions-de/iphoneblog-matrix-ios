@testable import iphoneblog
import XCTest

/// The read-articles list and the Blog room's receipt (ios#414): the format the web chat shares
/// (chat-web#125), where the main receipt goes and which IDs leave the list.
final class ArticleReadsTests: XCTestCase {
    private typealias Rules = ArticleReads
    private let since: Int64 = 1_000

    private func article(_ id: String, ts: Int64, published: Int64? = nil, link: String? = nil) -> ArticleReads.Article {
        ArticleReads.Article(id: id, ts: ts, published: published, key: link.flatMap(URL.init(string:)).map(DiscussionStore.key(for:)))
    }

    // MARK: Format

    func testParseReadsSinceAndIDsOnceInOrder() {
        let stored = Rules.parse(["since": 1_765_790_000_000, "event_ids": ["$b", "$a", "$b", 7, "kein", "$c"]])
        XCTAssertEqual(stored.since, 1_765_790_000_000)
        XCTAssertEqual(stored.ids, ["$b", "$a", "$c"])
    }

    func testParseOfNothingIsEmpty() {
        XCTAssertEqual(Rules.parse(nil), ArticleReads.Stored(since: nil, ids: []))
        XCTAssertEqual(Rules.parse(["event_ids": "$a"]).ids, [])
    }

    func testContentKeepsOtherKeys() throws {
        let content = Rules.content(["web": "x", "event_ids": ["$old"]], since: 5, ids: ["$new"])
        XCTAssertEqual(content["web"] as? String, "x")
        XCTAssertEqual((content["since"] as? NSNumber)?.int64Value, 5)
        XCTAssertEqual(content["event_ids"] as? [String], ["$new"])
        // It is valid JSON, as the server stores it.
        let data = try JSONSerialization.data(withJSONObject: content)
        XCTAssertEqual(Rules.parse(try JSONSerialization.jsonObject(with: data) as? [String: Any]).ids, ["$new"])
    }

    // MARK: Which events are articles

    func testOnlyMainTimelineArticlesCount() {
        let root: [String: Any] = ["event_id": "$a", "origin_server_ts": 2_000,
                                   "content": ["body": "x", "de.iphoneblog.article": ["link": "https://www.iphoneblog.de/2026/12/15/Artikel/",
                                                                                      "published_ts": 1_500]]]
        let found = Rules.article(root)
        XCTAssertEqual(found?.id, "$a")
        XCTAssertEqual(found?.key, "/2026/12/15/artikel/")
        XCTAssertEqual(found?.published, 1_500)
        let reply: [String: Any] = ["event_id": "$r", "origin_server_ts": 2_000,
                                    "content": ["body": "x", "m.relates_to": ["rel_type": "m.thread", "event_id": "$a"]]]
        XCTAssertNil(Rules.article(reply))
        let edit: [String: Any] = ["event_id": "$e", "origin_server_ts": 2_000,
                                   "content": ["de.iphoneblog.article": [:], "m.relates_to": ["rel_type": "m.replace", "event_id": "$a"]]]
        XCTAssertNil(Rules.article(edit))
        XCTAssertNil(Rules.article(["event_id": "$m", "origin_server_ts": 2_000, "content": ["body": "Hallo"]]))
    }

    // MARK: Read or not

    func testArticlesBeforeTheFirstSignInStartRead() {
        XCTAssertTrue(Rules.isRead(article("$old", ts: 999), since: since, read: []))
        // An old article whose event was made later (its discussion opened only now) is old.
        XCTAssertTrue(Rules.isRead(article("$late", ts: 5_000, published: 10), since: since, read: []))
        XCTAssertFalse(Rules.isRead(article("$new", ts: 1_000), since: since, read: []))
        XCTAssertTrue(Rules.isRead(article("$new", ts: 1_000), since: since, read: ["$new"]))
    }

    // MARK: The receipt

    /// Newest first: d c b a, all after the receipt.
    private var window: [ArticleReads.Article] {
        [article("$d", ts: 4_000), article("$c", ts: 3_000), article("$b", ts: 2_000), article("$a", ts: 1_500)]
    }

    func testReceiptGoesOnTheNewestArticleBelowWhichAllAreRead() {
        XCTAssertEqual(Rules.receiptTarget(newestFirst: window, since: since, read: ["$a", "$b", "$d"]), "$b")
        XCTAssertEqual(Rules.receiptTarget(newestFirst: window, since: since, read: ["$a", "$b", "$c", "$d"]), "$d")
    }

    func testNoReceiptWhileTheOldestIsUnread() {
        XCTAssertNil(Rules.receiptTarget(newestFirst: window, since: since, read: ["$b", "$c", "$d"]))
        XCTAssertNil(Rules.receiptTarget(newestFirst: [], since: since, read: []))
    }

    func testArticlesFromBeforeSinceDoNotHoldTheReceiptBack() {
        let mixed = [article("$new", ts: 3_000), article("$old", ts: 900)]
        XCTAssertEqual(Rules.receiptTarget(newestFirst: mixed, since: since, read: []), "$old")
        XCTAssertEqual(Rules.receiptTarget(newestFirst: mixed, since: since, read: ["$new"]), "$new")
    }

    // MARK: Pruning

    func testIDsAtOrBelowTheReceiptLeaveTheList() {
        XCTAssertEqual(Rules.pruned(["$d", "$a", "$b"], newestFirst: window, target: "$b"), ["$d"])
        XCTAssertEqual(Rules.pruned(["$d", "$c"], newestFirst: window, target: "$d"), [])
    }

    func testIDsTheWindowDoesNotHoldLeave() {
        // Older than the receipt already, or no article at all.
        XCTAssertEqual(Rules.pruned(["$gone", "$d"], newestFirst: window, target: nil), ["$d"])
    }

    func testPathIsTheBlogRoomsAccountData() {
        XCTAssertEqual(Rules.path(userID: "@leser:localhost", roomID: "!blog:localhost"),
                       "/_matrix/client/v3/user/@leser:localhost/rooms/!blog:localhost/account_data/de.iphoneblog.read_articles")
    }
}
