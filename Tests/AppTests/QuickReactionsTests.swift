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

    // MARK: The most used ones behind the three (hub#154)

    func testTheMostUsedFillTheRoomInTheirOrder() {
        let used = ["😂", "🔥", "🎉", "🚀"]
        XCTAssertEqual(QuickReactions.mostUsed(used, room: 3), ["😂", "🔥", "🎉"])
        XCTAssertEqual(QuickReactions.mostUsed(used, room: 9), used)
        XCTAssertEqual(QuickReactions.mostUsed(used, room: 0), [])
        XCTAssertEqual(QuickReactions.mostUsed([], room: 3), [])
    }

    func testNoEmojiTwiceInAnySkinTone() {
        XCTAssertEqual(QuickReactions.mostUsed(["👍", "😂", "👍🏽", "🙌🏿", "👀", "👍\u{FE0F}"], room: 9), ["😂"])
        XCTAssertEqual(QuickReactions.mostUsed(["👏🏽", "👏", "❤️", "❤", "👩🏽‍💻", "👩‍💻"], room: 9), ["👏🏽", "❤️", "👩🏽‍💻"])
    }

    /// Slack's words and other clients' free texts are reactions too, but no emoji.
    func testOnlyEmojiAreOffered() {
        XCTAssertEqual(QuickReactions.mostUsed(["LOL", "+1", ":shipit:", "1", "#", "", "😂😂", "1️⃣", "🇩🇪", "✅", "❤"], room: 9),
                       ["1️⃣", "🇩🇪", "✅", "❤"])
    }

    /// The fixed three and the add button always have their place; the rest is room for more.
    func testRoomPerWidth() {
        func room(_ width: CGFloat, emoji: CGFloat = 44, add: CGFloat = 44) -> Int {
            QuickReactions.room(width: width, emoji: emoji, add: add)
        }
        XCTAssertEqual(room(188), 0)
        XCTAssertEqual(room(235.9), 0)
        XCTAssertEqual(room(236), 1)
        XCTAssertEqual(room(375 - 24), 3)
        XCTAssertEqual(room(440 - 24), 4)
        XCTAssertEqual(room(700), 10)
        // The largest text: wider buttons, and never less than nothing.
        XCTAssertEqual(room(375 - 24, emoji: 70, add: 56), 0)
        XCTAssertEqual(room(200, emoji: 70, add: 56), 0)
        // Not measured yet.
        XCTAssertEqual(room(0), 0)
        XCTAssertEqual(room(351, emoji: 0), 0)
    }

    func testVoiceOverLabelsInGerman() {
        XCTAssertEqual(QuickReactions.label(for: "👀", reacted: false), "Mit 👀 reagieren")
        XCTAssertEqual(QuickReactions.label(for: "👀", reacted: true), "Reaktion mit 👀 entfernen")
        XCTAssertEqual(QuickReactions.addLabel, "Reaktion hinzufügen")
        XCTAssertGreaterThanOrEqual(QuickReactions.minTarget, 44)
    }
}
