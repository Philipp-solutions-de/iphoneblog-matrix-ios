@testable import IBChatKit
import XCTest

/// A message the server refused offers in its long-press menu what Element X's failure alert
/// offers (#530): "Erneut versuchen" first, "Nachricht entfernen" instead of deleting it.
@MainActor
final class FailedSendMenuTests: XCTestCase {
    private struct NoEmoji: EmojiProviderProtocol {
        func categories(searchString: String?) async -> [EmojiCategory] { [] }
        func frequentlyUsedSystemEmojis() -> [String] { [] }
        func markEmojiAsFrequentlyUsed(_ emoji: String) { }
    }

    private func message(_ status: TimelineItemDeliveryStatus?) -> TextRoomTimelineItem {
        var item = TextRoomTimelineItem(id: .event(uniqueID: .init("u1"), eventOrTransactionID: .transactionID("t1")),
                                        timestamp: .now, isOutgoing: true, isEditable: true, canBeRepliedTo: true,
                                        sender: .init(id: "@me:test"), content: .init(body: "Hallo"))
        item.properties.deliveryStatus = status
        return item
    }

    private func menu(_ item: TextRoomTimelineItem, canRedactSelf: Bool = true,
                      kind: TimelineKind = .live) throws -> TimelineItemMenuActions {
        try XCTUnwrap(TimelineItemMenuActionProvider(timelineItem: item, canCurrentUserSendMessage: true,
                                                     canCurrentUserRedactSelf: canRedactSelf, canCurrentUserRedactOthers: false,
                                                     canCurrentUserPin: false, pinnedEventIDs: [], isViewSourceEnabled: false,
                                                     areThreadsEnabled: true, timelineKind: kind,
                                                     emojiProvider: NoEmoji()).makeActions())
    }

    func testAFailedMessageOffersRetryFirstAndRemove() throws {
        let actions = try menu(message(.sendingFailed(.unknown(reason: "403"))))
        XCTAssertEqual(actions.actions.first, .retrySend)
        XCTAssertEqual(actions.secondaryActions.last, .removeUnsent)
        // Removing an unsent message is not a deletion: no second "Nachricht entfernen".
        XCTAssertFalse(actions.secondaryActions.contains { if case .redact = $0 { true } else { false } })
    }

    func testRemovingNeedsNoRightToDelete() throws {
        let actions = try menu(message(.sendingFailed(.unknown(reason: nil))), canRedactSelf: false)
        XCTAssertEqual(actions.actions.first, .retrySend)
        XCTAssertTrue(actions.secondaryActions.contains(.removeUnsent))
    }

    func testInAThreadToo() throws {
        let actions = try menu(message(.sendingFailed(.unknown(reason: nil))), kind: .thread(rootEventID: "$root"))
        XCTAssertEqual(actions.actions.first, .retrySend)
        XCTAssertTrue(actions.secondaryActions.contains(.removeUnsent))
    }

    func testASentOrSendingMessageHasNeither() throws {
        for status: TimelineItemDeliveryStatus? in [nil, .sending, .sent] {
            let actions = try menu(message(status))
            XCTAssertFalse(actions.actions.contains(.retrySend), "\(String(describing: status))")
            XCTAssertFalse(actions.secondaryActions.contains(.removeUnsent), "\(String(describing: status))")
        }
    }

    func testTheWordsAndWhichIsDestructive() {
        XCTAssertEqual(L10n.actionRetry, "Erneut versuchen")
        XCTAssertEqual(L10n.actionRemoveMessage, "Nachricht entfernen")
        XCTAssertTrue(TimelineItemMenuAction.removeUnsent.isDestructive)
        XCTAssertFalse(TimelineItemMenuAction.retrySend.isDestructive)
    }
}
