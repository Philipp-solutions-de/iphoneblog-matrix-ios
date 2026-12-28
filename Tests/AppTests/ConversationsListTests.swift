#if DIRECT_MESSAGES
import IBChatKit
import XCTest
@testable import iphoneblog

/// The rows of "Direkt" (hub#234).
@MainActor
final class ConversationsListTests: XCTestCase {
    private func room(_ id: String, at ms: UInt64, line: String, by sender: String) -> RoomSummary {
        var room = RoomSummary(id: id, name: id, isDirect: true)
        room.lastActivity = ms
        room.lastLine = line
        room.lastSenderID = sender
        return room
    }

    private func entries(unread: [String: Int] = [:], marked: Set<String> = []) -> [ConversationEntry] {
        ConversationEntry.all(
            partners: ["!a": .init(id: "@rico:x", name: "Rico"), "!b": .init(id: "@hanna:x", name: "Hanna"), "!c": .init(id: "@jo:x", name: "Jo")],
            rooms: [room("!a", at: 1000, line: "Hallo", by: "@rico:x"), room("!b", at: 3000, line: "Bis dann", by: "@me:x"),
                    room("!other", at: 9000, line: "x", by: "@rico:x")],
            conversations: [.init(roomID: "!c", with: "@jo:x", openedTS: 500, writable: true)],
            waiting: [.init(id: "s1", to: "@kim:x", text: "Hi", sentTS: 2000, lapsesTS: 9000)],
            names: { _ in "Kim" }, me: "@me:x", marked: marked, unread: { unread[$0] ?? 0 })
    }

    /// The newest message first, a waiting request at its own time; other rooms are not listed.
    func testNewestFirst() {
        let rows = entries()
        XCTAssertEqual(rows.map(\.name), ["Hanna", "Kim", "Rico", "Jo"])
        XCTAssertEqual(rows.map(\.line), ["Du: Bis dann", "Anfrage wartet", "Hallo", ""])
        XCTAssertEqual(rows.map(\.kind), [.conversation, .waiting, .conversation, .conversation])
    }

    /// The number repeats the row in "Für dich"; a mark set by hand is only a dot.
    func testNumbersAndMarks() {
        let rows = entries(unread: ["!a": 2], marked: ["!b"])
        XCTAssertEqual(rows.first { $0.id == "!a" }?.unread, 2)
        XCTAssertEqual(rows.first { $0.id == "!b" }?.unread, 0)
        XCTAssertEqual(rows.first { $0.id == "!b" }?.isMarked, true)
    }

    func testSpokenTexts() {
        XCTAssertEqual(DirectMessagesTexts.unread(1), "1 ungelesene Nachricht")
        XCTAssertEqual(DirectMessagesTexts.unread(3), "3 ungelesene Nachrichten")
        XCTAssertEqual(DirectMessagesTexts.asking(["Rico"]), "Rico möchte dir schreiben")
        XCTAssertEqual(DirectMessagesTexts.asking(["Rico", "Jo"]), "2 Mitglieder möchten dir schreiben")
    }

    /// The tile "Direkt" and the Foyer's row.
    func testDirektIsSpoken() {
        XCTAssertEqual(DirectMessagesTexts.spoken(.none), "Direkt")
        XCTAssertEqual(DirectMessagesTexts.spoken(.dot), "Direkt, neu")
        XCTAssertEqual(DirectMessagesTexts.spoken(.mentions(1, others: true)), "Direkt, 1 ungelesene Nachricht")
        XCTAssertEqual(DirectMessagesTexts.spoken(.mentions(4, others: true)), "Direkt, 4 ungelesene Nachrichten")
    }

    /// Only the server's own line of the yes stands in the middle.
    func testTheYesIsKnownByItsField() {
        XCTAssertTrue(ChatConversations.isYes(json: #"{"content":{"msgtype":"m.emote","body":"x","de.iphoneblog.dm_accepted":true}}"#))
        XCTAssertFalse(ChatConversations.isYes(json: #"{"content":{"msgtype":"m.emote","body":"hat deine Anfrage angenommen."}}"#))
        XCTAssertFalse(ChatConversations.isYes(json: "kein JSON"))
    }

    func testAConversationHasTwoSteps() {
        XCTAssertEqual(ChatStepPicker.conversationSteps, [.followed, .muted])
    }
}
#endif
