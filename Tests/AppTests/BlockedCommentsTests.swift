@testable import iphoneblog
import XCTest

/// Comments of people this account blocked leave the lists drawn from the public files (ios#490,
/// App Review 1.2). The export names a reply's writer only as SHA-256(thread root + "\n" + user
/// ID), first 16 hex characters (decision, 2026-12-19); the app hashes its ignore list the same way.
@MainActor
final class BlockedCommentsTests: XCTestCase {
    private let mia = "@mia:iphoneblog.de"
    private let rudi = "@rudi:iphoneblog.de"

    /// `replies`: (event ID, sender hash or nil).
    private func page(root: String = "$root1", _ replies: [(String, String?)]) throws -> GuestAPI.ThreadPage {
        let items = replies.enumerated().map { index, reply in
            let hash = reply.1.map { #","sender_hash":"\#($0)""# } ?? ""
            return #"{"event_id":"\#(reply.0)","ts":\#(1_766_000_000_000 + index),"sender_name":"Anna","body":"Kommentar"\#(hash)}"#
        }
        let json = #"{"root":{"root_event_id":"\#(root)","title":"Artikel","published_ts":1766000000000,"reply_count":\#(replies.count)},"replies":[\#(items.joined(separator: ","))],"next":null}"#
        return try GuestAPI.decoder.decode(GuestAPI.ThreadPage.self, from: Data(json.utf8))
    }

    private func store() -> DiscussionStore { DiscussionStore(base: URL(string: "https://example.invalid/api")!) }

    private func hash(_ user: String, root: String = "$root1") -> String {
        DiscussionStore.senderHash(root: root, userID: user)
    }

    func testTheHashIsTheExportsFormula() {
        // Python: hashlib.sha256(b"$root1\n@mia:iphoneblog.de").hexdigest()[:16]
        XCTAssertEqual(hash(mia), "37deb64f71a54115")
        XCTAssertNotEqual(hash(mia), hash(mia, root: "$root2"), "another article, another hash")
        XCTAssertNotEqual(hash(mia), hash(rudi))
    }

    func testABlockedPersonsCommentIsHidden() throws {
        let store = store()
        let file = try page([("$a", hash(mia)), ("$b", hash(rudi)), ("$c", hash(mia))])
        store.setBlocked([mia])
        XCTAssertEqual(store.replies(file).map(\.eventId), ["$b"])
        XCTAssertEqual(store.hiddenCount(file), 2, "the count beside the list leaves them out too")
    }

    func testOthersStayShown() throws {
        let store = store()
        let file = try page([("$a", hash(mia)), ("$b", hash(rudi))])
        store.setBlocked(["@someone:iphoneblog.de"])
        XCTAssertEqual(store.replies(file).map(\.eventId), ["$a", "$b"])
        store.setBlocked([])
        XCTAssertEqual(store.replies(file).map(\.eventId), ["$a", "$b"])
    }

    func testAFileWithoutHashesHidesNothing() throws {
        let store = store()
        let file = try page([("$a", nil), ("$b", nil)])
        store.setBlocked([mia, rudi])
        XCTAssertEqual(store.replies(file).map(\.eventId), ["$a", "$b"])
        XCTAssertNil(file.replies.first?.senderHash)
    }

    func testAHashFromAnotherArticleDoesNotMatch() throws {
        let store = store()
        // Mia's hash of another thread, in this thread's file: not hers here.
        let file = try page([("$a", hash(mia, root: "$root2"))])
        store.setBlocked([mia])
        XCTAssertEqual(store.replies(file).map(\.eventId), ["$a"])
    }

    func testBlockingAnnouncesAChange() {
        let store = store()
        let changed = expectation(forNotification: DiscussionStore.changed, object: store)
        store.setBlocked([mia])
        wait(for: [changed], timeout: 1)
    }
}
