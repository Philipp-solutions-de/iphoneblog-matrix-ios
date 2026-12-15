@testable import iphoneblog
import XCTest

/// The read-articles list (ios#414): the format the web chat shares (chat-web#125), what counts
/// as read, where `read_up_to_ts` and the scroll receipt go, and which IDs leave the list.
final class ArticleReadsTests: XCTestCase {
    private typealias Rules = ArticleReads
    private let since: Int64 = 1_000

    private func article(_ id: String, ts: Int64, published: Int64? = nil, link: String? = nil) -> ArticleReads.Article {
        ArticleReads.Article(id: id, ts: ts, published: published, key: link.flatMap(URL.init(string:)).map(DiscussionStore.key(for:)))
    }

    private var stored: ArticleReads.Stored { ArticleReads.Stored(since: since, readUpTo: nil, ids: []) }

    // MARK: Format

    func testParseReadsAllThreeKeysAndIDsOnceInOrder() {
        let parsed = Rules.parse(["since": 1_765_790_000_000, "read_up_to_ts": 1_765_800_000_000,
                                  "event_ids": ["$b", "$a", "$b", 7, "kein", "$c"]])
        XCTAssertEqual(parsed.since, 1_765_790_000_000)
        XCTAssertEqual(parsed.readUpTo, 1_765_800_000_000)
        XCTAssertEqual(parsed.ids, ["$b", "$a", "$c"])
    }

    func testParseOfNothingIsEmpty() {
        XCTAssertEqual(Rules.parse(nil), ArticleReads.Stored(since: nil, readUpTo: nil, ids: []))
        XCTAssertEqual(Rules.parse(["event_ids": "$a"]).ids, [])
    }

    func testContentKeepsOtherKeys() throws {
        let content = Rules.content(["web": "x", "event_ids": ["$old"]], ArticleReads.Stored(since: 5, readUpTo: 9, ids: ["$new"]))
        XCTAssertEqual(content["web"] as? String, "x")
        XCTAssertEqual((content["since"] as? NSNumber)?.int64Value, 5)
        XCTAssertEqual((content["read_up_to_ts"] as? NSNumber)?.int64Value, 9)
        XCTAssertEqual(content["event_ids"] as? [String], ["$new"])
        // It is valid JSON, as the server stores it, and reads back the same.
        let data = try JSONSerialization.data(withJSONObject: content)
        XCTAssertEqual(Rules.parse(try JSONSerialization.jsonObject(with: data) as? [String: Any]),
                       ArticleReads.Stored(since: 5, readUpTo: 9, ids: ["$new"]))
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
        XCTAssertTrue(Rules.isRead(article("$old", ts: 999), stored, read: []))
        // An old article whose event was made later (its discussion opened only now) is old.
        XCTAssertTrue(Rules.isRead(article("$late", ts: 5_000, published: 10), stored, read: []))
        XCTAssertFalse(Rules.isRead(article("$new", ts: 1_000), stored, read: []))
        XCTAssertTrue(Rules.isRead(article("$new", ts: 1_000), stored, read: ["$new"]))
    }

    func testEverythingUpToReadUpToIsRead() {
        let moved = ArticleReads.Stored(since: since, readUpTo: 3_000, ids: [])
        XCTAssertTrue(Rules.isRead(article("$c", ts: 3_000), moved, read: []))
        XCTAssertFalse(Rules.isRead(article("$d", ts: 4_000), moved, read: []))
    }

    /// Nothing counted before the account's first look: no `since`, nothing unread.
    func testWithoutSinceNothingIsUnread() {
        XCTAssertTrue(Rules.isRead(article("$a", ts: 5_000), ArticleReads.Stored(since: nil, readUpTo: nil, ids: []), read: []))
    }

    // MARK: Where read_up_to_ts and the receipt go

    /// Newest first: d c b a, all after read_up_to_ts.
    private var window: [ArticleReads.Article] {
        [article("$d", ts: 4_000), article("$c", ts: 3_000), article("$b", ts: 2_000), article("$a", ts: 1_500)]
    }

    func testTheNewestArticleBelowWhichAllAreRead() {
        XCTAssertEqual(Rules.allReadUpTo(newestFirst: window, stored, read: ["$a", "$b", "$d"])?.id, "$b")
        XCTAssertEqual(Rules.allReadUpTo(newestFirst: window, stored, read: ["$a", "$b", "$c", "$d"])?.id, "$d")
    }

    /// Opening the newest article (d) moves the receipt there, but a and c keep their dots.
    func testOpeningOutOfOrderLeavesOlderUnread() {
        XCTAssertNil(Rules.allReadUpTo(newestFirst: window, stored, read: ["$d"]))
        XCTAssertEqual(window.filter { !Rules.isRead($0, stored, read: ["$d", "$b"]) }.map(\.id), ["$c", "$a"])
    }

    func testNothingWhileTheOldestIsUnread() {
        XCTAssertNil(Rules.allReadUpTo(newestFirst: window, stored, read: ["$b", "$c", "$d"]))
        XCTAssertNil(Rules.allReadUpTo(newestFirst: [], stored, read: []))
    }

    func testArticlesFromBeforeSinceDoNotHoldItBack() {
        let mixed = [article("$new", ts: 3_000), article("$old", ts: 900)]
        XCTAssertEqual(Rules.allReadUpTo(newestFirst: mixed, stored, read: [])?.id, "$old")
        XCTAssertEqual(Rules.allReadUpTo(newestFirst: mixed, stored, read: ["$new"])?.id, "$new")
    }

    // MARK: Pruning

    func testIDsAtOrBelowTheBoundaryLeaveTheList() {
        XCTAssertEqual(Rules.pruned(["$d", "$a", "$b"], newestFirst: window, target: "$b"), ["$d"])
        XCTAssertEqual(Rules.pruned(["$d", "$c"], newestFirst: window, target: "$d"), [])
    }

    func testIDsTheWindowDoesNotHoldLeave() {
        // Older than read_up_to_ts already, or no article at all.
        XCTAssertEqual(Rules.pruned(["$gone", "$d"], newestFirst: window, target: nil), ["$d"])
    }

    func testPathIsTheBlogRoomsAccountData() {
        XCTAssertEqual(Rules.path(userID: "@leser:localhost", roomID: "!blog:localhost"),
                       "/_matrix/client/v3/user/@leser:localhost/rooms/!blog:localhost/account_data/de.iphoneblog.read_articles")
    }
}
