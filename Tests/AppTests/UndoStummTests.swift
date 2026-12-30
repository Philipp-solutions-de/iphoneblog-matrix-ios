import Combine
@testable import IBChatKit
import XCTest
@testable import iphoneblog

/// "Rückgängig" right after muting (ios#673, C61): everything is as it was before, and nothing is
/// read. The whole way, as the app wires it: the notice, the steps, their writes on a fake server,
/// the marks and the receipts. Event `$n` is from second n.
@MainActor
final class UndoStummTests: StepRulesTestCase {
    private typealias Gate = StepsModelTests.Gate
    private let anna = "@anna:x", thread = "$10"
    private let defaults = UserDefaults(suiteName: "UndoStummTests")! // swiftlint:disable:this force_unwrapping
    private var server: StepsWriterTests.Server!
    private var notice: ChatStepNotice!
    private var steps: ChatSteps!
    private var model: StepsModel!
    private var state: ReadState!
    private var store: ChatNewsStore!
    private var sender: ReadSender!
    private var feed: ChatNewsFeed!
    private var watch: AnyCancellable?
    private var hidden: Set<String> = []
    private var conversations: Set<String> = []
    private var roomMarked = false, markedThreads: Set<String> = [], counts: [String: Int] = [:]
    /// Runs before a thread goes into the hidden list or out of it.
    private var beforeHiding: (Bool) async -> Void = { _ in }
    private var sent: [String] = [], cleared: [String] = [], left: [String] = []

    /// What the reader sees of the room and its thread, and what the account holds for them.
    private struct Picture: Equatable {
        let room: ChatStep?, thread: ChatSteps.ThreadStep?, settings: ChatSteps.Settings?
        let roomMark: ChatNews.Mark?, threadMark: ChatNews.Mark?, threads: ChatNews.Mark?
        let newInRoom: Int?, newInThread: Int?
    }

    private var picture: Picture {
        store.refresh()
        return Picture(room: steps.room(room), thread: steps.thread(roomID: room, root: thread), settings: steps.settings,
                       roomMark: store.mark(roomID: room), threadMark: store.mark(roomID: room, root: thread), threads: store.threadsMark(in: [room]),
                       newInRoom: store.newCount(roomID: room, root: nil), newInThread: store.newCount(roomID: room, root: thread))
    }

    /// The room with a post, a second one, and a reply under the first: all new.
    override func setUp() async throws {
        StepsKept.forget(userID: me)
        defaults.removePersistentDomain(forName: "UndoStummTests")
        server = .init(rules: [:])
        ChatStepNotice.shared.dismiss()
        notice = ChatStepNotice()
        notice.announce = { _ in }
        notice.duration = { 600 }
        steps = ChatSteps(notice: notice)
        steps.dropPin = { _, _ in nil }
        state = ReadState(defaults: defaults)
        state.signIn(userID: me, receipts: { _, _ in [] }, eventTime: { _, _ in nil })
        store = ChatNewsStore(around: .init(readUpTo: { [unowned self] in state.readUpTo(roomID: $0, scope: $1) },
                                            steps: { [unowned self] in steps.settings }, serverCount: { [unowned self] in counts[$1 ?? $0] },
                                            isRoomMarked: { [unowned self] _ in roomMarked }, markedThreads: { [unowned self] _ in markedThreads }))
        sender = ReadSender(userID: me, store: store, state: state, defaults: defaults, send: { [unowned self] _, receipt, _ in
            sent.append(receipt.eventID)
        }, isRefused: { _ in false }, clearRoomMark: { [unowned self] in cleared.append($0) }, clearThreadMark: { [unowned self] in cleared.append($1) })
        feed = ChatNewsFeed(userID: me)
        feed.setReadBase(Date(timeIntervalSince1970: 5))
        let member: [String: Any] = ["event_id": "$0", "sender": me, "type": "m.room.member", "state_key": me, "origin_server_ts": 0,
                                     "content": ["membership": "join"]]
        _ = feed.sync(["rooms": [room: ["initial": true, "timeline": [event(10), event(20), event(21, in: 10)], "required_state": [member]]]])
        store.show(feed, rooms: [room])
    }

    override func tearDown() async throws {
        model?.detach()
        watch = nil
        StepsKept.forget(userID: me)
        defaults.removePersistentDomain(forName: "UndoStummTests")
    }

    private func event(_ n: Int, in root: Int? = nil) -> [String: Any] {
        var content: [String: Any] = ["body": "x"]
        if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": "$\(root)"] }
        return ["event_id": "$\(n)", "sender": anna, "type": "m.room.message", "origin_server_ts": n * 1000, "content": content]
    }

    /// The model on this server, wired to the marks as ChatSession does it.
    private func attach() {
        model = model ?? StepsModel(steps: steps)
        model.beforeLeavingStumm = { [unowned self] room, root in
            left.append(root ?? room)
            await store.completeForLeavingStumm(roomID: room, root: root)
            await sender.offStumm(roomID: room, root: root)
        }
        let writer = StepsWriter(api: { [unowned self] method, path, body in
            try await server.call(method, path, body) { server.rules = self.apply([$0], to: server.rules) }
        }, userID: me, hidden: .init(set: { [unowned self] hide, room, root in
            await beforeHiding(hide)
            if hide { hidden.insert(ChatSteps.key(room, root)) } else { hidden.remove(ChatSteps.key(room, root)) }
            return true
        }), build: "test", now: { Date(timeIntervalSince1970: 1) })
        let conversations = conversations
        model.attach(host: .init(userID: me, oneRooms: { [unowned self] in conversations.isEmpty ? [room] : [] }, blogRoomID: { nil },
                                 conversations: { conversations }, hidden: { [unowned self] in hidden }, reloadHidden: {}), writer: writer)
    }

    private func start() async throws {
        attach()
        try await until("the first read") { self.steps.settings != nil }
        watch = steps.$settings.receive(on: DispatchQueue.main).sink { [unowned self] _ in store.refresh() }
        try await settle()
    }

    private func until(_ what: String, _ ok: @escaping () -> Bool) async throws {
        for _ in 0..<500 {
            if ok() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out waiting for \(what)")
    }

    /// Lets everything that can run, run.
    private func settle() async throws {
        for _ in 0..<30 { try await Task.sleep(nanoseconds: 5_000_000) }
    }

    /// The account's own entry: the rooms on Stumm and the threads let back in.
    private var stored: StepRules.StepsData {
        guard let data = server.account[StepRules.StepsData.type],
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .init() }
        return .init(object)
    }

    private func assertNothingRead(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(sent, [], "\(message): a receipt went out", file: file, line: line)
        XCTAssertEqual(ReadSender.stored(for: me, in: defaults).waiting, [], "\(message): a receipt waits", file: file, line: line)
        XCTAssertEqual(cleared, [], "\(message): a mark set by hand was taken away", file: file, line: line)
    }

    // MARK: As it was before

    func testC61ARoomUndoneRightAwayIsAsItWasBefore() async throws {
        try await start()
        let before = picture
        XCTAssertEqual(before.roomMark, .dot)
        XCTAssertEqual(before.threads, .dot)
        XCTAssertEqual(before.newInRoom, 2)
        XCTAssertEqual(before.newInThread, 1)

        steps.choose(.muted, roomID: room)
        try await until("the room on Stumm") { self.stored.rooms == [self.room] && self.server.rules["room"]?.count == 1 }
        try await settle()
        XCTAssertEqual(picture.roomMark, ChatNews.Mark.none)
        assertNothingRead("muting")

        notice.undo()
        try await until("the room off Stumm") { self.stored.rooms.isEmpty && self.server.rules["room"]?.isEmpty == true }
        try await settle()
        XCTAssertEqual(picture, before)
        assertNothingRead("Rückgängig")
    }

    func testC61AThreadUndoneRightAwayIsAsItWasBefore() async throws {
        try await start()
        let before = picture
        steps.choose(.muted, roomID: room, root: thread)
        try await until("the thread on Stumm") { !self.hidden.isEmpty }
        try await settle()
        XCTAssertEqual(picture.threadMark, ChatNews.Mark.none)
        XCTAssertEqual(picture.roomMark, .dot, "the room's own post is still new")
        assertNothingRead("muting")

        notice.undo()
        try await until("the thread off Stumm") { self.hidden.isEmpty }
        try await settle()
        XCTAssertEqual(picture, before)
        assertNothingRead("Rückgängig")
    }

    /// On Folgen with the server's numbers, and both marked "ungelesen" by hand.
    func testC61TheNumberAndTheMarksSetByHandAreAsBefore() async throws {
        server.rules["underride"] = [threadRule(room, thread), rule(StepRules.alle(room), notify: true), rule(StepRules.alleThreads(room), notify: true)]
        counts = [room: 2, thread: 1]
        (roomMarked, markedThreads) = (true, [thread])
        try await start()
        let before = picture
        XCTAssertEqual(before.room, .followed)
        XCTAssertEqual(before.thread?.step, .followed)
        XCTAssertEqual(before.roomMark, .mentions(3, others: true))

        steps.choose(.muted, roomID: room)
        try await until("the room on Stumm") { self.stored.rooms == [self.room] }
        try await settle()
        notice.undo()
        try await until("the room back on Folgen") { self.stored.rooms.isEmpty && self.server.rules["room"]?.isEmpty == true }
        try await settle()
        XCTAssertEqual(picture, before)
        assertNothingRead("Rückgängig on the room")

        steps.choose(.muted, roomID: room, root: thread)
        try await until("the thread on Stumm") { !self.hidden.isEmpty }
        try await settle()
        notice.undo()
        try await until("the thread back on Folgen") {
            self.hidden.isEmpty && self.server.rules["underride"]?.contains { StepRules.id($0) == StepRules.thread(self.room, self.thread) } == true
        }
        try await settle()
        XCTAssertEqual(picture, before)
        assertNothingRead("Rückgängig on the thread")
    }

    func testC61WhatCameInBetweenStaysNewToo() async throws {
        try await start()
        steps.choose(.muted, roomID: room)
        try await until("the room on Stumm") { self.stored.rooms == [self.room] }
        try await settle()
        _ = feed.sync(["rooms": [room: ["timeline": [event(30), event(31, in: 10)]]]])
        store.show(feed, rooms: [room])
        notice.undo()
        try await until("the room off Stumm") { self.stored.rooms.isEmpty && self.server.rules["room"]?.isEmpty == true }
        try await settle()
        XCTAssertEqual(picture.newInRoom, 3)
        XCTAssertEqual(picture.newInThread, 2)
        XCTAssertEqual(picture.roomMark, .dot)
        assertNothingRead("Rückgängig")
    }

    /// A thread let back in while its room is muted, muted again and undone: let back in as before.
    func testC61AThreadInAMutedRoomIsLetBackInAgain() async throws { try await undoneInAMutedRoom(.followed) }
    func testC61AThreadOnNormalInAMutedRoomIsLetBackInAgain() async throws { try await undoneInAMutedRoom(.normal) }

    private func undoneInAMutedRoom(_ step: ChatStep) async throws {
        let (before, rules) = try await letBackIn(step)
        XCTAssertEqual(before.thread, .init(step: step, throughRoom: false))
        steps.choose(.muted, roomID: room, root: thread)
        try await until("the thread back with its room") { self.stored.lifted.isEmpty }
        notice.undo()
        try await until("the thread let back in") { self.stored.lifted == [ChatSteps.key(self.room, self.thread)] }
        try await settle()
        XCTAssertEqual(ruleIDs, rules)
        XCTAssertEqual(picture, before)
        assertNothingRead("Rückgängig")
    }

    private var ruleIDs: [String: Set<String>] { server.rules.mapValues { Set($0.compactMap(StepRules.id)) } }

    /// The room on Stumm, its thread on another step in it.
    private func letBackIn(_ step: ChatStep = .followed) async throws -> (Picture, [String: Set<String>]) {
        try await start()
        steps.choose(.muted, roomID: room)
        try await until("the room on Stumm") { self.stored.rooms == [self.room] }
        steps.choose(step, roomID: room, root: thread)
        try await until("the thread let back in") { self.stored.lifted == [ChatSteps.key(self.room, self.thread)] }
        try await settle()
        XCTAssertEqual(picture.threadMark, .dot)
        return (picture, ruleIDs)
    }

    // MARK: Quick taps

    /// Mutes the room and holds the write that does it.
    private func muteHeld() async throws -> Gate {
        let write = Gate()
        server.before = { method, path in
            if method == "PUT", path.contains("/pushrules/global/room/") { await write.hold() }
        }
        steps.choose(.muted, roomID: room)
        try await until("the muting's write to be held") { write.isHolding }
        return write
    }

    /// "Rückgängig" while the muting is still on its way: it shows at once, and it is the last word on
    /// the server.
    func testC61UndoneWhileTheMutingIsStillWritten() async throws {
        try await start()
        let before = picture, write = try await muteHeld()
        notice.undo()
        try await settle()
        XCTAssertEqual(steps.room(room), .normal, "the undoing waits for the server")
        write.open()
        try await until("the muting's write to be through") { self.server.writes.contains { $0.hasPrefix("PUT") && $0.contains("/global/room/") } }
        try await settle()
        XCTAssertEqual(ruleIDs["room"] ?? [], [], "the server still has the room on Stumm")
        XCTAssertEqual(stored.rooms, [])
        XCTAssertEqual(picture, before)
        assertNothingRead("Rückgängig")
    }

    /// The same for a thread by itself, whose Stumm is the hidden list.
    func testC61AThreadUndoneWhileTheMutingIsStillWritten() async throws {
        try await start()
        let before = picture, write = Gate()
        beforeHiding = { if $0 { await write.hold() } }
        steps.choose(.muted, roomID: room, root: thread)
        try await until("the muting's write to be held") { write.isHolding }
        notice.undo()
        try await settle()
        write.open()
        try await settle()
        XCTAssertEqual(hidden, [], "the server still has the thread on Stumm")
        XCTAssertEqual(picture, before)
        assertNothingRead("Rückgängig")
    }

    /// And for one let back in while its room is muted.
    func testC61AThreadInAMutedRoomUndoneWhileTheMutingIsStillWritten() async throws {
        let (before, rules) = try await letBackIn(), write = Gate()
        server.before = { method, path in
            if method == "DELETE", path.contains("/pushrules/global/override/") { await write.hold() }
        }
        steps.choose(.muted, roomID: room, root: thread)
        try await until("the muting's write to be held") { write.isHolding }
        notice.undo()
        try await settle()
        write.open()
        try await settle()
        XCTAssertEqual(stored.lifted, [ChatSteps.key(room, thread)], "the server has the thread muted with its room")
        XCTAssertEqual(ruleIDs, rules)
        XCTAssertEqual(picture, before)
        assertNothingRead("Rückgängig")
    }

    /// The server refuses a muting that is undone already: nothing to say, and nothing on screen moves.
    func testARefusedMutingThatIsUndoneAlreadySaysNothing() async throws {
        for undoingFails in [false, true] {
            if undoingFails { model.detach() }
            try await start()
            let before = picture, write = try await muteHeld()
            server.fail = { method, path in
                undoingFails || (method == "PUT" && path.contains("/pushrules/global/room/")) ? StepsWriterTests.status(500) : nil
            }
            notice.undo()
            try await settle()
            var shown: [ChatStep] = []
            let steps = steps.$settings.compactMap { [room] in $0?.room(room) }.sink { shown.append($0) }
            write.open()
            try await settle()
            steps.cancel()
            XCTAssertEqual(Set(shown), [.normal], "the undoing fails too: \(undoingFails)")
            XCTAssertEqual(picture, before, "the undoing fails too: \(undoingFails)")
            XCTAssertNil(ChatStepNotice.shared.current, "the undoing fails too: \(undoingFails)")
            assertNothingRead("Rückgängig")
            (server.fail, server.before) = ({ _, _ in nil }, nil)
        }
    }

    /// The muting went through, the undoing did not: the room is on Stumm, and the reader is told.
    func testARefusedUndoingGoesBackToStummAndSaysSo() async throws {
        try await start()
        steps.choose(.muted, roomID: room)
        try await until("the room on Stumm") { self.stored.rooms == [self.room] && self.server.rules["room"]?.count == 1 }
        try await settle()
        server.fail = { method, _ in method == "DELETE" ? StepsWriterTests.status(500) : nil }
        notice.undo()
        try await until("the word that it failed") { ChatStepNotice.shared.current?.text == ChatStepNotice.failedText }
        try await settle()
        XCTAssertEqual(steps.room(room), .muted)
        ChatStepNotice.shared.dismiss()
    }

    /// A write that hangs holds up the next one only so long.
    func testAWriteThatHangsDoesNotBlockTheNextForGood() async throws {
        try await start()
        model.longestWait = .milliseconds(100)
        let write = try await muteHeld()
        steps.choose(.followed, roomID: room, root: thread)
        try await until("the thread's own write") {
            self.server.rules["underride"]?.contains { StepRules.id($0) == StepRules.thread(self.room, self.thread) } == true
        }
        XCTAssertEqual(ruleIDs["room"] ?? [], [], "the muting is through, so nothing hung")
        write.open()
        try await settle()
        XCTAssertTrue(model.choosing.isEmpty, "finished ones are kept")
    }

    /// Signed out while an undoing waits for the muting: it is not written for the next account.
    func testAWaitingWriteEndsWithTheSignOut() async throws {
        try await start()
        let write = try await muteHeld()
        notice.undo()
        try await settle()
        model.detach()
        XCTAssertTrue(model.choosing.isEmpty)
        try await start()
        let writes = server.writes.count
        server.before = nil
        write.open()
        try await settle()
        // The held call itself, and what that muting still sends.
        XCTAssertFalse(server.writes.dropFirst(writes).contains { $0.hasPrefix("DELETE") }, "\(server.writes)")
    }

    /// Signed out while a muting is written, and it fails after the next sign-in: that one's steps stay
    /// as they are, nothing is said, and its own read is shown.
    func testARefusalAfterTheSignOutDoesNotTouchTheNextAccount() async throws {
        try await start()
        let write = try await muteHeld()
        model.detach()
        watch = nil
        steps.reset()
        server.rules = ["underride": [rule(StepRules.alle(room), notify: true), rule(StepRules.alleThreads(room), notify: true), threadRule(room, thread)]]
        server.account = [:]
        server.fail = { method, path in
            method == "PUT" && path.contains("/pushrules/global/room/") ? StepsWriterTests.status(500) : nil
        }
        // What the phone knew of the next account; that it follows the thread too only its server says.
        StepsKept.save(.init(rooms: [room: .followed]), userID: me)
        attach()
        try await settle()
        XCTAssertEqual(steps.room(room), .followed)
        var shown: [ChatStep?] = []
        let watching = steps.$settings.sink { [room] in shown.append($0?.room(room)) }
        write.open()
        try await until("the next account's own read") { self.steps.thread(roomID: self.room, root: self.thread)?.step == .followed }
        try await settle()
        watching.cancel()
        XCTAssertEqual(Set(shown), [.followed])
        XCTAssertNil(ChatStepNotice.shared.current)
    }

    /// Off Stumm on purpose waits for older posts before the step shows. Signed out and in again
    /// meanwhile, it does not show for the next account.
    func testLeavingStummThatWaitsThroughASignOutDoesNotTouchTheNextAccount() async throws {
        try await start()
        steps.choose(.muted, roomID: room)
        try await until("the room on Stumm") { self.stored.rooms == [self.room] && self.server.rules["room"]?.count == 1 }
        try await settle()
        let older = Gate()
        model.beforeLeavingStumm = { _, _ in await older.hold() }
        steps.choose(.normal, roomID: room)
        try await until("the wait for older posts") { older.isHolding }
        model.detach()
        watch = nil
        steps.reset()
        // The next account has the room on Stumm too.
        attach()
        try await settle()
        XCTAssertEqual(steps.room(room), .muted)
        var shown: [ChatStep?] = []
        let watching = steps.$settings.sink { [room] in shown.append($0?.room(room)) }
        let writes = server.writes
        older.open()
        try await settle()
        watching.cancel()
        XCTAssertEqual(Set(shown), [.muted])
        XCTAssertEqual(server.writes, writes, "written for the next account")
        XCTAssertNotNil(steps.actions?.restoreEarlier, "the next account's own read is not shown")
    }

    // MARK: What stays as it is

    /// Off Stumm on purpose, what came meanwhile is read first: also right after an undoing, and
    /// also within the notice's seconds.
    func testC61OffStummWithoutTheNoticeStillReads() async throws {
        try await start()
        steps.choose(.muted, roomID: room)
        try await until("the room on Stumm") { self.stored.rooms == [self.room] }
        notice.undo()
        try await until("the room off Stumm") { self.stored.rooms.isEmpty }
        try await settle()
        sent = []
        steps.choose(.muted, roomID: room)
        try await until("the room on Stumm again") { self.stored.rooms == [self.room] }
        try await settle()
        _ = feed.sync(["rooms": [room: ["timeline": [event(30)]]]])
        store.show(feed, rooms: [room])
        XCTAssertNotNil(notice.current)
        steps.choose(.normal, roomID: room)
        try await until("the room off Stumm on purpose") { self.stored.rooms.isEmpty && self.server.rules["room"]?.isEmpty == true }
        try await settle()
        XCTAssertEqual(Set(sent), ["$30", "$21"])
        XCTAssertEqual(picture.roomMark, ChatNews.Mark.none)
    }

    /// An undoing does not read a conversation of two either. Leaving Stumm later does, as before.
    func testAnUndoneConversationIsNotReadOnTheWayBack() async throws {
        conversations = [room]
        try await start()
        func mute() async throws {
            steps.choose(.muted, roomID: room)
            try await until("the conversation on Stumm") { StepRules.isMutedConversation(self.room, rules: self.server.rules) }
            try await settle()
        }
        func off() async throws {
            try await until("the conversation off Stumm") { !StepRules.isMutedConversation(self.room, rules: self.server.rules) }
            try await settle()
            XCTAssertEqual(steps.room(room), .followed)
        }
        try await mute()
        notice.undo()
        try await off()
        XCTAssertEqual(left, [], "the undoing read the conversation")
        try await mute()
        steps.choose(.followed, roomID: room)
        try await off()
        XCTAssertEqual(left, [room])
    }
}
