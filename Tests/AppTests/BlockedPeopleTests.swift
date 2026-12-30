import IBChatKit
import XCTest
@testable import iphoneblog

/// The app's one list of blocked people (ios#609): every place hears each change once, a block
/// made here at once, and the first list also when it is empty, so no place waits for a change.
@MainActor
final class BlockedPeopleTests: XCTestCase {
    private var told: [Set<String>] = []
    private lazy var list = BlockedPeople { [unowned self] in told.append($0) }

    func testTheFirstListIsToldAlsoWhenEmpty() {
        XCTAssertFalse(list.isKnown)
        list.take([])
        XCTAssertTrue(list.isKnown)
        XCTAssertEqual(told, [[]])
    }

    func testTheSameListIsToldOnce() {
        list.take(["@bert:x"])
        list.take(["@bert:x"])
        XCTAssertEqual(told, [["@bert:x"]])
    }

    func testABlockFromAnotherDeviceAndItsUnblock() {
        list.take([])
        list.take(["@bert:x"])
        list.take([])
        XCTAssertEqual(told, [[], ["@bert:x"], []])
        XCTAssertEqual(list.ids, [])
    }

    func testABlockMadeHereShowsAtOnceAndTheSyncConfirmsIt() {
        list.take(["@anna:x"])
        list.set("@bert:x", blocked: true)
        XCTAssertEqual(list.ids, ["@anna:x", "@bert:x"])
        list.take(["@anna:x", "@bert:x"]) // the sync brings it back
        list.set("@anna:x", blocked: false)
        XCTAssertEqual(told, [["@anna:x"], ["@anna:x", "@bert:x"], ["@bert:x"]])
    }

    func testSignOutForgetsTheList() {
        list.take(["@bert:x"])
        list.forget()
        XCTAssertFalse(list.isKnown)
        XCTAssertEqual(told.last, [])
        list.forget()
        XCTAssertEqual(told.count, 2, "nothing to tell twice")
    }

    /// The comments under an article hear every change, one from another device too (ios#490).
    func testTheArticlesCommentsHearEveryChange() {
        defer { DiscussionStore.shared.setBlocked([]); ChatKitBlocked.shared.forget() }
        let list = BlockedPeople()
        list.take(["@bert:x"])
        XCTAssertEqual(DiscussionStore.shared.blocked, ["@bert:x"])
        list.take([])
        XCTAssertEqual(DiscussionStore.shared.blocked, [])
    }

    /// The start reads the kept list; a failing or silent read lets it go on (PR 600), and the
    /// sync's list comes later.
    func testAKeptListThatFailsOrHangsDoesNotHoldTheStart() async {
        let failing = BlockedPeople { _ in }
        await failing.takeKept { throw URLError(.cannotOpenFile) }
        XCTAssertFalse(failing.isKnown, "a failed read is no list")

        let hanging = BlockedPeople { _ in }
        let start = ContinuousClock.now
        await hanging.takeKept(within: .milliseconds(200)) { try await Task.sleep(for: .seconds(30)); return ["@bert:x"] }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2), "the start waited for a read that hangs")
        XCTAssertFalse(hanging.isKnown)
        hanging.take(["@bert:x"]) // the sync
        XCTAssertEqual(hanging.ids, ["@bert:x"])

        let kept = BlockedPeople { _ in }
        await kept.takeKept { ["@bert:x"] }
        XCTAssertEqual(kept.ids, ["@bert:x"])
        kept.take(["@anna:x"])
        await kept.takeKept { ["@bert:x"] }
        XCTAssertEqual(kept.ids, ["@anna:x"], "an older kept list does not undo the listener's")
    }
    // MARK: Before anything is counted (ios#625)

    private var questions = 0

    /// A server that takes a moment for its answer.
    private func server(_ answer: Set<String>?, during: @escaping () -> Void = {}) -> () async -> Set<String>? {
        return { [unowned self] in
            self.questions += 1
            try? await Task.sleep(for: .milliseconds(20))
            during()
            return answer
        }
    }

    /// The kept list is from before a block on another device.
    func testTheServerIsAskedOnceAndItsWordHolds() async {
        list.take(["@old:x"])
        let list = self.list, answer = server(["@new:x"])
        async let mentions: Void = list.askOnce(answer), counts: Void = list.askOnce(answer)
        _ = await (mentions, counts)
        XCTAssertEqual(list.ids, ["@new:x"])
        await list.askOnce(server(["@later:x"]))
        XCTAssertEqual(list.ids, ["@new:x"], "known")
        XCTAssertEqual(questions, 1)
    }

    func testWithoutAnAnswerTheKeptListHoldsAndTheNextOneAsksAgain() async {
        list.take(["@old:x"])
        await list.askOnce(server(nil))
        XCTAssertEqual(list.ids, ["@old:x"])
        await list.askOnce(server(["@new:x"]))
        XCTAssertEqual(list.ids, ["@new:x"])
    }

    /// The SDK's listener opens with an empty list at every start, before the kept list is read.
    func testTheListenersEmptyOpeningIsNobodysWord() async {
        list.listened([])
        XCTAssertFalse(list.isKnown)
        await list.takeKept { ["@old:x"] }
        XCTAssertEqual(list.ids, ["@old:x"], "nobody was blocked until the sync")
        await list.askOnce(server(["@old:x", "@new:x"]))
        XCTAssertEqual(questions, 1, "the server was not asked")
        XCTAssertEqual(told, [["@old:x"], ["@old:x", "@new:x"]], "somebody was unblocked for a moment")
        // From here on an empty list is a change: the last one was unblocked on another device.
        list.listened([])
        XCTAssertEqual(list.ids, [])
    }

    /// A list with somebody on it is the sync's, also before the server was asked.
    func testTheListenersListIsTheSyncs() async {
        list.take(["@old:x"])
        list.listened(["@new:x"])
        await list.askOnce(server(["@later:x"]))
        XCTAssertEqual(list.ids, ["@new:x"])
        XCTAssertEqual(questions, 0)
    }

    /// The answer on its way does not know of a block made here meanwhile.
    func testABlockHereMeanwhileAsksAgain() async {
        let list = self.list
        await list.askOnce { [unowned self] in
            self.questions += 1
            guard self.questions == 1 else { return ["@here:x"] }
            list.set("@here:x", blocked: true)
            return []
        }
        XCTAssertEqual(questions, 2)
        XCTAssertEqual(list.ids, ["@here:x"])
        XCTAssertEqual(told, [["@here:x"]], "it was unblocked for a moment")
    }

    /// The sync's list is newer than the answer on its way.
    func testTheSyncIsNewerThanTheAnswer() async {
        let list = self.list
        await list.askOnce(server(["@gone:x"]) { list.synced([]) })
        XCTAssertEqual(list.ids, [])
    }

    /// Somebody else asks right after the block, with the old answer still on its way.
    func testWhoAsksAfterABlockHereDoesNotGetTheOldAnswer() async {
        let list = self.list
        var second: Task<Void, Never>?
        await list.askOnce { [unowned self] in
            self.questions += 1
            guard self.questions == 1 else { return ["@here:x"] }
            list.set("@here:x", blocked: true)
            second = Task { await list.askOnce { self.questions += 1; return ["@here:x"] } }
            try? await Task.sleep(for: .milliseconds(20))
            return []
        }
        await second?.value
        XCTAssertEqual(told, [["@here:x"]], "it was unblocked for a moment")
    }

    /// The news bring the list before the SDK does: newer than the kept one, and nobody asks again.
    func testTheNewsSayTheListBeforeTheSDK() async {
        list.take(["@old:x"])
        list.heard(["@new:x"])
        XCTAssertEqual(list.ids, ["@new:x"])
        await list.askOnce(server(["@later:x"]))
        XCTAssertEqual(questions, 0)
        list.synced([])
        list.heard(["@new:x"])
        XCTAssertEqual(list.ids, [], "from here on the SDK's list is the newest")
    }

    /// The news can have been asked for before a block made here.
    func testTheNewsDoNotUndoABlockMadeHere() {
        list.set("@here:x", blocked: true)
        list.heard([])
        XCTAssertEqual(list.ids, ["@here:x"])
        XCTAssertEqual(told, [["@here:x"]])
    }

    /// Signed out while the server is asked: its answer reaches nobody.
    func testAnAnswerAfterTheSignOutIsDropped() async {
        let list = self.list
        await list.askOnce(server(["@bert:x"]) { list.stop() })
        XCTAssertEqual(list.ids, [])
        XCTAssertEqual(told, [])
        XCTAssertEqual(questions, 1)
    }
}
