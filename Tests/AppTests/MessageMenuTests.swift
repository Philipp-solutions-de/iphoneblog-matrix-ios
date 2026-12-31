@testable import IBChatKit
import SwiftUI
import XCTest

/// The rows of a message's menu line up only if every icon takes the same space (hub#247).
@MainActor
final class MessageMenuTests: XCTestCase {
    /// Every entry but forwarding, which needs a message and is not in our menu.
    private let actions: [TimelineItemMenuAction] = [
        .copyAddress("Musterstraße 12"), .copyPhoneNumber("030 12345678"),
        .copy, .translate, .selectText, .copyCaption, .edit, .addCaption, .editCaption, .removeCaption, .editPoll, .copyPermalink,
        .sharePermalink, .redact(isMedia: false), .redact(isMedia: true), .reply(isThread: false), .replyInThread, .viewSource,
        .report, .react, .toggleReaction(key: "👍"), .endPoll(pollStartID: "$poll"), .pin, .unpin, .viewInRoomTimeline, .downloadMedia,
    ]

    func testEveryIconTakesTheSameSpace() {
        for size in [DynamicTypeSize.large, .accessibility5] {
            let sizes = actions.map { action in
                UIHostingController(rootView: action.label.labelStyle(.iconOnly).dynamicTypeSize(size))
                    .sizeThatFits(in: CGSize(width: 1000, height: 1000))
            }
            XCTAssertGreaterThan(sizes[0].width, 0)
            for (action, own) in zip(actions, sizes) {
                XCTAssertEqual(own.width, sizes[0].width, accuracy: 0.1, "\(action) at \(size)")
                XCTAssertEqual(own.height, sizes[0].height, accuracy: 0.1, "\(action) at \(size)")
            }
        }
    }

    // MARK: Copying a part (hub#260)

    private func menu(for item: EventBasedTimelineItemProtocol) -> [TimelineItemMenuAction] {
        TimelineItemMenuActionProvider(timelineItem: item, canCurrentUserSendMessage: true, canCurrentUserRedactSelf: true,
                                       canCurrentUserRedactOthers: false, canCurrentUserPin: false, pinnedEventIDs: [],
                                       isViewSourceEnabled: false, areThreadsEnabled: true, timelineKind: .live,
                                       emojiProvider: EmojiProvider(userSettings: UserSettings())).makeActions()?.actions ?? []
    }

    private func text(_ body: String, own: Bool = false) -> TextRoomTimelineItem {
        TextRoomTimelineItem(id: .event(uniqueID: .init("row"), eventOrTransactionID: .eventID("$row")), timestamp: .now, isOutgoing: own,
                             isEditable: own, canBeRepliedTo: true, sender: .init(id: "@a:example.org"), content: .init(body: body))
    }

    func testSelectingTextComesRightAfterTheReplies() {
        XCTAssertEqual(menu(for: text("Hallo zusammen")),
                       [.replyInThread, .reply(isThread: false), .selectText, .copy, .copyPermalink, .sharePermalink])
        XCTAssertEqual(menu(for: text("Hallo zusammen", own: true)),
                       [.replyInThread, .reply(isThread: false), .selectText, .edit, .copy, .copyPermalink, .sharePermalink])
    }

    func testAnAddressAndANumberComeBeforeIt() {
        let actions = menu(for: text("Petra Beispiel\nMusterstraße 12\n12345 Musterstadt\nTel. 030 12345678, mobil 0151 23456789"))
        XCTAssertEqual(actions, [.replyInThread, .reply(isThread: false), .copyAddress("Musterstraße 12\n12345 Musterstadt"),
                                 .copyPhoneNumber("030 12345678"), .selectText, .copy, .copyPermalink, .sharePermalink])
    }

    func testAPicturesTextHasThemToo() {
        func picture(_ caption: String?) -> ImageRoomTimelineItem {
            ImageRoomTimelineItem(id: .event(uniqueID: .init("row"), eventOrTransactionID: .eventID("$row")), timestamp: .now, isOutgoing: false,
                                  isEditable: false, canBeRepliedTo: true, sender: .init(id: "@a:example.org"),
                                  content: .init(filename: "Musterweg 7, 50667 Köln.jpg", caption: caption, imageInfo: .mockImage, thumbnailInfo: nil))
        }
        XCTAssertEqual(menu(for: picture("Musterweg 7a, 50667 Köln")),
                       [.replyInThread, .reply(isThread: false), .copyAddress("Musterweg 7a, 50667 Köln"), .selectText, .copyCaption,
                        .copyPermalink, .sharePermalink])
        XCTAssertEqual(menu(for: picture(nil)), [.replyInThread, .reply(isThread: false), .copyPermalink, .sharePermalink])
    }
}
