@testable import IBChatKit
import XCTest

/// The conversation views in an imported archive room (Shim/ChatArchive.swift): the banner's
/// words, the "Slack" mark, and the message menu without anything that writes.
@MainActor
final class ChatArchiveTests: XCTestCase {
    private struct NoEmoji: EmojiProviderProtocol {
        func categories(searchString: String?) async -> [EmojiCategory] { [] }
        func frequentlyUsedSystemEmojis() -> [String] { [] }
        func markEmojiAsFrequentlyUsed(_ emoji: String) { }
    }

    override func tearDown() {
        ChatArchive.label = { _ in nil }
        ChatKitBots.ids = []
        super.tearDown()
    }

    func testBannerFromTheLabel() {
        XCTAssertEqual(ChatArchive.banner(label: "Slack-Archiv 2014–2026"), "Slack-Archiv 2014–2026 · nur lesen")
        XCTAssertEqual(ChatArchive.banner(label: "Altes Archiv"), "Altes Archiv · nur lesen")
    }

    func testBannerFallsBackWithoutALabel() {
        for label in [nil, "", "  \n"] {
            XCTAssertEqual(ChatArchive.banner(label: label), "Slack-Archiv 2014–2026 · nur lesen")
        }
    }

    func testOnlyRoomsTheAppNamesAreArchives() {
        ChatArchive.label = { ["!arch": ""][$0] }
        XCTAssertTrue(ChatArchive.isArchive("!arch"))
        XCTAssertFalse(ChatArchive.isArchive("!live"))
        XCTAssertEqual(ChatArchive.banner(roomID: "!arch"), "Slack-Archiv 2014–2026 · nur lesen")
    }

    /// The mark follows the room, not the sender's ID or name: the bots go without it, and
    /// nobody gets it in a live room.
    func testSlackMarkForEveryoneButTheBotsInArchiveRoomsOnly() {
        ChatArchive.label = { ["!arch": "Slack-Archiv 2014–2026"][$0] }
        ChatKitBots.ids = ["@bot:iphoneblog.de"]
        XCTAssertTrue(ChatArchive.marksSender(roomID: "!arch", senderID: "@slack_u1:iphoneblog.de"))
        XCTAssertTrue(ChatArchive.marksSender(roomID: "!arch", senderID: "@someone:iphoneblog.de"))
        XCTAssertFalse(ChatArchive.marksSender(roomID: "!arch", senderID: "@bot:iphoneblog.de"))
        XCTAssertFalse(ChatArchive.marksSender(roomID: "!live", senderID: "@slack_u1:iphoneblog.de"))
    }

    func testNothingThatWritesStaysInTheMenu() {
        let writes: [TimelineItemMenuAction] = [.reply(isThread: false), .reply(isThread: true), .replyInThread, .edit,
                                                .redact(isMedia: false), .redact(isMedia: true), .react,
                                                .toggleReaction(key: "👍"), .pin, .unpin, .editPoll, .addCaption,
                                                .editCaption, .removeCaption, .endPoll(pollStartID: "$p")]
        for action in writes { XCTAssertFalse(ChatArchive.allows(action), "\(action)") }
        let reads: [TimelineItemMenuAction] = [.copy, .selectText, .copyPermalink, .sharePermalink, .report, .viewSource]
        for action in reads { XCTAssertTrue(ChatArchive.allows(action), "\(action)") }
    }

    func testTheReadOnlyMenuHasNoReactionsNoReplyNoEditNoDelete() throws {
        let full = try XCTUnwrap(TimelineItemMenuActions(isReactable: true,
                                                         actions: [.replyInThread, .edit, .copyPermalink, .copy, .selectText],
                                                         secondaryActions: [.report, .redact(isMedia: false)],
                                                         emojiProvider: NoEmoji()))
        XCTAssertFalse(full.reactions.isEmpty)
        let menu = try XCTUnwrap(full.readOnly(emojiProvider: NoEmoji()))
        XCTAssertTrue(menu.reactions.isEmpty)
        XCTAssertEqual(menu.actions, [.copyPermalink, .copy, .selectText])
        XCTAssertEqual(menu.secondaryActions, [.report])
    }
}
