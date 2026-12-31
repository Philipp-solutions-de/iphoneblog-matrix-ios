@testable import IBChatKit
import MatrixRustSDK
import XCTest

/// The row of a message the server says is deleted while the Matrix SDK still hands out its text
/// (ios#577): made by the timeline's own factory from an item as the SDK gives it.
@MainActor
final class DeletedElsewhereRowTests: XCTestCase {
    private let id = "$\(UUID().uuidString)"

    /// Heard before the thread is loaded: the SDK's text never shows.
    func testAMessageDeletedBeforeItsThreadLoadsShowsAsRemoved() {
        ChatDeletedReplies.heard(["!a:test": [id]])
        XCTAssertTrue(row(id) is RedactedRoomTimelineItem)
    }

    func testAMessageThatWasShownIsRemovedAtTheNextLook() {
        XCTAssertEqual((row(id) as? TextRoomTimelineItem)?.body, "Hallo")
        ChatDeletedReplies.heard(["!a:test": [id]])
        XCTAssertTrue(row(id) is RedactedRoomTimelineItem)
    }

    /// Edited, and one of its edits deleted: it keeps its text, as does every other message.
    func testAnEditedMessageKeepsItsText() {
        ChatDeletedReplies.heard(["!a:test": ["$\(UUID().uuidString)"]])
        let edited = row(id, isEdited: true) as? TextRoomTimelineItem
        XCTAssertEqual(edited?.body, "Hallo")
        XCTAssertEqual(edited?.properties.isEdited, true)
    }

    private func row(_ id: String, isEdited: Bool = false) -> RoomTimelineItemProtocol? {
        let message = MessageContent(msgType: .text(content: .init(body: "Hallo", formatted: nil)), body: "Hallo", isEdited: isEdited, mentions: nil)
        let content = MsgLikeContent(kind: .message(content: message), inReplyTo: nil, threadRoot: "$root", threadSummary: nil)
        let item = EventTimelineItem(isRemote: true, eventOrTransactionId: .eventId(eventId: id), sender: "@anna:test", senderProfile: .pending,
                                     forwarder: nil, forwarderProfile: nil, isOwn: false, isEditable: false, content: .msgLike(content: content),
                                     reactions: [], eventTypeRaw: nil, timestamp: 1000, localSendState: nil, editSendState: nil,
                                     redactionSendState: nil, redactionReason: nil, localCreatedAt: nil, readReceipts: [:], origin: nil,
                                     canBeRepliedTo: true, lazyProvider: Source(noHandle: .init()))
        let factory = RoomTimelineItemFactory(userID: "@me:test", attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()),
                                              stateEventStringBuilder: RoomStateEventStringBuilder(userID: "@me:test"))
        return factory.buildTimelineItem(for: EventTimelineItemProxy(item: item, uniqueID: .init(id)), isDM: false)
    }

    /// What the SDK would be asked for one message.
    private final class Source: LazyTimelineItemProvider, @unchecked Sendable {
        override func getShields(strict: Bool) -> ShieldState { .none }
        override func containsOnlyEmojis() -> Bool { false }
        override func debugInfo() -> EventTimelineItemDebugInfo { .init(model: "", originalJson: nil, latestEditJson: nil) }
    }
}
