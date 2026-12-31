import Combine
@testable import IBChatKit
@testable import iphoneblog
import MatrixRustSDK
import XCTest

/// The rows of hub#203's table that need the part which fills in replies (ReadingRuleTableTests has the
/// others): the real ChatMissingReplies and the real rule. Only the server, the timelines and the
/// screen are stand-ins. Replies 1 to 100 are read; a screen shows ten.
@MainActor
final class MissingRepliesReadingTests: XCTestCase {
    private let room = "!rows-\(UUID().uuidString):test", root = "$root"
    private var place: ChatNewsStore.Place { .init(roomID: room, root: root) }
    private var own = Provider(), server = Server(), state = Reads()
    private var replies: ChatMissingReplies?
    private var before: ChatReadStateProviding?
    /// Up to here the look has read.
    private var read = 0

    override func setUp() async throws {
        try await super.setUp()
        before = ChatKitReadState.current
        ChatKitReadState.current = state
        let server = server
        ChatThreadActivity.shared.fetchRepliers = { _, _ in await server.list() }
    }

    override func tearDown() async throws {
        replies?.close()
        replies = nil
        ChatVisits.shared.close(place)
        ChatMissingReplies.reset()
        ChatThreadActivity.shared.reset()
        ChatNewsStore.shared.forget()
        ChatKitReadState.current = before
        try await super.tearDown()
    }

    /// A9: only the last new replies are there, and the server says nothing.
    func testA9NothingIsReadWhileTheServerIsSilent() async {
        server.answer = .silent
        open(141...160, at: .end)
        await rest()
        XCTAssertEqual(hold, .wait)
        XCTAssertEqual(read, 0)
        tug()
        XCTAssertEqual(read, 0, "a tug reads")
    }

    /// A9, then B2 and B6: the server refuses, the place is unknown.
    func testA9NothingIsReadAfterARefusal() async {
        server.answer = .refused
        open(141...160, at: .end)
        await until("the refusal") { self.hold == .cannotTell }
        look()
        XCTAssertEqual(rule?.arrival, .fallback)
        tug()
        XCTAssertEqual(read, 0, "a tug reads")
        upAndBack()
        XCTAssertEqual(read, 160, "the reader's own way to the end does not read")
    }

    // MARK: The line that says so (ios#640)

    private var line: ChatMissingRepliesLines.Line? { ChatMissingRepliesLines.shared.lines[place] }

    /// Slow is not refused.
    func testNoLineWhileTheServerIsOnlySlow() async {
        server.answer = .silent
        open(141...160, at: .end)
        await rest()
        XCTAssertNil(line)
        server.answer = .names(1...160)
        await until("the answer") { self.hold == .no }
        await rest()
        XCTAssertNil(line)
    }

    /// Nothing is missing, so nothing is said, whatever the server refuses.
    func testNoLineInAThreadWithoutAGap() async {
        server.answer = .refused
        open(81...103, at: .end)
        await until("the second refusal") { self.server.asked > 1 }
        await rest()
        XCTAssertNil(line)
    }

    /// Refused: the line at the gap. "Nochmal" asks at once and once, and changes nothing about what is read.
    /// With the replies the line goes.
    func testTheLineStaysUntilTheRepliesAreThere() async {
        server.answer = .refused
        open(141...160, at: .notFound)
        await until("the line") { self.line == .init(above: "$141", isAsking: false) }
        look()
        XCTAssertEqual(hold, .cannotTell)

        server.answer = .silent
        let asked = server.asked
        replies?.retry()
        await until("the question") { self.line?.isAsking == true && self.server.asked > asked }
        XCTAssertEqual(server.asked, asked + 1)
        replies?.retry()
        await rest()
        XCTAssertEqual(server.asked, asked + 1, "asked again before the answer")
        XCTAssertEqual(hold, .cannotTell, "\"Nochmal\" changes what may be read")
        XCTAssertEqual(read, 0)

        // The app's own tries go on.
        server.answer = .refused
        await until("the refusal") { self.line?.isAsking == false }
        await until("a try by itself") { self.server.asked > asked + 1 }

        // Reading on to the end brings nothing back.
        upAndBack()
        XCTAssertEqual(read, 160)
        own.show(141...161)
        XCTAssertEqual(line?.above, "$141", "the replies before are still missing")

        server.answer = .names(1...161)
        await until("no line") { self.line == nil }
    }

    /// Named, but refused: "Nochmal" gets them. The line goes with the last one missing.
    func testTheLineStandsAboveTheReplyAfterAHole() async {
        server.answer = .names(1...160)
        server.refusesRows = true
        open(Array(81...100) + Array(141...160), at: .end)
        await until("the line") { self.line == .init(above: "$141", isAsking: false) }

        server.refusesRows = false
        server.holdsRows = true
        replies?.retry()
        await until("the replies on their way") { self.server.isLoadingRows }
        XCTAssertEqual(line, .init(above: "$141", isAsking: true))
        server.holdsRows = false
        await until("no line") { self.line == nil }
        XCTAssertEqual(shown, Array(81...160))
    }

    /// As after a while away: the thread's own copy ends where it was read, the newest reply alone is
    /// filled in, because the list of threads names it. That list counts, and the count says that more came.
    func testTheLineStandsAboveTheOnlyReplyFilledIn() async {
        marksKnow([(100, 100), (160, 160)])
        server.rows.show([160])
        server.answer = .refused
        open(81...100, at: .notFound)
        await until("the line") { self.line == .init(above: "$160", isAsking: false) }
        XCTAssertEqual(shown, Array(81...100) + [160])
        look()
        XCTAssertEqual(hold, .cannotTell)
        XCTAssertEqual(read, 0)

        server.answer = .names(1...160)
        await until("no line") { self.line == nil }
        await until("the replies") { self.shown == Array(81...160) }
    }

    /// The one new reply is filled in, and nothing is missing.
    func testNoLineAboveTheOnlyNewReply() async {
        marksKnow([(100, 100), (101, 101)])
        server.rows.show([101])
        server.answer = .refused
        open(81...100, at: .notFound)
        await until("the second refusal") { self.shown.last == 101 && self.server.asked > 1 }
        await rest()
        XCTAssertNil(line)
    }

    /// Counted for the first time after the app's start: only a thread that is here from its first message
    /// on says what is missing. In a longer one older replies may come by scrolling back.
    func testTheFirstCountSaysItWhereTheThreadIsHereFromTheStart() async {
        marksKnow([(60, 160)])
        server.rows.show([160])
        server.answer = .refused
        open([0, 99, 100], at: .notFound)
        await until("the line") { self.line == .init(above: "$160", isAsking: false) }
    }

    func testNoLineAfterTheFirstCountOfALongerThread() async {
        marksKnow([(160, 160)])
        server.rows.show([160])
        server.answer = .refused
        open(81...100, at: .notFound)
        await until("the second refusal") { self.shown.last == 160 && self.server.asked > 1 }
        await rest()
        XCTAssertNil(line, "nobody knows whether one is missing")
    }

    /// The sync brought all of a thread's replies, only its first message is not here: that is no reply.
    func testNoLineWhenOnlyTheFirstMessageIsMissing() async {
        marksKnow([(3, 143)])
        server.answer = .refused
        open(141...143, at: .notFound)
        await until("the second refusal") { self.server.asked > 1 }
        await rest()
        XCTAssertNil(line)
    }

    func testTheLineGoesWithTheThread() async {
        server.answer = .refused
        open(141...160, at: .notFound)
        await until("the line") { self.line != nil }
        replies?.close()
        XCTAssertNil(line)
    }

    /// A5: at the end, more come than fit, and only the last of them: to the first, unread.
    func testA5ToTheFirstOfThoseThatCame() async {
        open(81...100, at: .end)
        await until("the first answer") { self.server.asked > 0 && self.hold == .no }
        await rest()
        look()
        XCTAssertEqual(rule?.isAtEnd, true)
        read = 0

        server.answer = .silent
        ChatNewsStore.shared.isBehind = true
        own.show(141...160)
        await rest()
        look()
        XCTAssertEqual(read, 0, "read before the server has named the others")
        server.answer = .names(1...160)
        await until("the first new reply") { self.rule?.target == "$101" }
        look()
        XCTAssertEqual(read, 0, "read on the way to it")
    }

    /// B13: the reader was at the end, then the missing replies are filled in: a new start.
    func testB13FilledInRepliesAreANewStart() async {
        server.answer = .refused
        open(81...100, at: .notFound)
        await rest()
        look()
        tug()
        let asked = server.asked
        server.holdsRows = true
        server.answer = .names(1...160)
        await until("the answer") { self.server.isLoadingRows && self.server.asked > asked }
        await rest()
        // On the way there, and not yet looked at.
        moveUpAndBack()
        XCTAssertEqual(rule?.wentToEnd(), true)
        server.holdsRows = false
        await until("the missing replies") { self.shown.last == 160 }
        XCTAssertEqual(rule?.wentToEnd(), false, "the way was made without them")
        look()
        tug()
        XCTAssertEqual(read, 0)
        upAndBack()
        XCTAssertEqual(read, 160, "a new way to the end does not read")
    }

    /// B14: the answer names the first new reply, and nobody touched the list: there.
    func testB14UntouchedGoesToTheFirstNewReply() async {
        server.answer = .refused
        open(141...160, at: .notFound)
        await until("the refusal") { self.hold == .cannotTell }
        look()
        server.answer = .names(1...160)
        await until("the first new reply") { self.rule?.target == "$101" }
        XCTAssertEqual(rule?.arrival, .readPosition)
        look()
        XCTAssertEqual(read, 0)
    }

    /// The reply is filled in, and the list has no row for it yet: the thread does not give its place up. It did when
    /// it looked just then, and stayed at the end with all the replies there.
    func testTheThreadWaitsForTheRowOfAReplyFilledIn() async {
        var hasRow = false, isThere = false
        server.answer = .refused
        open([0, 100, 160], at: .notFound)
        ChatVisits.shared.ways[place] = { [place] in
            ChatThreadPlace.load($0, of: place, isThere: { hasRow }, isComplete: { true }, older: { true }, then: { isThere = true })
        }
        await until("the second refusal") { self.server.asked > 1 }
        look()
        XCTAssertEqual(rule?.arrival, .fallback)
        server.answer = .names(1...160)
        await until("the replies") { self.shown.contains(101) }
        await rest()
        await rest()
        XCTAssertEqual(rule?.target, "$101", "given up while its row was on the way")
        XCTAssertFalse(isThere)
        hasRow = true
        await until("the first new reply") { isThere }
        XCTAssertEqual(read, 0)
    }

    /// One that nobody knows of is not waited for.
    func testTheThreadGivesUpAReplyThatIsNowhere() async {
        open(81...100, at: .end)
        await until("the answer") { self.hold == .no }
        ChatVisits.shared.goes(place, to: "$999", as: .readPosition)
        ChatThreadPlace.load("$999", of: place, isThere: { false }, isComplete: { true }, older: { true })
        await rest()
        XCTAssertNil(rule?.target)
        XCTAssertEqual(rule?.arrival, .fallback)
    }

    /// The thread stands at its first new reply, and those on screen are read before the server has
    /// answered: its answer names one further down, and the list stays. It went there, and eight new
    /// replies nobody had looked at yet were gone from the screen, read.
    func testReadingDoesNotMoveTheListOn() async {
        server.answer = .silent
        open(141...160, at: .at("$101"))
        _ = ChatVisits.shared.change(place) { $0.landed(on: "$101") }
        state.upTo = 108
        server.answer = .names(1...160)
        await until("the answer") { self.hold == .no }
        await rest()
        XCTAssertNil(rule?.target, "the list goes on by itself")
        XCTAssertEqual(ChatVisits.shared.visits[place]?.firstNew, "$101", "the Neu line has moved")
        XCTAssertEqual(rule?.arrival, .readPosition)
    }

    /// The same after a scroll: the list stays, and as before nothing more is read until the reader goes on.
    func testReadingOnAfterAScrollStaysAndReadsNothing() async {
        server.answer = .silent
        open(141...160, at: .at("$101"))
        _ = ChatVisits.shared.change(place) { $0.landed(on: "$101") }
        moveUpAndBack()
        state.upTo = 108
        server.answer = .names(1...160)
        await until("the answer") { self.hold == .no }
        await rest()
        XCTAssertNil(rule?.target, "the list was moved")
        XCTAssertEqual(rule?.arrival, .fallback)
    }

    /// Opened at the first new reply of those it knew, and the server names an earlier one: there.
    func testAnEarlierFirstNewReplyMovesTheList() async {
        server.answer = .silent
        open(141...160, at: .at("$141"))
        _ = ChatVisits.shared.change(place) { $0.landed(on: "$141") }
        server.answer = .names(1...160)
        await until("the first new reply") { self.rule?.target == "$101" }
    }

    /// B14, touched: the list stays, and what the reader did before says nothing.
    func testB14TouchedStays() async {
        server.answer = .refused
        open(141...160, at: .notFound)
        await until("the refusal") { self.hold == .cannotTell }
        look()
        tug()
        server.answer = .names(1...160)
        await until("the answer") { self.hold == .no }
        await rest()
        XCTAssertNil(rule?.target, "the list was moved")
        XCTAssertEqual(rule?.arrival, .fallback)
        look()
        tug()
        XCTAssertEqual(read, 0)
    }

    /// "Zum ersten Neuen" after a refusal (ios#626): the thread's own answer is enough for the tap. The marks
    /// still ask for other places, and tell nobody before they are through.
    func testTheTapGoesOnceTheThreadKnowsItsFirstNewReply() async {
        server.answer = .refused
        open(141...160, at: .notFound)
        await until("the refusal") { self.hold == .cannotTell }
        look()
        tug()
        let marks = Task { while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) } }
        var found: String?, isBack = false
        let tap = Task {
            found = await ChatReadStart.firstNew(in: place, while: marks)
            isBack = true
        }
        await rest()
        XCTAssertFalse(isBack, "nobody knows it yet")
        server.answer = .names(1...160)
        replies?.retry()
        await until("the first new reply") { isBack }
        XCTAssertEqual(found, "$101")
        XCTAssertEqual(read, 0, "the wait reads")
        marks.cancel()
        await tap.value
    }

    /// The marks are through and know nothing either: the tap ends, and the list stays.
    func testTheTapEndsWithTheMarksWhenNobodyKnows() async {
        server.answer = .refused
        open(141...160, at: .notFound)
        await until("the refusal") { self.hold == .cannotTell }
        look()
        let found = await ChatReadStart.firstNew(in: place, while: Task { })
        XCTAssertNil(found)
        XCTAssertEqual(rule?.arrival, .fallback)
        XCTAssertEqual(read, 0)
    }

    /// The marks still say "nothing new" from before the app was away. The reader touches the list, then the
    /// server names 60 new replies, and asked again it is silent (ios#628).
    func testWhatTheMarksKnewBeforeReadsNothing() async {
        marksKnowNothingNew()
        server.answer = .silent
        server.answersOnce = true
        open(81...100, at: .end)
        move(10)
        server.answer = .names(1...160)
        await until("the new replies") { self.shown.last == 160 && self.hold == .no }
        look()
        XCTAssertEqual(read, 0, "replies nobody has seen")
        XCTAssertEqual(rule?.arrival, .fallback, "Zum ersten Neuen shows")
        tug()
        XCTAssertEqual(read, 0, "a tug reads")
        upAndBack()
        XCTAssertEqual(read, 160, "the reader's own way to the end does not read")
    }

    /// The same with more than the server names at once: the first new one lies before those.
    func testWhatTheMarksKnewBeforeReadsNothingOfManyMore() async {
        marksKnowNothingNew()
        ChatNewsStore.shared.isBehind = true
        server.answer = .silent
        open(81...100, at: .end)
        move(10)
        server.answer = .names(1...260)
        await until("the new replies") { self.shown.last == 260 && self.hold == .no }
        look()
        XCTAssertEqual(read, 0, "replies nobody has seen")
        XCTAssertEqual(rule?.arrival, .fallback, "Zum ersten Neuen shows")
    }

    /// The thread is open and nobody was away. More than 100 new ones come at once, and the marks cannot be asked:
    /// their "nothing new" is older than the answer that names new ones (ios#630).
    func testWhatTheMarksKnowDoesNotCountOnceTheServerNamedNewReplies() async {
        marksKnowNothingNew()
        server.answer = .silent
        open(81...100, at: .end)
        move(10)
        server.answer = .names(1...260)
        await until("the new replies") { self.shown.last == 260 && self.hold == .no }
        look()
        XCTAssertEqual(read, 0, "replies nobody has seen")
        XCTAssertEqual(rule?.arrival, .fallback, "Zum ersten Neuen shows")
        upAndBack()
        XCTAssertEqual(read, 260, "the reader's own way to the end does not read")
    }

    /// Asked again the server is silent: the answer at hand says where the first new reply is (ios#620).
    func testOneAnswerIsEnoughToFindTheFirstNewReply() async {
        server.answersOnce = true
        server.answer = .names(1...160)
        open(141...160, at: .notFound)
        await until("the first new reply") { self.rule?.target == "$101" }
    }

    /// An answer that comes after a sign-out is not kept for the next account.
    func testAnAnswerAfterASignOutIsNotKept() async {
        server.answer = .silent
        open(141...160, at: .notFound)
        await until("the question") { self.server.asked > 0 }
        ChatThreadActivity.shared.reset()
        server.answer = .names(1...160)
        await rest()
        XCTAssertNil(ChatThreadActivity.shared.threads[ChatThreadActivity.key(room, root)])
        XCTAssertNil(rule?.target)
    }

    /// Filled in, and then their author is blocked: the timeline that brought it has it no more (ios#619).
    func testAFilledInReplyGoesWithItsBlockedAuthor() async {
        server.answer = .names(1...160)
        open(81...100, at: .notFound)
        await until("the replies") { self.shown == Array(81...160) }
        server.rows.show((1...160).filter { $0 != 150 })
        XCTAssertEqual(shown, (81...160).filter { $0 != 150 })
    }

    /// B15: the answer says that nothing is new.
    func testB15NothingNew() async {
        server.answer = .refused
        open(81...100, at: .notFound)
        await rest()
        look()
        XCTAssertEqual(rule?.arrival, .fallback)
        XCTAssertEqual(read, 0)
        server.answer = .names(1...100)
        await until("the answer") { self.rule?.arrival == .readPosition }
        look()
        XCTAssertEqual(read, 100)
    }

    /// B20: the end was read, still no answer, one more reply comes.
    func testB20OneMoreIsReadWithoutAnAnswer() async {
        await readTheEndWithoutAnAnswer()
        own.show(141...161)
        await rest()
        look()
        XCTAssertEqual(read, 161)
    }

    /// B16: the same, but the network was gone in between: who knows what else came (ios#583).
    func testB16ANewOutageAfterTheEndWasRead() async {
        await readTheEndWithoutAnAnswer()
        ChatNewsStore.shared.isBehind = true
        own.show(216...220)
        await until("the refusal") { self.hold == .cannotTell }
        look()
        XCTAssertEqual(rule?.arrival, .fallback)
        tug()
        XCTAssertEqual(read, 160, "the way to the end was used up")
        upAndBack()
        XCTAssertEqual(read, 220, "a new way to the end does not read")
    }

    /// B20, then B16: what came before the outage is read, what comes after it is not.
    func testB20OneMoreIsReadAndAfterAnOutageNothing() async {
        await readTheEndWithoutAnAnswer()
        own.show(141...161)
        await rest()
        look()
        XCTAssertEqual(read, 161)
        ChatNewsStore.shared.isBehind = true
        own.show(141...164)
        await until("the refusal") { self.hold == .cannotTell }
        look()
        tug()
        XCTAssertEqual(read, 161, "nobody knows what else came")
    }

    private func readTheEndWithoutAnAnswer() async {
        server.answer = .refused
        open(141...160, at: .notFound)
        await until("the refusal") { self.hold == .cannotTell }
        look()
        upAndBack()
        XCTAssertEqual(read, 160)
    }

    /// The marks as they were before the app went away: my own reply 100 is the thread's last.
    private func marksKnowNothingNew() {
        let time = Int(Reads.date(100).timeIntervalSince1970 * 1000)
        let mine: [String: Any] = ["event_id": "$100", "type": "m.room.message", "sender": "@me:test", "origin_server_ts": time,
                                   "content": ["msgtype": "m.text", "body": "Antwort", "m.relates_to": ["rel_type": "m.thread", "event_id": root]]]
        let member: [String: Any] = ["event_id": "$join", "type": "m.room.member", "sender": "@me:test", "state_key": "@me:test",
                                     "origin_server_ts": 0, "content": ["membership": "join"]]
        var feed = ChatNewsFeed(userID: "@me:test")
        feed.setReadBase(Date(timeIntervalSince1970: 1))
        _ = feed.sync(["rooms": [room: ["initial": true, "timeline": [mine], "required_state": [member]]]])
        ChatNewsStore.shared.show(feed, rooms: [room])
        XCTAssertEqual(ChatNewsStore.shared.opening(roomID: room, root: root), .end)
    }

    /// What the list of threads said, one answer after the other: all replies, and the newest one's number.
    private func marksKnow(_ answers: [(count: Int, newest: Int)]) {
        let member: [String: Any] = ["event_id": "$join", "type": "m.room.member", "sender": "@me:test", "state_key": "@me:test",
                                     "origin_server_ts": 0, "content": ["membership": "join"]]
        var feed = ChatNewsFeed(userID: "@me:test")
        feed.setReadBase(Date(timeIntervalSince1970: 1))
        _ = feed.sync(["rooms": [room: ["initial": true, "timeline": [[String: Any]](), "required_state": [member]]]])
        for answer in answers {
            let time = Int(Reads.date(answer.newest).timeIntervalSince1970 * 1000)
            let latest: [String: Any] = ["event_id": "$\(answer.newest)", "type": "m.room.message", "sender": "@anna:test", "origin_server_ts": time,
                                         "content": ["msgtype": "m.text", "body": "Antwort", "m.relates_to": ["rel_type": "m.thread", "event_id": root]]]
            _ = feed.threads(["chunk": [["event_id": root, "unsigned": ["m.relations": ["m.thread": ["count": answer.count, "latest_event": latest]]]]]], room: room)
        }
        ChatNewsStore.shared.show(feed, rooms: [room])
        XCTAssertEqual(ChatNewsStore.shared.rooms[room]?.threads.first?.counted?.replies, answers.last?.count)
    }

    // MARK: The screen

    private var rule: ChatVisitRule? { ChatVisits.shared.visits[place]?.rule }
    private var hold: ChatMissingRepliesRule.Hold { ChatMissingReplies.hold(place, reachedEnd: rule?.wentToEnd() == true || rule?.followsEnd == true) }
    private var shown: [Int] { (replies?.itemProxies ?? []).compactMap(\.number) }
    private let visible: ClosedRange<CGFloat> = 100...506

    /// The last replies, the newest ending at 500.
    private var rows: [ChatVisitRule.Row] { shown.suffix(12).reversed().enumerated().map { .init(id: "$\($1)", bottom: 500 - CGFloat($0) * 40) } }

    private func open(_ numbers: ClosedRange<Int>, at start: ChatReadStart.Start) { open(Array(numbers), at: start) }

    private func open(_ numbers: [Int], at start: ChatReadStart.Start) {
        own.show(numbers)
        ChatVisits.shared.open(place, start: start)
        let server = server
        replies = ChatMissingReplies(roomID: room, root: root, own: own) { _ in
            server.refusesRows ? nil : Around(server)
        }
    }

    /// As ChatVisit does it at rest; the list stands at its end.
    private func look() {
        guard rule?.target == nil else { return }
        switch hold {
        case .wait: return
        case .cannotTell: _ = ChatVisits.shared.change(place) { $0.hasNoAnswer() }
        case .no: break
        }
        let newest = shown.last.map { "$\($0)" }
        let first = rule?.arrival == .fallback || rule?.isAtEnd != true ? nil : shown.first { $0 > max(100, read) }.map { "$\($0)" }
        let look = ChatVisits.shared.change(place) { $0.look(rows: rows, visible: visible, newest: newest, firstNew: first) }
        if let post = look?.reads.flatMap({ Int($0.dropFirst()) }) { read = max(read, post) }
    }

    private func move(_ way: CGFloat) {
        let end = shown.last.map { "$\($0)" }
        _ = ChatVisits.shared.change(place) { rule in
            rule.scrolled(from: rows, visible: visible)
            rule.touches(end: end)
            rule.moves(endBottom: 500 + way, overscroll: 0, visible: visible)
            rule.moves(endBottom: 500, overscroll: 0, visible: visible)
        }
    }

    private func moveUpAndBack() { move(400) }

    private func upAndBack() {
        moveUpAndBack()
        look()
    }

    private func tug() {
        move(10)
        look()
    }

    private func rest() async { try? await Task.sleep(for: .milliseconds(300)) }

    private func until(_ what: String, _ isThere: @escaping @MainActor () -> Bool, line: UInt = #line) async {
        for _ in 0..<1000 where !isThere() { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(isThere(), "never came: \(what)", line: line)
    }
}

// MARK: - Stand-ins

@MainActor
private final class Server {
    enum Answer { case silent, refused, names(ClosedRange<Int>) }

    var answer = Answer.names(1...100)
    private(set) var asked = 0
    /// Asked again, it is silent.
    var answersOnce = false
    /// The rows of the missing replies are on their way until this is false.
    var holdsRows = false
    private(set) var isLoadingRows = false
    /// It names the replies and gives none of them.
    var refusesRows = false
    let rows = Provider()

    func list() async -> ChatThreadActivity.Fetched? {
        asked += 1
        if answersOnce, asked > 1 { answer = .silent }
        while case .silent = answer {
            guard !Task.isCancelled else { return nil }
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard case .names(let numbers) = answer else { return nil }
        rows.show(numbers)
        return .init(senders: [], count: numbers.count, log: numbers.suffix(100).reversed().map {
            .init(senderID: "@anna:test", date: Reads.date($0), eventID: "$\($0)")
        })
    }

    func waitForRows() async {
        isLoadingRows = true
        while holdsRows { try? await Task.sleep(for: .milliseconds(20)) }
    }
}

/// Read up to reply 100, until a test reads on.
@MainActor
private final class Reads: ChatReadStateProviding {
    nonisolated static func date(_ number: Int) -> Date { Date(timeIntervalSince1970: 1_790_000_000 + TimeInterval(number) * 60) }

    var upTo = 100
    let changes = Empty<Void, Never>(completeImmediately: false).eraseToAnyPublisher()
    func readUpTo(roomID: String, root: String?) -> Date? { Self.date(upTo) }
    func isUnread(roomID: String, root: String?, date: Date) -> Bool { date > Self.date(upTo) }
    func readEvent(roomID: String, root: String?) -> String? { "$\(upTo)" }
    func refresh(roomID: String, root: String?) async { }
    func noteEventTime(_ eventID: String, _ date: Date) { }
    func sending(roomID: String, root: String?, upTo: Date) -> ChatReadUndo { { _ in } }
}

private extension TimelineItemProxy {
    static func reply(_ number: Int) -> TimelineItemProxy {
        // 0 is the thread's first message.
        let id = number == 0 ? "$root" : "$\(number)"
        let item = EventTimelineItem(isRemote: true, eventOrTransactionId: .eventId(eventId: id), sender: "@anna:test", senderProfile: .pending,
                                     forwarder: nil, forwarderProfile: nil, isOwn: false, isEditable: false, content: .callInvite, reactions: [],
                                     eventTypeRaw: nil, timestamp: Timestamp(Reads.date(number).timeIntervalSince1970 * 1000), localSendState: nil,
                                     editSendState: nil, redactionSendState: nil, redactionReason: nil, localCreatedAt: nil, readReceipts: [:],
                                     origin: nil, canBeRepliedTo: true, lazyProvider: LazyTimelineItemProvider(noHandle: .init()))
        return .event(EventTimelineItemProxy(item: item, uniqueID: .init("\(number)")))
    }

    var number: Int? {
        if case .event(let event) = self { event.id.eventID.flatMap { Int($0.dropFirst()) } } else { nil }
    }
}

@MainActor
private final class Provider: TimelineItemProviderProtocol {
    private let items = CurrentValueSubject<[TimelineItemProxy], Never>([])

    func show(_ numbers: some Sequence<Int>) { items.send(numbers.map(TimelineItemProxy.reply)) }

    var updatePublisher: AnyPublisher<([TimelineItemProxy], TimelinePaginationState), Never> {
        items.map { ($0, .initial) }.eraseToAnyPublisher()
    }
    var itemProxies: [TimelineItemProxy] { items.value }
    let paginationState = TimelinePaginationState.initial
    let kind = TimelineKind.thread(rootEventID: "$root")
    let membershipChangePublisher = Empty<Void, Never>(completeImmediately: false).eraseToAnyPublisher()
}

/// The thread around a missing reply. Only what ChatMissingReplies calls does something.
@MainActor
private final class Around: TimelineProxyProtocol {
    private let server: Server

    init(_ server: Server) { self.server = server }

    var timelineItemProvider: TimelineItemProviderProtocol { server.rows }
    let fullyReadEventID: String? = nil
    let fullyReadEventIDPublisher = Empty<String?, Never>(completeImmediately: false).eraseToAnyPublisher()

    func subscribeForUpdates() async { await server.waitForRows() }
    func fetchDetails(for eventID: String) { }
    func messageEventContent(for timelineItemID: TimelineItemIdentifier) async -> RoomMessageEventContentWithoutRelation? { fatalError() }
    func retryDecryption(sessionIDs: [String]?) { }
    func paginateBackwards(requestSize: UInt16) async -> Result<Void, TimelineProxyError> { .success(()) }
    func paginateForwards(requestSize: UInt16) async -> Result<Void, TimelineProxyError> { .success(()) }
    func edit(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID, newContent: EditedContent) async -> Result<Void, TimelineProxyError> { fatalError() }
    func redact(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID, reason: String?) async -> Result<Void, TimelineProxyError> { fatalError() }
    func retrySend(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID, target: SendTarget) async -> Result<Bool, TimelineProxyError> { fatalError() }
    func abortSend(_ eventOrTransactionID: TimelineItemIdentifier.EventOrTransactionID, target: SendTarget) async -> Result<Bool, TimelineProxyError> { fatalError() }
    func pin(eventID: String) async -> Result<Bool, TimelineProxyError> { fatalError() }
    func unpin(eventID: String) async -> Result<Bool, TimelineProxyError> { fatalError() }
    func sendAudio(url: URL, audioInfo: AudioInfo, caption: String?, requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineProxyError> { fatalError() }
    func sendFile(url: URL, fileInfo: FileInfo, caption: String?, requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineProxyError> { fatalError() }
    func sendImage(url: URL, thumbnailURL: URL, imageInfo: ImageInfo, caption: String?, requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineProxyError> { fatalError() }
    func sendLocation(body: String, geoURI: GeoURI, description: String?, zoomLevel: UInt8?, assetType: AssetType?) async -> Result<Void, TimelineProxyError> { fatalError() }
    func sendVideo(url: URL, thumbnailURL: URL, videoInfo: VideoInfo, caption: String?, requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineProxyError> { fatalError() }
    func sendVoiceMessage(url: URL, audioInfo: AudioInfo, waveform: [Float], inReplyToEventID: String?, requestHandle: @MainActor (SendAttachmentJoinHandleProtocol) -> Void) async -> Result<Void, TimelineProxyError> { fatalError() }
    func sendGallery(itemInfos: [GalleryItemInfo], caption: String?, inReplyToEventID: String?) async -> Result<Void, TimelineProxyError> { fatalError() }
    func sendReadReceipt(for eventID: String, type: ReceiptType) async -> Result<Void, TimelineProxyError> { fatalError() }
    func markAsRead(receiptType: ReceiptType) async -> Result<Void, TimelineProxyError> { fatalError() }
    func sendMessageEventContent(_ messageContent: RoomMessageEventContentWithoutRelation) async -> Result<Void, TimelineProxyError> { fatalError() }
    func sendMessage(_ message: String, html: String?, inReplyToEventID: String?, intentionalMentions: IntentionalMentions) async -> Result<Void, TimelineProxyError> { fatalError() }
    func toggleReaction(_ reaction: String, to eventID: TimelineItemIdentifier.EventOrTransactionID) async -> Result<Void, TimelineProxyError> { fatalError() }
    func createPoll(question: String, answers: [String], maxSelections: Int, pollKind: Poll.Kind) async -> Result<Void, TimelineProxyError> { fatalError() }
    func editPoll(original eventID: String, question: String, answers: [String], maxSelections: Int, pollKind: Poll.Kind) async -> Result<Void, TimelineProxyError> { fatalError() }
    func sendPollResponse(pollStartID: String, answers: [String]) async -> Result<Void, TimelineProxyError> { fatalError() }
    func endPoll(pollStartID: String, text: String) async -> Result<Void, TimelineProxyError> { fatalError() }
    func getLoadedReplyDetails(eventID: String) async -> Result<InReplyToDetails, TimelineProxyError> { fatalError() }
    func buildMessageContentFor(_ message: String, html: String?, intentionalMentions: Mentions) -> RoomMessageEventContentWithoutRelation { fatalError() }
}
