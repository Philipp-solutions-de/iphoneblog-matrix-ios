@testable import IBChatKit
import XCTest

/// The book of thread replies ChatKit shows while they are sent (ChatPendingReplies): matched to
/// the send queue by transaction, never twice, failed and sent again, per thread.
final class ChatPendingRepliesTests: XCTestCase {
    private func reply(_ id: String, room: String = "!r", root: String = "$root", body: String = "Hallo") -> PendingReply {
        PendingReply(id: id, roomID: room, threadRootID: root, body: body, html: nil, createdAt: .now)
    }

    func testMatchesTheQueueByTransactionInOrder() {
        var book = PendingReplyBook()
        book.add(reply("a", body: "eins"))
        book.add(reply("b", body: "zwei"))
        book.add(reply("c", room: "!other"))
        book.noteLocal(roomID: "!r", transactionID: "t1")
        book.noteLocal(roomID: "!r", transactionID: "t2")
        book.noteLocal(roomID: "!r", transactionID: "t1") // a repeat changes nothing
        XCTAssertEqual(book.replies.map(\.transactionID), ["t1", "t2", nil])
        book.noteSent(transactionID: "t2", eventID: "$e2")
        XCTAssertEqual(book.replies[1].state, .sent(eventID: "$e2"))
        XCTAssertEqual(book.replies[0].state, .sending)
    }

    func testTheRealEventReplacesTheRowNeverBoth() {
        var book = PendingReplyBook()
        book.add(reply("a"))
        book.noteLocal(roomID: "!r", transactionID: "t1")
        // Sending: shown.
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: []).map(\.id), ["a"])
        // Sent, the timeline not there yet: still shown, as sent.
        book.noteSent(transactionID: "t1", eventID: "$e1")
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: ["$other"]).map(\.state), [.sent(eventID: "$e1")])
        // The timeline holds the event: the row goes in that same rebuild, and stays gone.
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: ["$e1"]), [])
        XCTAssertEqual(book.replies, [])
    }

    /// Deleted before the thread's timeline brought it: the redaction strips its thread relation,
    /// so the timeline never brings it; the book lets it go, and the reopened thread does not show
    /// the deleted text again (phlp, #bugs 2026-12-04).
    func testADeletedReplyLeavesTheBook() {
        var book = PendingReplyBook()
        book.add(reply("a", body: "Deine Mudda"))
        book.add(reply("b", body: "bleibt"))
        book.noteLocal(roomID: "!r", transactionID: "t1")
        book.noteLocal(roomID: "!r", transactionID: "t2")
        book.noteSent(transactionID: "t1", eventID: "$e1")
        book.noteSent(transactionID: "t2", eventID: "$e2")
        book.remove(eventID: "$e1")
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: []).map(\.body), ["bleibt"])
    }

    func testFailureAndRetry() {
        var book = PendingReplyBook()
        book.add(reply("a"))
        book.noteLocal(roomID: "!r", transactionID: "t1")
        book.noteFailed(transactionID: "t1")
        XCTAssertEqual(book.replies.first?.state, .failed)
        book.noteRetry(transactionID: "t1")
        XCTAssertEqual(book.replies.first?.state, .sending)
        book.remove(transactionID: "t1")
        XCTAssertTrue(book.replies.isEmpty)
    }

    func testEachThreadSeesOnlyItsReplies() {
        var book = PendingReplyBook()
        book.add(reply("a", root: "$one"))
        book.add(reply("b", root: "$two"))
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$one", timelineEventIDs: []).map(\.id), ["a"])
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$two", timelineEventIDs: []).map(\.id), ["b"])
    }

    func testSentRepliesOfAClosedThreadAreLetGo() {
        var book = PendingReplyBook()
        book.add(PendingReply(id: "old", roomID: "!r", threadRootID: "$root", body: "x", html: nil,
                              createdAt: .now.addingTimeInterval(-300), transactionID: "t1", state: .sent(eventID: "$e1")))
        book.add(reply("new"))
        book.forgetSent(before: .now.addingTimeInterval(-120))
        XCTAssertEqual(book.replies.map(\.id), ["new"])
    }
}
