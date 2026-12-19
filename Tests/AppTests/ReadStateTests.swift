import XCTest
@testable import iphoneblog

/// ReadState, the one receipt lookup for mentions and threads (ios#412): fed by sync, by this
/// device's receipts at once, put back when one fails, one per account, gone at sign-out.
@MainActor
final class ReadStateTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var state: ReadState!
    private let room = "!room:test"
    private let root = "$root"

    /// The receipts the "SDK store" holds, by "room|thread", and the events' times.
    private var stored: [String: [String]] = [:]
    private var times: [String: Date] = [:]
    private var timeAsked = 0

    override func setUp() async throws {
        suite = "ReadStateTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        state = ReadState(defaults: defaults)
        stored = [:]
        times = [:]
        timeAsked = 0
        signIn("@me:test")
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func signIn(_ userID: String) {
        state.signIn(userID: userID, receipts: { [unowned self] room, thread in
            stored[ReadState.key(room, thread)] ?? []
        }, eventTime: { [unowned self] _, event in
            timeAsked += 1
            return times[event]
        })
    }

    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    // MARK: Sync

    func testSyncReadsTheNewestOfReadAndPrivateReceipts() async {
        stored[ReadState.key(room, .thread(root))] = ["$public", "$private"]
        times = ["$public": at(100), "$private": at(200)]
        XCTAssertTrue(state.isUnread(roomID: room, root: root, date: at(150)), "nothing synced yet")
        await state.refresh(roomID: room, root: root)
        XCTAssertEqual(state.readUpTo(roomID: room, root: root), at(200))
        XCTAssertFalse(state.isUnread(roomID: room, root: root, date: at(200)), "at the receipt: read")
        XCTAssertTrue(state.isUnread(roomID: room, root: root, date: at(201)))
    }

    func testTheUnthreadedReceiptCoversTheRoomAndItsThreads() async {
        stored[ReadState.key(room, .unthreaded)] = ["$u"]
        times = ["$u": at(500)]
        await state.refresh(roomID: room, root: nil)
        XCTAssertFalse(state.isUnread(roomID: room, root: nil, date: at(400)), "room timeline")
        XCTAssertFalse(state.isUnread(roomID: room, root: "$any", date: at(400)), "any thread")
        XCTAssertTrue(state.isUnread(roomID: room, root: "$any", date: at(600)))
        XCTAssertTrue(state.isUnread(roomID: "!other:test", root: nil, date: at(1)), "another room is apart")
    }

    func testAThreadAndTheRoomTimelineAreApart() async {
        stored[ReadState.key(room, .thread(root))] = ["$t"]
        times = ["$t": at(500)]
        await state.refresh(roomID: room, root: root)
        XCTAssertFalse(state.isUnread(roomID: room, root: root, date: at(500)))
        XCTAssertTrue(state.isUnread(roomID: room, root: nil, date: at(100)), "a thread receipt reads no room message")
    }

    /// A receipt never moves back on the server: a lookup that answers with an older one (it
    /// started before this device's own receipt) leaves the state where it is.
    func testSyncNeverMovesTheStateBack() async {
        state.sending(roomID: room, root: root, upTo: at(900))
        stored[ReadState.key(room, .thread(root))] = ["$old"]
        times = ["$old": at(300)]
        await state.refresh(roomID: room, root: root)
        XCTAssertEqual(state.readUpTo(roomID: room, root: root), at(900))
    }

    func testAnEventTimeIsAskedOnceAndKnownTimesAreNotAsked() async {
        stored[ReadState.key(room, .thread(root))] = ["$r"]
        times = ["$r": at(100)]
        await state.refresh(roomID: room, root: root)
        await state.refresh(roomID: room, root: root)
        XCTAssertEqual(timeAsked, 1)
        state.noteEventTime("$known", at(700))
        stored[ReadState.key(room, .thread(root))] = ["$known"]
        await state.refresh(roomID: room, root: root)
        XCTAssertEqual(timeAsked, 1, "a time from a page of replies or a mention needs no request")
        XCTAssertEqual(state.readUpTo(roomID: room, root: root), at(700))
    }

    // MARK: The receipt's event (where a room opens, ChatReadStart, ios#446)

    /// Public and private, main and unthreaded receipts: the newest by server time is the
    /// position (was ChatReadStart.newest, ReadStartTests.testNewestReceiptWins).
    func testTheReadEventIsTheNewestReceiptsOwn() async {
        stored[ReadState.key(room, .main)] = ["$old", "$new"]
        stored[ReadState.key(room, .unthreaded)] = ["$mid"]
        times = ["$old": at(100), "$new": at(300), "$mid": at(200)]
        XCTAssertNil(state.readEvent(roomID: room, root: nil), "nothing synced yet")
        await state.refresh(roomID: room, root: nil)
        XCTAssertEqual(state.readEvent(roomID: room, root: nil), "$new")
        stored[ReadState.key(room, .unthreaded)] = ["$newer"]
        times["$newer"] = at(400)
        await state.refresh(roomID: room, root: nil)
        XCTAssertEqual(state.readEvent(roomID: room, root: nil), "$newer", "the unthreaded receipt when it is newer")
        XCTAssertNil(state.readEvent(roomID: "!other:test", root: nil))
    }

    func testAThreadsReadEventIsItsOwn() async {
        stored[ReadState.key(room, .thread(root))] = ["$t"]
        stored[ReadState.key(room, .main)] = ["$m"]
        times = ["$t": at(500), "$m": at(900)]
        await state.refresh(roomID: room, root: root)
        await state.refresh(roomID: room, root: nil)
        XCTAssertEqual(state.readEvent(roomID: room, root: root), "$t")
        XCTAssertEqual(state.readEvent(roomID: room, root: nil), "$m")
    }

    /// This device's receipt reads at once but names no event until the sync brings it; the
    /// sync's answer for the same time then adds the event.
    func testAnOwnReceiptGetsItsEventFromTheSync() async {
        state.sending(roomID: room, thread: .main, upTo: at(800))
        XCTAssertNil(state.readEvent(roomID: room, root: nil))
        stored[ReadState.key(room, .main)] = ["$mine"]
        times = ["$mine": at(800)]
        await state.refresh(roomID: room, root: nil)
        XCTAssertEqual(state.readUpTo(roomID: room, root: nil), at(800))
        XCTAssertEqual(state.readEvent(roomID: room, root: nil), "$mine")
    }

    /// A newer receipt sent here, then failed: the event of the receipt before it comes back.
    func testAFailedReceiptPutsTheEventBack() async {
        stored[ReadState.key(room, .main)] = ["$synced"]
        times = ["$synced": at(100)]
        await state.refresh(roomID: room, root: nil)
        let undo = state.sending(roomID: room, thread: .main, upTo: at(1_000))
        XCTAssertNil(state.readEvent(roomID: room, root: nil), "the newer receipt's event is not known yet")
        undo(nil)
        XCTAssertEqual(state.readEvent(roomID: room, root: nil), "$synced")
    }

    /// Sign-out forgets the events with the marks.
    func testSignOutForgetsTheEvents() async {
        stored[ReadState.key(room, .main)] = ["$e"]
        times = ["$e": at(100)]
        await state.refresh(roomID: room, root: nil)
        state.forgetAll()
        signIn("@me:test")
        XCTAssertNil(state.readEvent(roomID: room, root: nil))
    }

    // MARK: This device's receipts

    func testAnOwnReceiptReadsAtOnceAndTellsTheLists() {
        let before = state.revision
        state.sending(roomID: room, root: root, upTo: at(1_000))
        XCTAssertFalse(state.isUnread(roomID: room, root: root, date: at(1_000)), "before the sync brings it back")
        XCTAssertGreaterThan(state.revision, before, "lists and badges follow the revision")
    }

    /// ios#379: a receipt the server did not take is put back, even though that is older, and the
    /// reader is told when they asked for it ("Gelesen").
    func testAFailedReceiptPutsTheStateBackAndSaysSo() {
        var notices: [String] = []
        state.failureNotice = { notices.append($0) }
        state.merge(roomID: room, root: root, at(100))
        let undo = state.sending(roomID: room, root: root, upTo: at(1_000))
        XCTAssertFalse(state.isUnread(roomID: room, root: root, date: at(500)))
        undo("nicht gelesen")
        XCTAssertEqual(state.readUpTo(roomID: room, root: root), at(100))
        XCTAssertTrue(state.isUnread(roomID: room, root: root, date: at(500)))
        XCTAssertEqual(notices, ["nicht gelesen"])
    }

    func testAFailedReceiptNoOneAskedForIsPutBackQuietly() {
        var notices: [String] = []
        state.failureNotice = { notices.append($0) }
        let undo = state.sending(roomID: room, root: nil, upTo: at(1_000))
        undo(nil)
        XCTAssertNil(state.readUpTo(roomID: room, root: nil))
        XCTAssertEqual(notices, [])
    }

    // MARK: Accounts

    /// ios#378: one account's receipts are not another's, in memory or on disk.
    func testTheStateIsPerAccount() {
        state.sending(roomID: room, root: root, upTo: at(1_000))
        signIn("@other:test")
        XCTAssertNil(state.readUpTo(roomID: room, root: root), "another account sees nothing of it")
        signIn("@me:test")
        XCTAssertEqual(state.readUpTo(roomID: room, root: root), at(1_000), "the first account's cache is kept")
    }

    /// A launch shows what was read before the lookups answer: the cache on disk.
    func testTheCacheOutlivesALaunch() {
        state.sending(roomID: room, root: root, upTo: at(1_000))
        let next = ReadState(defaults: defaults)
        next.signIn(userID: "@me:test", receipts: { _, _ in [] }, eventTime: { _, _ in nil })
        XCTAssertEqual(next.readUpTo(roomID: room, root: root), at(1_000))
    }

    func testSignOutClearsEveryAccount() {
        state.sending(roomID: room, root: root, upTo: at(1_000))
        signIn("@other:test")
        state.sending(roomID: room, root: nil, upTo: at(2_000))
        defaults.set(["!old|$t": 5.0], forKey: ReadState.prefix) // the device-wide cache of old builds
        state.forgetAll()
        XCTAssertEqual(state.ownUserID, "")
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(ReadState.prefix) }.isEmpty)
        signIn("@me:test")
        XCTAssertNil(state.readUpTo(roomID: room, root: root))
        signIn("@other:test")
        XCTAssertNil(state.readUpTo(roomID: room, root: nil))
    }

    /// A lookup that answers after sign-out (or for another account) changes nothing.
    func testALateAnswerAfterSignOutIsDropped() async {
        stored[ReadState.key(room, .thread(root))] = ["$r"]
        times = ["$r": at(100)]
        state.signIn(userID: "@me:test", receipts: { [unowned self] room, thread in
            let answer = stored[ReadState.key(room, thread)] ?? []
            state.forgetAll() // signed out while the store answered
            return answer
        }, eventTime: { _, _ in Date(timeIntervalSince1970: 100) })
        await state.refresh(roomID: room, root: root)
        XCTAssertNil(state.readUpTo(roomID: room, root: root))
    }

    // MARK: Who asks

    /// @Mentions asks the read state: a receipt sent here reads a mention at once, a room
    /// message by the room's timeline, a thread reply by its thread.
    func testMentionsFollowTheReadState() {
        func mention(_ id: String, root: String?, at seconds: Double) -> MentionsModel.Mention {
            .init(id: id, roomID: room, place: .room(roomID: room, name: nil), senderID: "@b:test",
                  senderName: "B", body: "@me", date: at(seconds), threadRoot: root, unread: true)
        }
        let mentions = [mention("$m", root: nil, at: 100), mention("$t", root: root, at: 100)]
        XCTAssertEqual(MentionsModel.withReadState(mentions, state: state).map(\.unread), [true, true])
        state.sending(roomID: room, root: root, upTo: at(100))
        XCTAssertEqual(MentionsModel.withReadState(mentions, state: state).map(\.unread), [true, false])
        state.sending(roomID: room, thread: .unthreaded, upTo: at(100))
        XCTAssertEqual(MentionsModel.withReadState(mentions, state: state).map(\.unread), [false, false])
    }

    func testTheCacheKeepsTheNewest() {
        let all = ["old": 1.0, "mid": 2.0, "new": 3.0]
        XCTAssertEqual(ReadState.pruned(all, limit: 2), ["mid": 2.0, "new": 3.0])
        XCTAssertEqual(ReadState.pruned(all, limit: 5), all)
    }
}
