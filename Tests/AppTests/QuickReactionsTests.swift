@testable import IBChatKit
import XCTest

/// A message's quick reactions match the web chat's bar (chat-web src/ui.tsx, QUICK): 👍 👀 🙌,
/// fixed, then "Reaktion hinzufügen" for the full picker (Shim/QuickReactions.swift).
@MainActor
final class QuickReactionsTests: XCTestCase {
    private struct RecentEmoji: EmojiProviderProtocol {
        func categories(searchString: String?) async -> [EmojiCategory] { [] }
        func frequentlyUsedSystemEmojis() -> [String] { ["😂", "🔥", "🎉"] }
        func markEmojiAsFrequentlyUsed(_ emoji: String) { }
    }

    func testTheWebChatsThreeInItsOrder() {
        XCTAssertEqual(QuickReactions.keys, ["👍", "👀", "🙌"])
        // The web's keys exactly: no variation selector, so both count as the same reaction.
        XCTAssertFalse(QuickReactions.keys.joined().unicodeScalars.contains { $0.value == 0xFE0F })
    }

    func testTheMenuOffersTheQuickReactionsNotTheRecentlyUsedOnes() throws {
        let menu = try XCTUnwrap(TimelineItemMenuActions(isReactable: true, actions: [], secondaryActions: [],
                                                         emojiProvider: RecentEmoji()))
        XCTAssertEqual(menu.reactions.map(\.key), QuickReactions.keys)
    }

    func testNoReactionsWhereReactingIsNotPossible() throws {
        let menu = try XCTUnwrap(TimelineItemMenuActions(isReactable: false, actions: [.copy], secondaryActions: [],
                                                         emojiProvider: RecentEmoji()))
        XCTAssertTrue(menu.reactions.isEmpty)
    }

    func testVoiceOverLabelsInGerman() {
        XCTAssertEqual(QuickReactions.label(for: "👀", reacted: false), "Mit 👀 reagieren")
        XCTAssertEqual(QuickReactions.label(for: "👀", reacted: true), "Reaktion mit 👀 entfernen")
        XCTAssertEqual(QuickReactions.addLabel, "Reaktion hinzufügen")
        XCTAssertGreaterThanOrEqual(QuickReactions.minTarget, 44)
    }
}
