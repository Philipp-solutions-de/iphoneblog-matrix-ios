import XCTest
@testable import iphoneblog

/// Each room's mention count in the room list (ChatSession.mentionsByRoom, ChatSession+Badge):
/// unread highlights only, counted per room.
final class MentionsByRoomTests: XCTestCase {
    private func note(_ id: String, room: String, unread: Bool = true, highlight: Bool = true) -> MentionsModel.Mention {
        MentionsModel.Mention(id: id, roomID: room, place: .channel(roomID: room, threadRoot: nil, name: "r"), senderID: "@a:x",
                              senderName: "A", body: "text", date: Date(timeIntervalSince1970: 1), threadRoot: nil,
                              unread: unread, highlight: highlight, isArticle: false)
    }

    func testUnreadHighlightsCountPerRoom() {
        let items = [note("$1", room: "!a"), note("$2", room: "!a"), note("$3", room: "!b"),
                     note("$4", room: "!b", unread: false), note("$5", room: "!c", highlight: false)]
        XCTAssertEqual(ChatSession.mentionsByRoom(items), ["!a": 2, "!b": 1])
    }

    func testNoMentionsNoCounts() {
        XCTAssertEqual(ChatSession.mentionsByRoom([]), [:])
    }
}
