@testable import IBChatKit
import XCTest

/// A thread card's faces come also when the first ask got no answer, or when the card was on
/// screen before the thread lists started (ios#608): one queue asks every such card again
/// (AskAgain), not a loop per card.
@MainActor
final class ChatThreadRepliersAgainTests: XCTestCase {
    private let alex = TimelineItemSender(id: "@alex:test", displayName: "Alex")

    private func activity() -> ChatThreadActivity {
        let activity = ChatThreadActivity()
        activity.waitToAskAgain = { _ in await Task.yield() }
        return activity
    }

    private func answered(_ activity: ChatThreadActivity, _ roots: [String]) async -> Bool {
        for _ in 0..<400 {
            if roots.allSatisfy({ activity.thread(roomID: "!r:test", rootEventID: $0)?.repliers.isEmpty == false }) { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    func testAFetchWithoutAnAnswerIsAskedAgain() async {
        let activity = activity()
        var asked: [String: Int] = [:]
        activity.fetchRepliers = { [alex] _, root in
            asked[root, default: 0] += 1
            return asked[root]! < 3 ? nil : .init(senders: [alex], count: 1, log: [])
        }
        activity.loadRepliers(roomID: "!r:test", rootEventID: "$a", hint: 1)
        activity.loadRepliers(roomID: "!r:test", rootEventID: "$b", hint: 1)
        let both = await answered(activity, ["$a", "$b"])
        XCTAssertTrue(both, "a card stays without faces after a failed ask: \(asked)")
        XCTAssertEqual(activity.missing, [:])
        XCTAssertEqual(asked, ["$a": 3, "$b": 3], "asked more often than needed")
    }

    func testACardBeforeTheListsStartIsAskedOnceTheyDo() async {
        let activity = activity()
        activity.loadRepliers(roomID: "!r:test", rootEventID: "$a", hint: 2)
        XCTAssertEqual(activity.missing, [ChatThreadActivity.key("!r:test", "$a"): 2], "the card is forgotten")
        activity.fetchRepliers = { [alex] _, _ in .init(senders: [alex], count: 2, log: []) }
        let done = await answered(activity, ["$a"])
        XCTAssertTrue(done, "the card never asks once the lists start")
        XCTAssertEqual(activity.thread(roomID: "!r:test", rootEventID: "$a")?.serverReplies, 2)
    }

    /// Blocked or unblocked, here or on another device (ios#609): the same card asks once more, and an
    /// answer from before does not count.
    func testABlockAsksAgainAndDropsTheAnswerFromBefore() async {
        let activity = activity()
        let bert = TimelineItemSender(id: "@bert:test", displayName: "Bert")
        var held: CheckedContinuation<Void, Never>?
        var asks = 0
        activity.fetchRepliers = { [alex] _, _ in
            asks += 1
            guard asks == 1 else { return .init(senders: [alex], count: 1, log: []) }
            await withCheckedContinuation { held = $0 }
            return .init(senders: [bert, alex], count: 2, log: [])
        }
        activity.loadRepliers(roomID: "!r:test", rootEventID: "$a", hint: 2)
        while held == nil { await Task.yield() }
        activity.blockedChanged()
        activity.loadRepliers(roomID: "!r:test", rootEventID: "$a", hint: 2)
        let done = await answered(activity, ["$a"])
        XCTAssertTrue(done, "the card does not ask again after a block")
        held?.resume()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(activity.thread(roomID: "!r:test", rootEventID: "$a")?.serverReplies, 1, "the answer from before the block counts")
        activity.loadRepliers(roomID: "!r:test", rootEventID: "$a", hint: 2)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(asks, 2, "asked without a change")
    }

    func testASignOutEndsTheAsking() async {
        let activity = activity()
        var asks = 0
        activity.fetchRepliers = { _, _ in asks += 1; return nil }
        activity.loadRepliers(roomID: "!r:test", rootEventID: "$a", hint: 1)
        try? await Task.sleep(for: .milliseconds(50))
        activity.reset()
        let after = asks
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(activity.missing, [:])
        XCTAssertLessThanOrEqual(asks, after + 1, "still asking after the sign-out")
    }
}
