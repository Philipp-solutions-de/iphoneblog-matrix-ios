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

    /// A quote-reply in a thread keeps the message it quotes while it sends (issue 430), so its
    /// row shows the quote before the event is back.
    func testAQuoteReplyKeepsItsQuoteWhileItSends() {
        var book = PendingReplyBook()
        book.add(PendingReply(id: "a", roomID: "!r", threadRootID: "$root", body: "Genau", html: nil, createdAt: .now,
                              quotedEventID: "$quoted"))
        book.add(reply("b"))
        book.noteLocal(roomID: "!r", transactionID: "t1")
        let open = book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: [])
        XCTAssertEqual(open.map(\.quotedEventID), ["$quoted", nil])
        XCTAssertEqual(open.first?.transactionID, "t1")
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

    /// The event came before the send queue named it: the thread holds your message with the
    /// reply's text, so the row goes at once instead of standing beside it (Alex O.'s recording).
    func testTheEventBeforeTheQueueSaysSoStillReplacesTheRow() {
        var book = PendingReplyBook()
        let sent = Date()
        book.add(PendingReply(id: "a", roomID: "!r", threadRootID: "$root", body: "Test", html: nil, createdAt: sent))
        let own = [PendingReplyBook.OwnMessage(eventID: "$e1", body: "Test", date: sent.addingTimeInterval(0.4))]
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: ["$e1"], ownMessages: own), [])
        XCTAssertEqual(book.replies, [])
    }

    func testAnOlderMessageWithTheSameTextIsNotTheReply() {
        var book = PendingReplyBook()
        let sent = Date()
        book.add(PendingReply(id: "a", roomID: "!r", threadRootID: "$root", body: "ok", html: nil, createdAt: sent))
        let older = [PendingReplyBook.OwnMessage(eventID: "$old", body: "ok", date: sent.addingTimeInterval(-60))]
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: ["$old"], ownMessages: older).map(\.id), ["a"])
    }

    func testTwoSameRepliesTakeOneEventEach() {
        var book = PendingReplyBook()
        let sent = Date()
        book.add(PendingReply(id: "a", roomID: "!r", threadRootID: "$root", body: "ja", html: nil, createdAt: sent))
        book.add(PendingReply(id: "b", roomID: "!r", threadRootID: "$root", body: "ja", html: nil, createdAt: sent.addingTimeInterval(1)))
        let one = [PendingReplyBook.OwnMessage(eventID: "$e1", body: "ja", date: sent.addingTimeInterval(0.5))]
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: ["$e1"], ownMessages: one).map(\.id), ["b"])
    }

    func testAMentionMatchesByItsPlainText() {
        var book = PendingReplyBook()
        let sent = Date()
        book.add(PendingReply(id: "a", roomID: "!r", threadRootID: "$root", body: "Hey [Anna](https://matrix.to/#/@anna:x) du",
                              html: nil, createdAt: sent))
        let own = [PendingReplyBook.OwnMessage(eventID: "$e1", body: "Hey Anna du", date: sent)]
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: ["$e1"], ownMessages: own), [])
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

    /// ios#342: while the SDK draws its own local echo of a reply, the reply gets no second row;
    /// it stays in the book until its event arrives.
    func testAReplyTheSDKEchoesIsNotDrawnTwice() {
        var book = PendingReplyBook()
        book.add(reply("a", body: "eins"))
        book.add(reply("b", body: "zwei"))
        book.noteLocal(roomID: "!r", transactionID: "t1")
        let open = book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: [])
        XCTAssertEqual(PendingReplyBook.drawn(open, echoedTransactions: ["t1"]).map(\.id), ["b"])
        XCTAssertEqual(PendingReplyBook.drawn(open, echoedTransactions: []).map(\.id), ["a", "b"])
        XCTAssertEqual(book.open(roomID: "!r", threadRootID: "$root", timelineEventIDs: []).map(\.id), ["a", "b"])
    }
}
