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
        defer { BlockedPeople.fanOut([]) }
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
}
