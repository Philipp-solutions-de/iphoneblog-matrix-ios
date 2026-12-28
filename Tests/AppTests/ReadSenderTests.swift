import IBChatKit
import XCTest
#if canImport(iphoneblog)
@testable import iphoneblog
#endif

/// Everything the app reads goes through one sender (ios#551): the receipts the rule names, read
/// here at once, and what the server did not take is sent later (C45) or put back with a word (C41).
@MainActor
final class ReadSenderTests: XCTestCase {
    private struct Refused: Error { }
    private struct Offline: Error { }

    private let me = "@me:x", anna = "@anna:x", room = "!a:x"
    private var defaults = UserDefaults(suiteName: "ReadSenderTests")! // swiftlint:disable:this force_unwrapping
    private lazy var state = ReadState(defaults: defaults)
    private var steps: ChatSteps.Settings?
    private lazy var store = ChatNewsStore(around: .init(readUpTo: { [unowned self] in state.readUpTo(roomID: $0, scope: $1) },
                                                         steps: { [unowned self] in steps },
                                                         isRoomMarked: { [unowned self] _ in roomMarked },
                                                         markedThreads: { [unowned self] _ in marked }))
    private var sent: [String] = [], cleared: [String] = [], notices: [String] = []
    private var answer: Error?
    private var clearAnswer: Error?
    private var roomMarked = false
    private var marked: Set<String> = []
    private var waitingWhileSending: [Int] = []
    /// Runs once, while a receipt is on its way.
    private var meanwhile: (@MainActor () async -> Void)?

    override func setUp() async throws {
        defaults.removePersistentDomain(forName: "ReadSenderTests")
        state.signIn(userID: me, receipts: { _, _ in [] }, eventTime: { _, _ in nil })
        state.failureNotice = { [unowned self] in notices.append($0) }
        store.show(feed(), rooms: [room])
    }

    private func at(_ second: Double) -> Date { Date(timeIntervalSince1970: second) }

    private func feed() -> ChatNewsFeed {
        func event(_ n: Int, in root: Int? = nil) -> [String: Any] {
            var content: [String: Any] = ["body": "x"]
            if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": "$\(root)"] }
            return ["event_id": "$\(n)", "sender": anna, "type": "m.room.message", "origin_server_ts": n * 1000, "content": content]
        }
        var feed = ChatNewsFeed(userID: me)
        feed.setReadBase(at(5))
        let member: [String: Any] = ["event_id": "$0", "sender": me, "type": "m.room.member", "state_key": me, "origin_server_ts": 0,
                                     "content": ["membership": "join"]]
        _ = feed.sync(["rooms": [room: ["initial": true, "timeline": [event(10), event(20), event(30), event(31, in: 10)],
                                        "required_state": [member]]]])
        return feed
    }

    private func sender(user: String? = nil) -> ReadSender {
        ReadSender(userID: user ?? me, store: store, state: state, defaults: defaults, send: { [unowned self] _, receipt, isPrivate in
            waitingWhileSending.append(ReadSender.stored(for: me, in: defaults).waiting.count)
            let work = meanwhile
            meanwhile = nil
            await work?()
            if let answer { throw answer }
            let scope = switch receipt.scope { case .main: "main"; case .unthreaded: "all"; case .thread(let root): root }
            sent.append("\(receipt.eventID) \(scope)" + (isPrivate ? " private" : ""))
        }, isRefused: { $0 is Refused }, clearRoomMark: { [unowned self] in
            if let clearAnswer { throw clearAnswer }
            cleared.append($0)
        }, clearThreadMark: { [unowned self] in cleared.append($1) })
    }

    func testAPostSeenIsReadAtOnceAndNothingIsLeftToSend() async {
        await sender().read(.seen("$20", root: nil), roomID: room, isPrivate: true)
        XCTAssertEqual(sent, ["$20 main private"])
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 1)
        XCTAssertEqual(waitingWhileSending, [1], "written down before it goes out: the app can end any moment")
        XCTAssertEqual(ReadSender.stored(for: me, in: defaults).waiting, [])
        await sender().read(.seen("$10", root: nil), roomID: room)
        XCTAssertEqual(sent.count, 1, "covered already")
    }

    func testC45ReadWithoutANetworkStaysReadAndGoesOutAfterARestart() async {
        answer = Offline()
        let first = sender()
        await first.read(.seen("$10", root: nil), roomID: room)
        await first.read(.seen("$20", root: nil), roomID: room)
        await first.read(.seen("$31", root: "$10"), roomID: room)
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 1)
        XCTAssertEqual(store.newCount(roomID: room, root: "$10"), 0)
        XCTAssertEqual(notices, [])

        answer = nil
        let afterRestart = sender()
        await afterRestart.sendWaiting()
        XCTAssertEqual(sent, ["$20 main", "$31 $10"], "the furthest of each, once")
        await afterRestart.sendWaiting()
        XCTAssertEqual(sent.count, 2)
    }

    /// The step on screen waits for the reading here, never for the network.
    func testC61OffStummReadsHereWithoutWaitingForTheServer() async {
        steps = ChatSteps.Settings(rooms: [room: .muted])
        store.refresh()
        var network: [CheckedContinuation<Void, Never>] = []
        let slow = ReadSender(userID: me, store: store, state: state, defaults: defaults, send: { [unowned self] _, receipt, _ in
            await withCheckedContinuation { network.append($0) }
            sent.append(receipt.eventID)
        }, isRefused: { $0 is Refused }, clearRoomMark: { _ in }, clearThreadMark: { _, _ in })
        await slow.offStumm(roomID: room, root: nil)
        steps = ChatSteps.Settings()
        store.refresh()
        XCTAssertEqual(store.mark(roomID: room), ChatNews.Mark.none, "what came on Stumm is read")
        XCTAssertEqual(sent, [])
        XCTAssertEqual(ReadSender.stored(for: me, in: defaults).waiting.count, 2, "the room's and its thread's")
        for _ in 0..<100 where sent.count < 2 {
            let open = network
            network = []
            open.forEach { $0.resume() }
            await Task.yield()
        }
        XCTAssertEqual(sent, ["$30", "$31"])
    }

    func testC45APrivateReceiptStaysPrivateWhenItGoesOutLater() async {
        answer = Offline()
        await sender().read(.seen("$10", root: nil), roomID: room, isPrivate: true)
        answer = nil
        await sender().sendWaiting()
        XCTAssertEqual(sent, ["$10 main private"])
    }

    /// The server alone was away (ios#563): nothing else may make the app look, so the sender says
    /// that something waits, once per reading, and each try whether it still does.
    func testC45TheSenderSaysThatAReadingWaits() async {
        let sender = sender()
        var told = 0
        sender.leftWaiting = { told += 1 }
        await sender.read(.seen("$10", root: nil), roomID: room)
        XCTAssertEqual(told, 0, "sent: nothing waits")

        answer = Offline()
        await sender.read(.seen("$20", root: nil), roomID: room)
        XCTAssertEqual(told, 1)
        let stillAway = await sender.sendWaiting()
        XCTAssertTrue(stillAway)

        answer = nil
        let isStuck = await sender.sendWaiting()
        XCTAssertFalse(isStuck)
        XCTAssertEqual(sent, ["$10 main", "$20 main"])
        XCTAssertEqual(told, 1)
    }

    /// Two looks at once: the first has not heard back yet, so the second cannot say that nothing waits.
    func testC45ASecondTryDuringTheFirstSaysThatItStillWaits() async {
        let sender = sender()
        answer = Offline()
        await sender.read(.seen("$20", root: nil), roomID: room)
        var second: Bool?
        meanwhile = { second = await sender.sendWaiting() }
        let first = await sender.sendWaiting()
        XCTAssertTrue(first)
        XCTAssertEqual(second, true)
    }

    func testARefusedReceiptDoesNotWait() async {
        let sender = sender()
        var told = 0
        sender.leftWaiting = { told += 1 }
        answer = Refused()
        await sender.read(.seen("$20", root: nil), roomID: room)
        XCTAssertEqual(told, 0)
        XCTAssertEqual(ReadSender.stored(for: me, in: defaults).waiting, [])
    }

    func testARefusedReceiptIsPutBackWithoutAWordAndNotSentAgain() async {
        answer = Refused()
        let sender = sender()
        await sender.read(.seen("$20", root: nil), roomID: room)
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 3)
        XCTAssertEqual(notices, [])
        answer = nil
        await sender.sendWaiting()
        XCTAssertEqual(sent, [])
    }

    func testC41AMarkingThatFailedComesBackWithANotice() async {
        for error in [Refused(), Offline()] as [Error] {
            notices = []
            answer = error
            let sender = sender()
            await sender.read(.thread("$10"), roomID: room)
            XCTAssertEqual(store.newCount(roomID: room, root: "$10"), 1)
            XCTAssertEqual(notices.count, 1)
            answer = nil
            await sender.sendWaiting()
            XCTAssertEqual(sent, [], "put back: it must not go out behind the reader's back")
        }
    }

    /// "Gelesen" on a card in Aufholen (C56) that the server does not take, refused or offline:
    /// the dot is back, with a notice, and nothing goes out later behind the reader's back.
    func testC56ACardMarkedReadThatFailsComesBackWithANotice() async {
        let before = store.newCount(roomID: room, root: nil)
        XCTAssertEqual(before, 3)
        for error in [Refused(), Offline()] as [Error] {
            notices = []
            answer = error
            let sender = sender()
            await sender.read(.marked("$30", root: nil), roomID: room, date: at(30))
            XCTAssertEqual(store.newCount(roomID: room, root: nil), before, "\(error)")
            XCTAssertEqual(notices.count, 1, "\(error)")
            answer = nil
            await sender.sendWaiting()
            XCTAssertEqual(sent, [], "put back: it must not go out behind the reader's back")
        }
    }

    /// A card there only for "ungelesen" (C40): "Gelesen" clears the room's flag; if that fails, it says so.
    func testC56AMarkedCardsFlagGoesOrSaysSo() async {
        await sender().read(.seen("$30", root: nil), roomID: room, date: at(30))
        roomMarked = true
        store.refresh()
        cleared = []
        await sender().read(.marked("$30", root: nil), roomID: room, date: at(30))
        XCTAssertEqual(cleared, [room])
        clearAnswer = Offline()
        notices = []
        await sender().read(.marked("$30", root: nil), roomID: room, date: at(30))
        XCTAssertEqual(notices.count, 1, "the flag did not go: said")
    }

    func testC38TheRoomMarkedReadClearsItsFlagsToo() async {
        roomMarked = true
        marked = ["$10"]
        store.refresh()
        await sender().read(.room, roomID: room)
        XCTAssertEqual(sent, ["$31 all"])
        XCTAssertEqual(Set(cleared), [room, "$10"])
        clearAnswer = Offline()
        await sender().read(.room, roomID: room)
        XCTAssertEqual(notices.count, 1, "the flag did not go: said")
    }

    /// The dot of a marked room or thread goes at once, not when the receipts are through (C38).
    func testC38TheFlagsDoNotWaitForTheReceipts() async {
        roomMarked = true
        marked = ["$10"]
        store.refresh()
        var before: [String]?
        let sender = ReadSender(userID: me, store: store, state: state, defaults: defaults, send: { [unowned self] _, _, _ in
            for _ in 0..<50 { await Task.yield() }
            before = before ?? cleared
        }, isRefused: { $0 is Refused }, clearRoomMark: { [unowned self] in cleared.append($0) },
           clearThreadMark: { [unowned self] in cleared.append($1) })
        await sender.read(.room, roomID: room)
        XCTAssertEqual(before.map(Set.init), [room, "$10"])
    }

    /// C43: one reading, one hint, however many marks it clears.
    func testAReadingIsOneActionForTheOtherDevices() async {
        var log: [String] = []
        marked = ["$10"]
        store.refresh()
        let sender = sender()
        sender.during = { [unowned self] work in
            log.append("begin \(cleared.count)")
            await work()
            log.append("end \(cleared.count)")
        }
        await sender.read(.room, roomID: room)
        XCTAssertEqual(log, ["begin 0", "end 1"])
    }

    // MARK: What only the server counts (hub#205), with a store that is behind it (ios#636)

    /// All the store knows is read, and the server counts $40, which the store has not heard of.
    func testACountedRoomIsReadUpToTheServersNewestThoughTheStoreIsBehind() async {
        await sender().read(.seen("$30", root: nil), roomID: room)
        sent = []
        let isRead = await sender().readCounted(roomID: room, root: nil) { [unowned self] in ("$40", at(40)) }
        XCTAssertTrue(isRead)
        XCTAssertEqual(sent, ["$40 main"], "the number on the tab and the icon stays")
        XCTAssertEqual(notices, [])
    }

    /// The store knows a new message, but not the newest: a receipt on that one leaves the number.
    func testACountedRoomIsNotReadOnlyUpToWhatTheStoreKnows() async {
        let isRead = await sender().readCounted(roomID: room, root: nil) { [unowned self] in ("$40", at(40)) }
        XCTAssertTrue(isRead)
        XCTAssertEqual(sent, ["$40 main"])
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 0)
    }

    /// Of this room the store has somebody's join only, which is no message.
    func testACountedRoomWithOnlyAJoinInTheStoreIsRead() async {
        let other = "!b:x"
        func join(_ who: String, _ second: Int) -> [String: Any] {
            ["event_id": "$j\(second)", "sender": who, "type": "m.room.member", "state_key": who, "origin_server_ts": second * 1000,
             "content": ["membership": "join"]]
        }
        var feed = ChatNewsFeed(userID: me)
        feed.setReadBase(at(5))
        _ = feed.sync(["rooms": [other: ["initial": true, "timeline": [join(anna, 10)], "required_state": [join(me, 0)]]]])
        store.show(feed, rooms: [other])
        XCTAssertEqual(store.rooms[other]?.posts.map(\.id), ["$j10"], "the store holds something else: this proves nothing")
        let isRead = await sender().readCounted(roomID: other, root: nil) { [unowned self] in ("$40", at(40)) }
        XCTAssertTrue(isRead)
        XCTAssertEqual(sent, ["$40 main"])
    }

    func testACountedThreadIsReadUpToTheServersNewestThoughTheStoreIsBehind() async {
        await sender().read(.thread("$10"), roomID: room)
        sent = []
        let isRead = await sender().readCounted(roomID: room, root: "$10") { [unowned self] in ("$41", at(41)) }
        XCTAssertTrue(isRead)
        XCTAssertEqual(sent, ["$41 $10"])
    }

    /// Nobody can say what to read up to: nothing is read, and the caller says so.
    func testACountedRoomStaysNewWhenTheServerDoesNotAnswer() async {
        let isRead = await sender().readCounted(roomID: room, root: nil) { nil }
        XCTAssertFalse(isRead)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 3)
    }

    func testAnotherAccountsReceiptsAreNotSent() async {
        answer = Offline()
        await sender().read(.seen("$20", root: nil), roomID: room)
        answer = nil
        await sender(user: "@other:x").sendWaiting()
        XCTAssertEqual(sent, [])
        ReadSender.forgetAll(in: defaults)
        await sender().sendWaiting()
        XCTAssertEqual(sent, [], "signed out")
    }
}
