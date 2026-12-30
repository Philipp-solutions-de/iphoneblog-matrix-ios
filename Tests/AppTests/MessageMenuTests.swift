@testable import IBChatKit
import SwiftUI
import XCTest

/// The rows of a message's menu line up only if every icon takes the same space (hub#247).
@MainActor
final class MessageMenuTests: XCTestCase {
    /// Every entry but forwarding, which needs a message and is not in our menu.
    private let actions: [TimelineItemMenuAction] = [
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
}
