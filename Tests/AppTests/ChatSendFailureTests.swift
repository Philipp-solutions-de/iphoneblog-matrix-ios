@testable import IBChatKit
import XCTest

/// ios#530: which messages say "Senden fehlgeschlagen", and which count in a thread's number.
@MainActor
final class ChatSendFailureTests: XCTestCase {
    private func text(_ status: TimelineItemDeliveryStatus?, onServer: Bool = false) -> RoomTimelineItemType {
        let id = UUID().uuidString
        var item = TextRoomTimelineItem(id: .event(uniqueID: .init(id), eventOrTransactionID: onServer ? .eventID("$\(id)") : .transactionID(id)),
                                        timestamp: .now, isOutgoing: true, isEditable: true, canBeRepliedTo: true,
                                        sender: .init(id: "@me:example.org"), content: .init(body: "Hallo"))
        item.properties.deliveryStatus = status
        return .text(item)
    }

    func testOnlyARefusedMessageHasFailed() {
        XCTAssertTrue(ChatSendFailure.isRefused(.sendingFailed(.unknown(reason: "403"))))
        XCTAssertTrue(ChatSendFailure.isRefused(.sendingFailed(.unknown(reason: nil))))
        XCTAssertTrue(ChatSendFailure.isRefused(.sendingFailed(.verifiedUser(.changedIdentity(users: ["@a:example.org"])))))
        for status: TimelineItemDeliveryStatus? in [nil, .sending, .sent] { XCTAssertFalse(ChatSendFailure.isRefused(status)) }
    }

    func testARefusedReplyIsNotCounted() {
        let there = [text(nil, onServer: true), text(.sending), text(.sent, onServer: true)]
        XCTAssertEqual(ChatSendFailure.count(there), 3)
        XCTAssertEqual(ChatSendFailure.count(there + [text(.sendingFailed(.unknown(reason: "403")))]), 3)
        XCTAssertEqual(ChatSendFailure.count([text(.sendingFailed(.unknown(reason: nil)))]), 0)
    }

    /// Whatever the server says, the choice speaks with one of our own sentences.
    func testTheServersWordsNeverShow() {
        let refused = "Der Server hat die Nachricht nicht angenommen."
        let forbidden = "the server returned an error: [403 / M_FORBIDDEN] "
        let cases: [(String?, String)] = [
            (nil, refused), ("", refused), (forbidden + "fixture", refused), (forbidden + "This message has been rejected as probable spam", refused),
            ("the server returned an error: [500 / M_UNKNOWN] Internal server error", refused), ("<html><h1>502 Bad Gateway</h1></html>", refused),
            ("invalidMimeType(mimeType: \"x\")", refused), ("crossVerificationRequired", refused),
            (forbidden + "You don't have permission to post that to the room. user_level (0) < send_level (50)", "Du darfst in diesem Raum nicht schreiben."),
            (forbidden + "User @a:example.org not in room !b:example.org", "Du darfst in diesem Raum nicht schreiben."),
            ("the server returned an error: [413 / M_TOO_LARGE] event too large", "Die Nachricht ist zu groß."),
            ("<html><h1>413 Request Entity Too Large</h1></html>", "Die Nachricht ist zu groß."),
            ("the server returned an error: [429 / M_LIMIT_EXCEEDED] Too Many Requests",
             "Das waren zu viele Nachrichten in kurzer Zeit. Versuch es gleich noch einmal."),
            ("missingMediaContent", "Die Datei ist auf diesem Gerät nicht mehr da. Wähl sie bitte neu aus."),
        ]
        for (reason, words) in cases { XCTAssertEqual(ChatSendFailure.explain(reason), words, reason ?? "no reason") }
    }

    /// Only the edit or the reaction was refused: the reply itself is on the server.
    func testAReplyWithARefusedEditStillCounts() {
        XCTAssertEqual(ChatSendFailure.count([text(.sendingFailed(.unknown(reason: "403")), onServer: true)]), 1)
    }
}
