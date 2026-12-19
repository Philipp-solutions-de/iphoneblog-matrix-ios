@testable import iphoneblog
import IBChatKit
import XCTest

/// A comment deleted on this phone leaves the article's comments at once, while the bot's thread
/// file still holds it for up to a minute (ios#476: it showed again under the article after
/// going back from the discussion). The UI tests read a fixed fixture file, so the lag is
/// pinned here.
@MainActor
final class DeletedCommentsTests: XCTestCase {
    private func page(_ ids: [String], count: Int? = nil) throws -> GuestAPI.ThreadPage {
        let replies = ids.enumerated().map { index, id in
            #"{"event_id":"\#(id)","ts":\#(1_766_000_000_000 + index),"sender_name":"Anna","body":"Kommentar \#(id)"}"#
        }
        let json = #"{"root":{"root_event_id":"$root","title":"Artikel","published_ts":1766000000000,"reply_count":\#(count ?? ids.count)},"replies":[\#(replies.joined(separator: ","))],"next":null}"#
        return try GuestAPI.decoder.decode(GuestAPI.ThreadPage.self, from: Data(json.utf8))
    }

    private func store() -> DiscussionStore { DiscussionStore(base: URL(string: "https://example.invalid/api")!) }

    func testADeletedCommentIsHiddenWhileTheFileStillHoldsIt() throws {
        let store = store(), now = Date()
        let lagging = try page(["$a", "$b", "$c"])
        store.noteDeleted("$b", now: now)
        XCTAssertEqual(store.replies(lagging, root: "$root", now: now).map(\.eventId), ["$a", "$c"])
        XCTAssertEqual(store.hiddenCount(lagging, now: now), 1)
    }

    func testOnceTheFileCaughtUpNothingElseIsHidden() throws {
        let store = store(), now = Date()
        store.noteDeleted("$b", now: now)
        let fresh = try page(["$a", "$c"])
        XCTAssertEqual(store.replies(fresh, root: "$root", now: now.addingTimeInterval(60)).map(\.eventId), ["$a", "$c"])
        XCTAssertEqual(store.hiddenCount(fresh, now: now.addingTimeInterval(60)), 0)
    }

    /// After `deletedFor` the file is the truth again: whatever it holds shows.
    func testTheMarkExpires() throws {
        let store = store(), now = Date()
        store.noteDeleted("$b", now: now)
        let later = now.addingTimeInterval(DiscussionStore.deletedFor + 1)
        XCTAssertEqual(store.replies(try page(["$a", "$b"]), root: "$root", now: later).map(\.eventId), ["$a", "$b"])
    }

    /// ChatKit's delete reaches the store and tells the comments list to read again.
    func testChatKitsDeleteHidesTheCommentAndAsksForAReload() throws {
        let store = store()
        let reload = expectation(forNotification: DiscussionStore.changed, object: store)
        NotificationCenter.default.post(name: ChatKitEvents.messageDeleted, object: nil, userInfo: ["eventID": "$b"])
        wait(for: [reload], timeout: 2)
        XCTAssertEqual(store.replies(try page(["$a", "$b"]), root: "$root").map(\.eventId), ["$a"])
    }
}
