import Combine
import XCTest
@testable import IBChatKit
@testable import iphoneblog

/// StepsModel against the fake server of StepsWriterTests: a choice stays on screen while its
/// write is open. A read that started before it, or one that a write's own end starts while
/// another choice is still open, must not show an older step for a while.
@MainActor
final class StepsModelTests: StepRulesTestCase {
    typealias Server = StepsWriterTests.Server

    let other = "!zwei:iphoneblog.de"

    /// Holds a call until `open()`.
    @MainActor
    final class Gate {
        private var waiting: CheckedContinuation<Void, Never>?
        private(set) var isHolding = false
        private var isOpen = false

        func hold() async {
            guard !isOpen else { return }
            isHolding = true
            await withCheckedContinuation { waiting = $0 }
        }

        func open() {
            isOpen = true
            waiting?.resume()
            waiting = nil
        }
    }

    private var server: Server!
    private var steps: ChatSteps!
    private var model: StepsModel!
    private var shown: [ChatSteps.Settings] = []
    private var watch: AnyCancellable?
    /// The first read of the rules after it is set is the one held back.
    private var heldRead = false

    override func setUp() async throws {
        StepsKept.forget(userID: me)
        server = Server(rules: [:])
        steps = ChatSteps()
        model = StepsModel(steps: steps)
        let writer = StepsWriter(api: { [unowned self] method, path, body in
            try await server.call(method, path, body) { server.rules = self.apply([$0], to: server.rules) }
        }, userID: me, hidden: .init(set: { _, _, _ in true }), build: "test", now: { Date(timeIntervalSince1970: 1) })
        let rooms = [room, other]
        model.attach(host: .init(userID: me, oneRooms: { rooms }, blogRoomID: { nil }, hidden: { [] }, reloadHidden: {}),
                     writer: writer)
        try await until("the first read") { self.steps.settings != nil }
    }

    /// A second model, on its own server, for a start of its own.
    private func start(rules: StepRules.Rules, oneRooms: [String], blog: String?) async throws -> (StepsModel, ChatSteps, Server) {
        let server = Server(rules: rules), steps = ChatSteps(), model = StepsModel(steps: steps)
        let writer = StepsWriter(api: { [unowned self] method, path, body in
            try await server.call(method, path, body) { server.rules = self.apply([$0], to: server.rules) }
        }, userID: me, hidden: .init(set: { _, _, _ in true }), build: "test", now: { Date(timeIntervalSince1970: 1) })
        model.attach(host: .init(userID: me, oneRooms: { oneRooms }, blogRoomID: { blog }, hidden: { [] }, reloadHidden: {}),
                     writer: writer)
        try await until("the start's read") { steps.settings != nil }
        return (model, steps, server)
    }

    override func tearDown() async throws {
        model.detach()
        watch = nil
        StepsKept.forget(userID: me)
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

    /// Every value the controls see from now on (not the one there already).
    private func record() {
        shown = []
        watch = steps.$settings.dropFirst().compactMap(\.self).sink { [unowned self] in shown.append($0) }
    }

    private func isPushRules(_ method: String, _ path: String) -> Bool {
        method == "GET" && path == "/_matrix/client/v3/pushrules/"
    }

    /// A put of `room`'s push rule.
    private func isRoomRule(_ method: String, _ path: String, _ room: String) -> Bool {
        method == "PUT" && (path.removingPercentEncoding ?? path).contains("/pushrules/global/room/\(room)")
    }

    /// The reported case: a read under way when the member taps Stumm comes back with the old
    /// rules while the write is still open, and then after it.
    func testAReadFromBeforeAChoiceNeverShowsTheOldStep() async throws {
        let read = Gate(), write = Gate()
        server.before = { [unowned self] method, path in
            if isPushRules(method, path), !heldRead { heldRead = true; await read.hold() }
            if isRoomRule(method, path, room) { await write.hold() }
        }
        model.refresh()
        try await until("the read to be held") { read.isHolding }
        record()
        steps.actions?.setRoom(room, .muted, false)
        try await until("the write to be held") { write.isHolding }
        XCTAssertEqual(steps.settings?.room(room), .muted, "the choice does not show at once")

        read.open()
        try await settle()
        XCTAssertEqual(steps.settings?.room(room), .muted, "the read from before the choice put the old step back")

        write.open()
        try await until("the server to have the step") { self.server.rules["room"]?.contains { StepRules.id($0) == self.room } == true }
        try await settle()
        XCTAssertEqual(shown.map { $0.room(room) }.filter { $0 != .muted }, [], "the step left the chosen one: \(shown.map { $0.room(room) })")
        XCTAssertEqual(steps.settings?.room(room), .muted)
    }

    /// Two choices in a row: the first one's end must not show the state before the second.
    func testTheFirstOfTwoChoicesDoesNotUndoTheSecondOnScreen() async throws {
        let second = Gate()
        server.before = { [unowned self] method, path in
            if isRoomRule(method, path, other) { await second.hold() }
        }
        record()
        steps.actions?.setRoom(room, .muted, false)
        steps.actions?.setRoom(other, .muted, false)
        try await until("the second write to be held") { second.isHolding }
        try await until("the first write through") { self.server.rules["room"]?.contains { StepRules.id($0) == self.room } == true }
        try await settle()
        XCTAssertEqual(steps.settings?.room(other), .muted, "the first one's end showed the second one undone")

        second.open()
        try await until("the second write through") { self.server.rules["room"]?.contains { StepRules.id($0) == self.other } == true }
        try await settle()
        XCTAssertEqual(steps.settings?.room(room), .muted)
        XCTAssertEqual(steps.settings?.room(other), .muted)
        let afterBoth = shown.drop { $0.room(other) != .muted }
        XCTAssertEqual(afterBoth.filter { $0.room(room) != .muted || $0.room(other) != .muted }.count, 0,
                       "a step left the chosen one: \(shown.map { [$0.room(room), $0.room(other)] })")
    }

    /// A choice the server refuses goes back, and only that one: another still open stays.
    func testARefusedChoiceGoesBackAloneWhileAnotherIsOpen() async throws {
        let second = Gate()
        server.before = { [unowned self] method, path in
            if isRoomRule(method, path, other) { await second.hold() }
        }
        server.fail = { [unowned self] method, path in
            isRoomRule(method, path, room) ? StepsWriterTests.status(500) : nil
        }
        steps.actions?.setRoom(room, .muted, false)
        steps.actions?.setRoom(other, .muted, false)
        try await until("the second write to be held") { second.isHolding }
        try await until("the refused one to go back") { self.steps.settings?.room(self.room) == .normal }
        XCTAssertEqual(steps.settings?.room(other), .muted, "the refusal took the other choice back too")

        second.open()
        try await until("the second write through") { self.server.rules["room"]?.contains { StepRules.id($0) == self.other } == true }
        try await settle()
        XCTAssertEqual(steps.settings?.room(room), .normal)
        XCTAssertEqual(steps.settings?.room(other), .muted)
    }

    // MARK: Conversations of two (hub#234)

    private let talk = "!talk:iphoneblog.de", talkB = "!talk2:iphoneblog.de"

    /// Two conversations on Folgen, with a notice that stays until the test takes it away, and what
    /// was read, and why. The chat views do not know them (`ChatConversations`), as when the room list
    /// is behind; that list is also the running app's own, which sets it while the tests run.
    @MainActor
    private final class Talks {
        let server = Server(rules: [:]), notice = ChatStepNotice()
        lazy var steps = ChatSteps(notice: notice)
        lazy var model = StepsModel(steps: steps)
        var read: [String] = []

        func isMuted(_ room: String) -> Bool { StepRules.isMutedConversation(room, rules: server.rules) }
    }

    private func talks() async throws -> Talks {
        StepsKept.forget(userID: me)
        let all = Talks()
        addTeardownBlock { @MainActor in all.model.detach() }
        all.notice.announce = { _ in }
        all.notice.duration = { 60 }
        all.model.mutesConversation = { [unowned all] in all.read.append("stumm \($0)") }
        all.model.beforeLeavingStumm = { [unowned all] room, _ in all.read.append("off \(room)") }
        let writer = StepsWriter(api: { [unowned self, unowned all] method, path, body in
            try await all.server.call(method, path, body) { all.server.rules = self.apply([$0], to: all.server.rules) }
        }, userID: me, hidden: .init(set: { _, _, _ in true }), build: "test", now: { Date(timeIntervalSince1970: 1) })
        let ones = [room], both: Set<String> = [talk, talkB]
        all.model.attach(host: .init(userID: me, oneRooms: { ones }, blogRoomID: { nil }, conversations: { both },
                                     hidden: { [] }, reloadHidden: {}), writer: writer)
        try await until("the start's read") { all.steps.settings != nil }
        return all
    }

    /// On Folgen without a rule; Stumm writes the one rule, and touches neither `steps.rooms` nor
    /// #one's rules. It is read once "Rückgängig" is off the screen (C125), not before.
    func testAConversationHasTwoStepsOfItsOwn() async throws {
        let all = try await talks(), server = all.server, steps = all.steps
        XCTAssertEqual(steps.settings?.room(talk), .followed)
        XCTAssertEqual(steps.settings?.room(room), .normal)

        steps.choose(.muted, roomID: talk)
        try await until("the rule") { all.isMuted(self.talk) }
        try await settle()
        XCTAssertEqual(all.notice.current?.text, ChatStepNotice.conversationText)
        XCTAssertEqual(all.read, [], "read while \"Rückgängig\" is on offer")
        XCTAssertEqual(steps.settings?.room(talk), .muted)
        XCTAssertEqual(server.rules.mapValues(\.count).filter { $0.value > 0 }, ["override": 1])
        XCTAssertNil(server.account[StepRules.StepsData.type])
        all.notice.dismiss()
        try await until("the reading") { !all.read.isEmpty }
        XCTAssertEqual(all.read, ["stumm \(talk)"])

        steps.choose(.followed, roomID: talk)
        try await until("the rule to go") { !all.isMuted(self.talk) }
        try await settle()
        XCTAssertEqual(steps.settings?.room(talk), .followed)
        XCTAssertEqual(all.read, ["stumm \(talk)", "off \(talk)"], "off Stumm is the counting's own reading (C61)")
    }

    func testTheNoticeEndsByItself() async throws {
        let all = try await talks()
        all.notice.duration = { 0.05 }
        all.steps.choose(.muted, roomID: talk)
        try await until("the reading") { all.read == ["stumm \(self.talk)"] }
        XCTAssertNil(all.notice.current)
        XCTAssertTrue(all.isMuted(talk), "read before the server had the step")
    }

    /// "Rückgängig" reads nothing, neither as Stumm nor as leaving it.
    func testAConversationMutedByMistakeStaysUnread() async throws {
        let all = try await talks()
        all.steps.choose(.muted, roomID: talk)
        try await until("the rule") { all.isMuted(self.talk) }
        try await settle()
        all.notice.undo()
        try await until("the rule to go") { !all.isMuted(self.talk) }
        try await settle()
        XCTAssertEqual(all.steps.settings?.room(talk), .followed)
        XCTAssertEqual(all.read, [])
    }

    /// Taken back while the rule is still on its way: the rule must not land after that.
    func testTakenBackBeforeTheServerAnswered() async throws {
        let all = try await talks(), write = Gate()
        all.server.before = { method, path in
            if method == "PUT", path.contains("/pushrules/global/override/") { await write.hold() }
        }
        all.steps.choose(.muted, roomID: talk)
        try await until("the write to be held") { write.isHolding }
        all.notice.undo()
        try await until("the old step on screen") { all.steps.settings?.room(self.talk) == .followed }
        try await settle()
        write.open()
        try await settle()
        try await until("the rule to go") { !all.isMuted(self.talk) }
        try await settle()
        XCTAssertFalse(all.isMuted(talk), "muted on the server after \"Rückgängig\"")
        XCTAssertEqual(all.steps.settings?.room(talk), .followed)
        XCTAssertEqual(all.read, [])
    }

    /// The server says no, before or after the notice went: nothing is muted, so nothing is read.
    func testAStepTheServerRefusesReadsNothing() async throws {
        let all = try await talks(), write = Gate()
        all.server.before = { method, _ in if method == "PUT" { await write.hold() } }
        all.server.fail = { method, _ in method == "PUT" ? StepsWriterTests.status(500) : nil }
        all.steps.choose(.muted, roomID: talk)
        try await until("the write to be held") { write.isHolding }
        all.notice.dismiss()
        try await settle()
        XCTAssertEqual(all.read, [], "read before the server had the step")
        write.open()
        try await until("the refused step to go back") { all.steps.settings?.room(self.talk) == .followed }
        try await settle()
        XCTAssertEqual(all.read, [])
    }

    /// The next choice takes the notice away, and with it the way back.
    func testTheNextNoticeSettlesTheOneBefore() async throws {
        let all = try await talks()
        all.steps.choose(.muted, roomID: talk)
        all.steps.choose(.muted, roomID: talkB)
        try await until("the reading") { !all.read.isEmpty }
        try await settle()
        XCTAssertEqual(all.read, ["stumm \(talk)"])
        all.notice.undo()
        try await until("the second's rule to go") { !all.isMuted(self.talkB) }
        try await settle()
        XCTAssertEqual(all.read, ["stumm \(talk)"])
        XCTAssertEqual(all.steps.settings?.room(talk), .muted)
    }

    /// Signed out after the notice went, with the step still on its way: not for the next account.
    func testSigningOutBeforeTheServerAnsweredReadsNothing() async throws {
        let all = try await talks(), write = Gate()
        all.server.before = { method, _ in if method == "PUT" { await write.hold() } }
        all.steps.choose(.muted, roomID: talk)
        try await until("the write to be held") { write.isHolding }
        all.notice.dismiss()
        try await settle()
        all.model.detach()
        write.open()
        try await settle()
        XCTAssertEqual(all.read, [])
    }

    /// Signed out with the notice still there: nothing goes out for the account that left.
    func testSigningOutReadsNothing() async throws {
        let all = try await talks()
        all.steps.choose(.muted, roomID: talk)
        try await until("the rule") { all.isMuted(self.talk) }
        all.steps.reset()
        try await settle()
        XCTAssertEqual(all.read, [])
    }

    /// A model of its own whose rooms can change; `reads` counts the reads of the rules.
    private final class Growing {
        var rooms: [String]
        var reads = 0
        init(_ rooms: [String]) { self.rooms = rooms }
    }

    private func growing(_ rooms: Growing, rules: StepRules.Rules) -> (StepsModel, ChatSteps, Server) {
        StepsKept.forget(userID: me) // What setUp's model kept would show before the first read.
        let server = Server(rules: rules), steps = ChatSteps(), model = StepsModel(steps: steps)
        model.roomsSettle = .milliseconds(50)
        let writer = StepsWriter(api: { [unowned self] method, path, body in
            if isPushRules(method, path) { rooms.reads += 1 }
            return try await server.call(method, path, body) { server.rules = self.apply([$0], to: server.rules) }
        }, userID: me, hidden: .init(set: { _, _, _ in true }), build: "test", now: { Date(timeIntervalSince1970: 1) })
        model.attach(host: .init(userID: me, oneRooms: { rooms.rooms }, blogRoomID: { nil }, hidden: { [] }, reloadHidden: {}), writer: writer)
        return (model, steps, server)
    }

    /// A room on Folgen that arrives after the rules were read: its step is there at once, not only
    /// after the next read. An older version's "Aus" on a room that arrives is repaired once, however
    /// often the rooms change.
    func testARoomThatArrivesLaterHasItsStepAndIsRepairedOnce() async throws {
        let rooms = Growing([room]), off = "!aus:iphoneblog.de"
        let (model, steps, server) = growing(rooms, rules: ["room": [rule(other, notify: true)], "override": [rule(off, notify: false)]])
        defer { model.detach() }
        try await until("the first read") { steps.settings != nil }
        try await settle()
        let before = server.writes
        rooms.rooms = [room, other, off]
        model.roomsChanged()
        XCTAssertEqual(steps.settings?.room(other), .followed)
        XCTAssertEqual(steps.settings?.room(off), .muted)
        try await until("the repair") { server.writes.count > before.count }
        try await settle()
        XCTAssertEqual(steps.settings?.room(other), .followed)
        let repaired = server.writes
        rooms.rooms = [room, other, off, "!drei:iphoneblog.de"]
        model.roomsChanged()
        try await settle()
        XCTAssertEqual(server.writes, repaired, "written again for a room that was fine")
    }

    /// The start's read fails, as while the app's own requests pause after an error: it is asked
    /// again until it is answered. The steps never came before (ios#578).
    func testTheStartsReadIsAskedAgainUntilItIsAnswered() async throws {
        let rooms = Growing([room])
        let (model, steps, server) = growing(rooms, rules: ["override": [rule(room, notify: false)]])
        defer { model.detach() }
        model.firstReadPause = .milliseconds(20)
        server.fail = { [unowned self] method, path in
            isPushRules(method, path) && rooms.reads < 4 ? StepsWriterTests.status(500) : nil
        }
        try await until("the step after the failed reads") { steps.settings?.room(self.room) == .muted }
        XCTAssertGreaterThanOrEqual(rooms.reads, 4)
    }

    /// Rooms in a burst while the first read is under way: that read ends, nothing is shown or kept
    /// before it, and one more read follows for all of them.
    func testABurstOfRoomsNeitherStopsTheFirstReadNorReadsForEach() async throws {
        let rooms = Growing([room]), read = Gate()
        let (model, steps, server) = growing(rooms, rules: ["override": [rule(room, notify: false)]])
        defer { model.detach() }
        server.before = { [unowned self] (method: String, path: String) async -> Void in
            if isPushRules(method, path) { await read.hold() }
        }
        try await until("the first read to be held") { read.isHolding }
        for id in ["!a:x", "!b:x", "!c:x"] {
            rooms.rooms.append(id)
            model.roomsChanged()
        }
        try await settle()
        XCTAssertNil(steps.settings, "steps from before the first read")
        XCTAssertNil(StepsKept.load(userID: me), "steps kept from before the first read")
        XCTAssertEqual(rooms.reads, 1, "the running read was replaced")
        let first = rooms.reads
        read.open()
        try await until("the first read's steps") { steps.settings?.room(self.room) == .muted }
        try await settle()
        let settled = rooms.reads
        XCTAssertGreaterThan(settled, first)
        try await settle()
        XCTAssertEqual(rooms.reads, settled, "it keeps reading")
    }

    /// A room that arrives while a choice's write is open: no read of its own beside the write.
    func testARoomThatArrivesDuringAWriteWaitsForItsEnd() async throws {
        let rooms = Growing([room]), write = Gate()
        let (model, steps, server) = growing(rooms, rules: [:])
        defer { model.detach() }
        try await until("the first read") { steps.settings != nil }
        try await settle()
        server.before = { [unowned self] (method: String, path: String) async -> Void in
            if isRoomRule(method, path, room) { await write.hold() }
        }
        steps.actions?.setRoom(room, .muted, false)
        try await until("the write to be held") { write.isHolding }
        let reads = rooms.reads
        rooms.rooms = [room, other]
        model.roomsChanged()
        try await settle()
        XCTAssertEqual(rooms.reads, reads, "a read beside the open write")
        XCTAssertEqual(steps.settings?.room(room), .muted)
        write.open()
        try await until("the read at the write's end") { rooms.reads > reads }
        try await settle()
        XCTAssertEqual(steps.settings?.room(room), .muted)
    }

    func testRestoreTakesBackOnePlaceOnly() {
        let before = ChatSteps.Settings(rooms: [room: .followed], threads: [ChatSteps.key(other, root): .normal],
                                        lifted: [ChatSteps.key(room, "$a")])
        var now = ChatSteps.Settings(rooms: [room: .muted, other: .muted], threads: [ChatSteps.key(other, root): .followed],
                                     lifted: [ChatSteps.key(other, root)])
        StepsModel.restore((room, nil), from: before, into: &now)
        XCTAssertEqual(now.rooms, [room: .followed, other: .muted])
        XCTAssertEqual(now.lifted, [ChatSteps.key(room, "$a"), ChatSteps.key(other, root)])
        StepsModel.restore((other, root), from: before, into: &now)
        XCTAssertEqual(now.threads[ChatSteps.key(other, root)], .normal)
        XCTAssertEqual(now.lifted, [ChatSteps.key(room, "$a")])
    }

    // MARK: The Blog room

    func testTheBlogRoomIsNeverAmongTheRoomsWithAStep() {
        XCTAssertEqual(StepsModel.oneRooms(channels: [room, blog], one: [other, blog], blog: blog), [room, other].sorted())
        XCTAssertEqual(StepsModel.oneRooms(channels: [room], one: [blog], blog: blog), [room])
        XCTAssertEqual(StepsModel.oneRooms(channels: [room], one: [blog], blog: nil), [room, blog].sorted(), "without a Blog room known nothing is taken out")
    }

    /// The app's own silent rules on the Blog room (a `room` rule and an override) read as Stumm
    /// anywhere else; as a child of #one it still gets no step, and nothing is repaired on it.
    func testTheBlogRoomAsAChildOfOneWithASilentRuleGetsNoStep() async throws {
        let silent: StepRules.Rules = ["override": [rule(blog, notify: false)], "room": [rule(blog, notify: false)]]
        let rooms = StepsModel.oneRooms(channels: [room], one: [room, blog], blog: blog)
        let (started, shown, server) = try await start(rules: silent, oneRooms: rooms, blog: blog)
        defer { started.detach() }
        try await settle()
        XCTAssertNil(shown.settings?.rooms[blog], "the Blog room got a step")
        XCTAssertEqual(shown.settings?.room(blog), .normal)
        XCTAssertFalse(server.writes.contains { ($0.removingPercentEncoding ?? $0).contains(blog) }, "the start wrote on the Blog room: \(server.writes)")
    }
}
