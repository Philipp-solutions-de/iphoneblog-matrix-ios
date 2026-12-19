import MatrixRustSDK
import XCTest
@testable import iphoneblog

/// "Konto löschen", option B: a message the bot erased reads "Account wurde gelöscht", a deleted
/// account reads "Gelöschtes Konto", a thread shows its erased replies at their time, and the
/// public thread file's deleted replies decode.
final class DeletedAccountsTests: XCTestCase {

    // MARK: Reason and names

    func testOnlyTheExactReasonMarksAnErasedMessage() {
        XCTAssertTrue(DeletedAccounts.isPlaceholder(reason: "Account wurde gelöscht"))
        XCTAssertFalse(DeletedAccounts.isPlaceholder(reason: "Account wurde gelöscht "))
        XCTAssertFalse(DeletedAccounts.isPlaceholder(reason: "account wurde gelöscht"))
        XCTAssertFalse(DeletedAccounts.isPlaceholder(reason: nil))
    }

    func testADeletedAccountShowsTheAnonymousName() {
        let deleted: Set<String> = ["@gone:iphoneblog.de"]
        XCTAssertEqual(DeletedAccounts.name(for: "@gone:iphoneblog.de", given: "Old Name", deleted: deleted), "Gelöschtes Konto")
        XCTAssertEqual(DeletedAccounts.name(for: "@gone:iphoneblog.de", given: nil, deleted: deleted), "Gelöschtes Konto")
        XCTAssertEqual(DeletedAccounts.name(for: "@here:iphoneblog.de", given: "Anna", deleted: deleted), "Anna")
        XCTAssertNil(DeletedAccounts.name(for: "@here:iphoneblog.de", given: nil, deleted: deleted))
    }

    /// Thorsten, 2026-12-06: never the ID of a deleted account, also when the SDK has no name
    /// (the bot redacts the old member events) and would fall back to it.
    func testADeletedAccountNeverShowsItsID() {
        let gone = "@gone:iphoneblog.de"
        let deleted: Set<String> = [gone]
        for given in [nil, "", "Old Name", gone, "gone"] as [String?] {
            let shown = DeletedAccounts.shownName(gone, given: given, deleted: deleted)
            XCTAssertEqual(shown, "Gelöschtes Konto")
            XCTAssertFalse(shown.contains("gone"))
        }
        XCTAssertEqual(DeletedAccounts.shownName("@anna:iphoneblog.de", given: "Anna", deleted: deleted), "Anna")
        XCTAssertEqual(DeletedAccounts.shownName("@anna:iphoneblog.de", given: nil, deleted: deleted), "@anna")

        // The app-wide list, as the store sets it, serves every fallback without a list at hand.
        let before = DeletedAccounts.all
        defer { DeletedAccounts.all = before }
        DeletedAccounts.all = deleted
        XCTAssertTrue(DeletedAccounts.isDeleted(gone))
        XCTAssertEqual(DeletedAccounts.shownName(gone, given: nil), "Gelöschtes Konto")
    }

    func testTheAccountsStateEvent() {
        let data = Data(#"{"accounts": ["@a:iphoneblog.de", "@b:iphoneblog.de", 5, "nobody"]}"#.utf8)
        XCTAssertEqual(DeletedAccounts.accounts(fromState: data), ["@a:iphoneblog.de", "@b:iphoneblog.de"])
        XCTAssertEqual(DeletedAccounts.accounts(fromState: Data("{}".utf8)), [])
        XCTAssertEqual(DeletedAccounts.accounts(fromState: Data("not json".utf8)), [])
    }

    func testTheStatePathEncodesRoomAndRoot() {
        XCTAssertEqual(DeletedAccountsStore.statePath(room: "!r:iphoneblog.de", key: ""),
                       "/_matrix/client/v3/rooms/!r%3Aiphoneblog.de/state/de.iphoneblog.deleted/")
        XCTAssertEqual(DeletedAccountsStore.statePath(room: "!r:iphoneblog.de", key: "$abc/def"),
                       "/_matrix/client/v3/rooms/!r%3Aiphoneblog.de/state/de.iphoneblog.deleted/%24abc%2Fdef")
    }

    // MARK: Tombstones

    func testTheThreadStateEvent() {
        let data = Data(#"{"replies": [{"event_id": "$2", "ts": 2000}, {"event_id": "$1", "ts": 1000}, {"event_id": "$x"}, {"ts": 5}]}"#.utf8)
        XCTAssertEqual(DeletedAccounts.tombstones(fromState: data), [stone("$1", 1), stone("$2", 2)])
    }





    // MARK: Public thread file

    func testADeletedReplyDecodes() throws {
        let json = Data(#"""
        {"root": {"root_event_id": "$r", "title": "T", "link": null, "image_url": null, "teaser": null,
                  "published_ts": 1, "reply_count": 2, "latest_reply_ts": 3, "last_repliers": []},
         "replies": [
          {"event_id": "$a", "ts": 1, "sender_name": "Anna", "msgtype": "m.text", "body": "Hallo"},
          {"event_id": "$gone", "ts": 2, "deleted": true},
          {"event_id": "$b", "ts": 3, "sender_name": "Gelöschtes Konto", "msgtype": "m.text", "body": "bleibt"}],
         "next": null}
        """#.utf8)
        let page = try GuestAPI.decoder.decode(GuestAPI.ThreadPage.self, from: json)
        XCTAssertEqual(page.replies.map(\.eventId), ["$a", "$gone", "$b"])
        XCTAssertEqual(page.replies.map(\.deleted), [false, true, false])
        XCTAssertEqual(page.replies[1].body, "Account wurde gelöscht")
        XCTAssertEqual(page.replies[1].senderName, "Gelöschtes Konto")
        XCTAssertEqual(page.replies[1].ts, 2)
        XCTAssertNil(page.replies[1].media)
    }

    // MARK: Helpers

    private func stone(_ id: String, _ seconds: TimeInterval) -> DeletedAccounts.Tombstone {
        DeletedAccounts.Tombstone(eventID: id, date: Date(timeIntervalSince1970: seconds))
    }

}

#if TWO
/// #two's views (behind the compiler flag TWO): the reason → content mapping and the tombstone
/// merge of OwnTimelineLayout. Tab "one" does the same in ChatKit (ChatDeletedAccounts).
extension DeletedAccountsTests {
    func testTheBotsReasonMakesTheDeletedAccountContent() {
        let redacted = MsgLikeKind.redacted
        XCTAssertEqual(OwnTimelineItem.content(redacted, redactionReason: "Account wurde gelöscht").0, .deletedAccount)
        XCTAssertEqual(OwnTimelineItem.content(redacted, redactionReason: nil).0, .deleted)
        XCTAssertEqual(OwnTimelineItem.content(redacted, redactionReason: "Spam").0, .deleted)
        XCTAssertEqual(OwnTimelineItem.content(redacted, redactionReason: "account wurde gelöscht").0, .deleted,
                       "only the exact reason, as the server checks it")
    }

    func testTombstonesGoBetweenTheRepliesByTime() {
        let items = [message("root", at: 10), message("a", at: 20), message("b", at: 40)]
        let merged = OwnTimelineLayout.merging(items, tombstones: [stone("$late", 50), stone("$mid", 30)])
        XCTAssertEqual(merged.map(\.id), ["root", "a", "tombstone|$mid", "b", "tombstone|$late"])
    }

    func testATombstoneIsLeftOutWhenItsEventShowsOrItsPageIsNotLoaded() {
        let items = [message("a", at: 20), message("b", at: 40)]
        let merged = OwnTimelineLayout.merging(items, tombstones: [stone("$b", 30), stone("$old", 5)])
        XCTAssertEqual(merged.map(\.id), ["a", "b"], "$b is in the timeline; $old is older than the oldest message loaded")
        XCTAssertEqual(OwnTimelineLayout.merging([], tombstones: [stone("$x", 1)]).map(\.id), [])
    }

    func testAReplyAtTheSameTimeStaysAbove() {
        let items = [message("root", at: 10), message("same", at: 20)]
        let merged = OwnTimelineLayout.merging(items, tombstones: [stone("$t", 20)])
        XCTAssertEqual(merged.map(\.id), ["root", "same", "tombstone|$t"])
    }

    func testTombstoneRowsStandAlone() {
        let items = OwnTimelineLayout.merging([message("root", at: 10), message("a", at: 30)],
                                              tombstones: [stone("$t", 20)])
        let rows = OwnTimelineLayout.rows(items)
        XCTAssertEqual(rows.map(\.id), ["root", "tombstone|$t", "a"])
        XCTAssertTrue(rows[2].startsGroup, "the root's writer, after a tombstone, shows the name again")
        XCTAssertNil(rows[1].item.message, "a tombstone is no message: no receipt, no menu")
    }

    private func message(_ id: String, at seconds: TimeInterval, sender: String = "@s:x") -> OwnTimelineItem {
        OwnTimelineItem(id: id, kind: .message(OwnMessage(
            eventID: "$" + id, transactionID: nil, senderID: sender, senderName: nil, isOwn: false,
            date: Date(timeIntervalSince1970: seconds), content: .text(body: id, html: nil, style: .normal),
            isEdited: false, reactions: [], sendState: .sent, threadRootEventID: nil, threadReplies: 0,
            inReplyToEventID: nil)))
    }
}
#endif
