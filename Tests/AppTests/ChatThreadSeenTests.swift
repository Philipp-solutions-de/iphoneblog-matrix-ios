@testable import IBChatKit
@testable import iphoneblog
import XCTest

/// The Threads list's left swipe: "Gelesen" only for a thread the row shows unread
/// (Thorsten, 2026-12-06), and the rows' unread rule on ReadState (ios#412). Every case uses a
/// thread key no other test or run has seen; the shared read state is cleared after each.
@MainActor
final class ChatThreadSeenTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        await MainActor.run { ChatKitReadState.current = ReadState.shared }
    }

    override func tearDown() async throws {
        await MainActor.run {
            ReadState.shared.forgetAll()
            ChatThreadSeen.forgetAll()
        }
        try await super.tearDown()
    }

    private func entry(latestIsOwn: Bool, replies: Int = 1, isMine: Bool = true,
                       latestEventID: String? = "$reply") -> ChatThreadEntry {
        ChatThreadEntry(roomID: "!r:test", roomName: "Allgemein", isDirect: false,
                        rootEventID: "$never-opened-\(UUID().uuidString)", rootSender: .test,
                        root: ChatPreviewText(text: "Pinnen alt", mentions: []), replies: replies,
                        latestSender: .test, latest: ChatPreviewText(text: "Antwort", mentions: []),
                        latestIsOwn: latestIsOwn, lastActivity: Date(), isMine: isMine,
                        latestEventID: latestEventID)
    }

    /// The bug from CI run 47727618556: a thread never opened on this device whose newest reply is
    /// your own looks read, yet once its newest reply had loaded the swipe offered "Gelesen",
    /// marked it read, and the thread stayed in the list.
    func testYourOwnNewestReplyOffersNoRead() {
        let mine = entry(latestIsOwn: true)
        XCTAssertFalse(ChatThreadSeen.isUnread(mine), "the row shows it read")
        XCTAssertFalse(ChatThreadSeen.offersMarkRead(mine), "the swipe must not offer Gelesen")
    }

    func testSomeoneElsesNewReplyOffersRead() {
        XCTAssertTrue(ChatThreadSeen.offersMarkRead(entry(latestIsOwn: false)))
    }

    func testNotYourThreadOrNoReplyLoadedOffersHide() {
        XCTAssertFalse(ChatThreadSeen.offersMarkRead(entry(latestIsOwn: false, isMine: false)),
                       "the row never shows others' threads unread")
        XCTAssertFalse(ChatThreadSeen.offersMarkRead(entry(latestIsOwn: false, latestEventID: nil)))
    }

    // MARK: One unread rule (#275)

    private func others(at time: Date) -> ChatThreadEntry {
        ChatThreadEntry(roomID: "!r:test", roomName: "Allgemein", isDirect: false,
                        rootEventID: "$receipt-\(UUID().uuidString)", rootSender: .test,
                        root: ChatPreviewText(text: "Frage", mentions: []), replies: 2,
                        latestSender: .test, latest: ChatPreviewText(text: "Antwort", mentions: []),
                        latestIsOwn: false, lastActivity: time, isMine: true, latestEventID: "$reply")
    }

    private var state: ReadState { .shared }

    /// Read on the web, never opened here: the receipt covers the newest reply, so the badge
    /// must not count it (the row already showed it read).
    func testAReceiptCoveringTheNewestReplyIsRead() {
        let reply = Date(timeIntervalSince1970: 1_000)
        let atReply = others(at: reply)
        state.merge(roomID: atReply.roomID, root: atReply.rootEventID, reply)
        XCTAssertFalse(ChatThreadSeen.isUnread(atReply))
        let later = others(at: reply)
        state.merge(roomID: later.roomID, root: later.rootEventID, reply.addingTimeInterval(60))
        XCTAssertFalse(ChatThreadSeen.isUnread(later))
    }

    func testAReplyAfterTheReceiptIsUnread() {
        let reply = Date(timeIntervalSince1970: 1_000)
        let entry = others(at: reply)
        XCTAssertTrue(ChatThreadSeen.isUnread(entry), "never read anywhere")
        state.merge(roomID: entry.roomID, root: entry.rootEventID, reply.addingTimeInterval(-1))
        XCTAssertTrue(ChatThreadSeen.isUnread(entry))
    }

    /// ios#379: a receipt the server never got is taken back, so the thread is unread again here,
    /// as it is on the web.
    func testAnUndoneReceiptLeavesTheThreadUnread() {
        let entry = others(at: Date(timeIntervalSince1970: 1_000))
        let undo = state.sending(roomID: entry.roomID, root: entry.rootEventID, upTo: entry.lastActivity)
        XCTAssertFalse(ChatThreadSeen.isUnread(entry), "read at once")
        undo(nil)
        XCTAssertTrue(ChatThreadSeen.isUnread(entry))
    }

    /// ios#378: sign-out forgets the account's thread receipts, so the next account starts clean.
    func testSignOutForgetsTheReceipts() {
        let entry = others(at: Date(timeIntervalSince1970: 1_000))
        state.sending(roomID: entry.roomID, root: entry.rootEventID, upTo: entry.lastActivity)
        XCTAssertFalse(ChatThreadSeen.isUnread(entry))
        ReadState.shared.forgetAll()
        ChatThreadSeen.forgetAll()
        XCTAssertTrue(ChatThreadSeen.isUnread(entry))
    }

    /// hub#54: opening a thread reads nothing by itself. Only a receipt does, and the web sees the
    /// same receipt. Before, "opened here" made a thread read on the phone that the web kept unread.
    func testOpeningAloneReadsNothing() {
        let entry = others(at: Date(timeIntervalSince1970: 1_000))
        state.merge(roomID: entry.roomID, root: entry.rootEventID, Date(timeIntervalSince1970: 500))
        ChatThreadActivity.shared.opened(roomID: entry.roomID, rootEventID: entry.rootEventID)
        XCTAssertTrue(ChatThreadSeen.isUnread(entry))
    }

    /// The badge path: a thread that looks unread gets its receipt looked up, even when no row
    /// of it was ever on screen, and from then on it reads as read everywhere.
    func testTheBadgeLooksUpReceiptsOfThreadsThatLookUnread() async throws {
        let activity = ChatThreadActivity.shared
        let entry = others(at: Date(timeIntervalSince1970: 1_000))
        XCTAssertTrue(ChatThreadSeen.isUnread(entry))
        var asked = 0
        state.signIn(userID: "", receipts: { _, thread in
            guard thread == .thread(entry.rootEventID) else { return [] }
            asked += 1
            return ["$read"]
        }, eventTime: { _, _ in entry.lastActivity })
        activity.checkReadMarks([entry])
        activity.checkReadMarks([entry]) // same newest reply: asked once
        for _ in 0..<50 where ChatThreadSeen.isUnread(entry) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(ChatThreadSeen.isUnread(entry), "badge, Für dich and row now agree: read")
    }

    /// hub#54, read on the web: Für dich asks again for the receipts of threads that look unread,
    /// and keeps asking for a while, since the web's receipt reaches the app by sync a moment
    /// after it was sent. Before, a thread read on the web stayed unread in Für dich and its badge.
    func testARecheckFindsAReceiptTheSyncBringsLater() async throws {
        let activity = ChatThreadActivity.shared
        let entry = others(at: Date(timeIntervalSince1970: 2_000))
        activity.update(activity.threads, unreadInvolved: 1, involved: [entry.id: entry.lastActivity])
        var asked = 0
        state.signIn(userID: "", receipts: { _, thread in
            guard thread == .thread(entry.rootEventID) else { return [] }
            asked += 1
            return asked == 1 ? [] : ["$read-on-web"] // not synced yet, then there
        }, eventTime: { _, _ in entry.lastActivity })
        activity.recheckReadMarks()
        for _ in 0..<100 where ChatThreadSeen.isUnread(entry) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(ChatThreadSeen.isUnread(entry), "the receipt read on the web reads the thread here")
        XCTAssertEqual(asked, 2, "asked again once the first answer had nothing")
        XCTAssertEqual(activity.unreadInvolved, 0, "the Threads row's count follows")
    }

    /// A thread marked "ungelesen" (here or on the web, iOS #280) shows unread and offers "Gelesen",
    /// whoever's it is; opening it takes the flag away.
    func testAMarkedThreadShowsUnreadAndOpeningClearsIt() {
        let theirs = entry(latestIsOwn: true, isMine: false)
        XCTAssertFalse(ChatThreadSeen.showsUnread(theirs))
        let marks = ChatThreadMarks.shared
        // The flag goes through the account's host (ios#401).
        let app = ChatHostSpy()
        ChatKitAccount.start(host: HostAdapter(app))
        defer { marks.marked = []; ChatKitAccount.end() }
        let cleared = { app.calls.filter { $0.hasPrefix("markThread") } }
        marks.marked = [theirs.id]
        XCTAssertTrue(ChatThreadSeen.showsUnread(theirs))
        XCTAssertTrue(ChatThreadSeen.offersMarkRead(theirs))
        ChatThreadActivity.shared.opened(roomID: theirs.roomID, rootEventID: theirs.rootEventID)
        XCTAssertEqual(cleared(), ["markThread \(theirs.roomID) \(theirs.rootEventID) false"])
        // Not marked: opening writes nothing.
        marks.marked = []
        ChatThreadActivity.shared.opened(roomID: theirs.roomID, rootEventID: theirs.rootEventID)
        XCTAssertEqual(cleared().count, 1)
    }

    /// The list of the last opening knows of nothing new since: without an answer from the server the
    /// thread does not open as read to its end (ios#564).
    func testAnOldListDoesNotSayThatNothingIsNew() async {
        let activity = ChatThreadActivity.shared
        let before = activity.fetchRepliers, me = activity.ownUserID
        defer { activity.fetchRepliers = before; activity.ownUserID = me }
        activity.ownUserID = "@me:example.org"
        let mine = ChatThreadCount.Reply(senderID: "@me:example.org", date: Date(timeIntervalSince1970: 1_000), eventID: "$mine")
        let theirs = ChatThreadCount.Reply(senderID: "@bea:example.org", date: Date(timeIntervalSince1970: 2_000), eventID: "$theirs")

        activity.fetchRepliers = { _, _ in .init(senders: [], count: 1, log: [mine]) }
        let answered = await activity.start(roomID: "!old:example.org", rootEventID: "$root")
        XCTAssertEqual(answered, .end)
        activity.fetchRepliers = { _, _ in nil }
        let silent = await activity.start(roomID: "!old:example.org", rootEventID: "$root")
        XCTAssertEqual(silent, .notFound)

        // One it knows to be new stays the place to open at.
        activity.fetchRepliers = { _, _ in .init(senders: [], count: 2, log: [theirs, mine]) }
        _ = await activity.start(roomID: "!old:example.org", rootEventID: "$root")
        activity.fetchRepliers = { _, _ in nil }
        let known = await activity.start(roomID: "!old:example.org", rootEventID: "$root")
        XCTAssertEqual(known, .at("$theirs"))
    }

    /// My own reply is the thread's last.
    private func nothingNew(_ room: String, _ root: String) -> ChatNewsFeed {
        let mine: [String: Any] = ["event_id": "$mine", "type": "m.room.message", "sender": "@me:test", "origin_server_ts": 5_000,
                                   "content": ["msgtype": "m.text", "body": "Antwort",
                                               "m.relates_to": ["rel_type": "m.thread", "event_id": root]]]
        let member: [String: Any] = ["event_id": "$join", "type": "m.room.member", "sender": "@me:test", "state_key": "@me:test",
                                     "origin_server_ts": 0, "content": ["membership": "join"]]
        var feed = ChatNewsFeed(userID: "@me:test")
        feed.setReadBase(Date(timeIntervalSince1970: 1))
        _ = feed.sync(["rooms": [room: ["initial": true, "timeline": [mine], "required_state": [member]]]])
        return feed
    }

    /// No network, and the marks know that nothing is new: the thread opens at its end as always.
    func testTheMarksKnowWithoutAnAnswerThatNothingIsNew() async {
        let activity = ChatThreadActivity.shared, room = "!nothing-new:test", root = "$\(UUID().uuidString)"
        let before = activity.fetchRepliers
        defer { activity.fetchRepliers = before; ChatNewsStore.shared.forget() }
        activity.fetchRepliers = { _, _ in .init(senders: [], count: 1, log: [.init(senderID: "@b:test", date: Date(timeIntervalSince1970: 0), eventID: "$old")]) }
        _ = await activity.start(roomID: room, rootEventID: root)
        activity.fetchRepliers = { _, _ in nil }

        ChatNewsStore.shared.show(nothingNew(room, root), rooms: [room])
        XCTAssertEqual(ChatNewsStore.shared.opening(roomID: room, root: root), .end)
        let start = await activity.start(roomID: room, rootEventID: root)
        XCTAssertEqual(start, .end)
    }

    /// The same after the app was away: that "nothing new" says nothing about what came since (ios#630). It
    /// counts again once the server has answered for the room.
    func testWhatTheMarksKnewBeforeTheAppWasAwayDoesNotCount() async {
        let activity = ChatThreadActivity.shared, room = "!was-away:test", root = "$\(UUID().uuidString)"
        let before = activity.fetchRepliers, store = ChatNewsStore.shared
        defer { activity.fetchRepliers = before; store.forget() }
        activity.fetchRepliers = { _, _ in nil }
        let feed = nothingNew(room, root)
        store.show(feed, rooms: [room])
        store.isBehind = true
        let away = await activity.start(roomID: room, rootEventID: root)
        XCTAssertEqual(away, .notFound)
        XCTAssertTrue(store.caughtUp(asked: store.timesBehind))
        let failed = await activity.start(roomID: room, rootEventID: root)
        XCTAssertEqual(failed, .notFound, "asked, and there was no answer")
        store.show(feed, rooms: [room])
        let answered = await activity.start(roomID: room, rootEventID: root)
        XCTAssertEqual(answered, .end)
    }

    /// 100 replies fetched, and the request for their total failed (ios#629): the first new one is not known,
    /// and the card keeps the number it had.
    func testWithoutATotalNobodyKnowsTheFirstNewReply() async {
        let activity = ChatThreadActivity.shared, room = "!no-total:test", root = "$\(UUID().uuidString)"
        let before = activity.fetchRepliers
        defer { activity.fetchRepliers = before }
        let log = (161...260).reversed().map {
            ChatThreadCount.Reply(senderID: "@b:test", date: Date(timeIntervalSince1970: TimeInterval($0)), eventID: "$\($0)")
        }
        activity.fetchRepliers = { _, _ in .init(senders: [], count: 260, log: log) }
        _ = await activity.start(roomID: room, rootEventID: root)
        activity.fetchRepliers = { _, _ in .init(senders: [], count: 100, log: log, isCounted: false) }
        let start = await activity.start(roomID: room, rootEventID: root)
        XCTAssertEqual(start, .notFound)
        XCTAssertEqual(activity.thread(roomID: room, rootEventID: root)?.serverReplies, 260)
    }

    /// A thread whose only reply was deleted: the thread list can have named that reply's sender
    /// before the server says there is none. The sender goes too, or the card reads "1 Antwort"
    /// for good (`ChatThreadCount.replies`: never fewer than the repliers beside it).
    func testAThreadWithoutRepliesHasNoRepliers() async throws {
        let activity = ChatThreadActivity.shared
        let before = activity.fetchRepliers
        defer { activity.fetchRepliers = before }
        let room = "!emptied:test", root = "$\(UUID().uuidString)"
        let key = ChatThreadActivity.key(room, root)
        var threads = activity.threads
        threads[key] = .init(replies: 1, lastReply: .now, latestIsOwn: true, repliers: [TimelineItemSender(id: "@anna:test")])
        activity.update(threads, unreadInvolved: 0)
        activity.fetchRepliers = { _, _ in .init(senders: [], count: 0, log: []) }
        activity.loadRepliers(roomID: room, rootEventID: root, hint: 1)
        for _ in 0..<50 where activity.threads[key]?.serverReplies == nil { try await Task.sleep(for: .milliseconds(20)) }
        let thread = try XCTUnwrap(activity.threads[key])
        XCTAssertEqual(thread.serverReplies, 0)
        XCTAssertEqual(ChatThreadCount.replies(server: thread.serverReplies, timeline: 1, repliers: thread.repliers.count), 0)
        // The thread list names the deleted reply's sender again.
        activity.update(threads, unreadInvolved: 0)
        XCTAssertEqual(activity.threads[key]?.repliers, [])
        XCTAssertEqual(activity.threads[key]?.serverReplies, 0)
    }

    /// After a start the thread list fills room by room, and each step tells only the threads it has
    /// so far. The server's answer for a card on screen stays through that: the card asks only once.
    func testTheServersAnswerOutlivesAListThatStillFills() async throws {
        let activity = ChatThreadActivity.shared
        let before = activity.fetchRepliers
        defer { activity.fetchRepliers = before }
        let room = "!filling:test", root = "$\(UUID().uuidString)"
        let key = ChatThreadActivity.key(room, root)
        activity.fetchRepliers = { _, _ in .init(senders: [], count: 0, log: []) }
        activity.loadRepliers(roomID: room, rootEventID: root, hint: 1)
        for _ in 0..<50 where activity.threads[key]?.serverReplies == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(activity.threads[key]?.serverReplies, 0)
        activity.update([:], unreadInvolved: 0)
        XCTAssertEqual(activity.threads[key]?.serverReplies, 0, "the list knows nothing of it yet")
        // Then its room comes, still with the reply that was deleted.
        activity.update([key: .init(replies: 1, lastReply: .now, latestIsOwn: true, repliers: [TimelineItemSender(id: "@anna:test")])], unreadInvolved: 0)
        let thread = try XCTUnwrap(activity.threads[key])
        XCTAssertEqual(ChatThreadCount.replies(server: thread.serverReplies, timeline: 1, repliers: thread.repliers.count), 0)
    }

    /// An answer still on its way at a sign-out does not reach the next account.
    func testAnAnswerFromBeforeASignOutIsDropped() async throws {
        let activity = ChatThreadActivity.shared
        let before = (activity.fetchRepliers, activity.ownUserID)
        defer { activity.fetchRepliers = before.0; activity.ownUserID = before.1 }
        let room = "!signout:test", root = "$\(UUID().uuidString)"
        let asked = expectation(description: "asked"), answered = expectation(description: "answered")
        var answer: CheckedContinuation<Void, Never>?
        activity.fetchRepliers = { _, _ in
            await withCheckedContinuation { answer = $0; asked.fulfill() }
            answered.fulfill()
            return .init(senders: [], count: 3, log: [])
        }
        activity.loadRepliers(roomID: room, rootEventID: root, hint: 1)
        await fulfillment(of: [asked], timeout: 5)
        activity.reset()
        answer?.resume()
        await fulfillment(of: [answered], timeout: 5)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(activity.thread(roomID: room, rootEventID: root))
    }

    /// Replies whose senders the answer does not name: the ones known stay.
    func testRepliersStayWhileThereAreReplies() async throws {
        let activity = ChatThreadActivity.shared
        let before = activity.fetchRepliers
        defer { activity.fetchRepliers = before }
        let room = "!unnamed:test", root = "$\(UUID().uuidString)"
        let key = ChatThreadActivity.key(room, root), anna = TimelineItemSender(id: "@anna:test")
        var threads = activity.threads
        threads[key] = .init(replies: 2, lastReply: .now, latestIsOwn: true, repliers: [anna])
        activity.update(threads, unreadInvolved: 0)
        activity.fetchRepliers = { _, _ in .init(senders: [], count: 2, log: []) }
        activity.loadRepliers(roomID: room, rootEventID: root, hint: 2)
        for _ in 0..<50 where activity.threads[key]?.serverReplies == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(activity.threads[key]?.serverReplies, 2)
        XCTAssertEqual(activity.threads[key]?.repliers, [anna])
    }

    /// C2, C10: once the server has answered, the row's mark is the rule's, whoever's thread it is,
    /// and "Gelesen" is offered for it.
    func testTheRulesAnswerMarksOthersThreadsToo() {
        let theirs = entry(latestIsOwn: false, isMine: false)
        XCTAssertEqual(ChatThreadSeen.mark(theirs), .none, "nothing known yet: only yours")
        defer { ChatNewsStore.shared.forget() }
        func reply(mention: Bool) -> [String: Any] {
            ["event_id": "$reply", "type": "m.room.message", "sender": "@b:test", "origin_server_ts": 5_000,
             "content": ["msgtype": "m.text", "body": "Antwort", "m.mentions": mention ? ["user_ids": ["@me:test"]] : [:],
                         "m.relates_to": ["rel_type": "m.thread", "event_id": theirs.rootEventID]]]
        }
        for (mention, mark) in [(false, ChatNews.Mark.dot), (true, .mentions(1))] {
            var feed = ChatNewsFeed(userID: "@me:test")
            feed.setReadBase(Date(timeIntervalSince1970: 1))
            let member: [String: Any] = ["event_id": "$join", "type": "m.room.member", "sender": "@me:test", "state_key": "@me:test",
                                         "origin_server_ts": 0, "content": ["membership": "join"]]
            _ = feed.sync(["rooms": [theirs.roomID: ["initial": true, "timeline": [reply(mention: mention)], "required_state": [member]]]])
            ChatNewsStore.shared.show(feed, rooms: [theirs.roomID])
            XCTAssertEqual(ChatThreadSeen.mark(theirs), mark)
            XCTAssertTrue(ChatThreadSeen.offersMarkRead(theirs))
        }
    }
}
