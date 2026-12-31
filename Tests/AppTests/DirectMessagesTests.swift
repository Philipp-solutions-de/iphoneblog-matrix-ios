#if DIRECT_MESSAGES
@testable import IBChatKit
import MatrixRustSDK
import XCTest
@testable import iphoneblog

/// Direct messages (hub#234): on or off, every refusal, the ways of a request, and the dot of a new
/// one, against `DirectMessagesHomeserver`.
@MainActor
final class DirectMessagesTests: XCTestCase {
    private let me = "@ich:test", other = "@rico:test"
    private let marksType = "de.iphoneblog.dm_seen"
    private var home = DirectMessagesHomeserver()
    private var isMember: Bool? = true
    private var revision = 0
    /// Rooms the room list does not name yet, though the device's store has them.
    private var unlisted: Set<String> = []
    /// What the last sync left on this device of `de.iphoneblog.dm_seen`.
    private var synced = DirectMessagesMarks()
    private var now = Date(timeIntervalSince1970: 10)
    /// The open requests as told to the notifications.
    private var named: [Set<String>] = []

    override func setUp() async throws { DirectMessages.forget(userID: me) }
    override func tearDown() async throws { DirectMessages.forget(userID: me) }

    private func model(isBuiltIn: Bool = true) -> DirectMessages {
        let model = DirectMessages(isBuiltIn: isBuiltIn)
        model.attach(.init(server: home.server, isMember: { [unowned self] in isMember },
                           otherRooms: { [unowned self] in Set(home.rooms.filter { $0.value.members[me]?.membership == "join" }.keys).subtracting(unlisted) },
                           revision: { [unowned self] in revision }, marks: { [unowned self] in synced }, name: { _ in "Rico" },
                           openRequests: { [unowned self] in named.append($0) },
                           now: { [unowned self] in now }))
        return model
    }

    private func looked() async -> DirectMessages {
        let model = model()
        await model.look()
        return model
    }

    private var writtenMarks: DirectMessagesMarks { .init(content: home.data[marksType]) }

    private func until(_ what: String, _ isTrue: () -> Bool) async throws {
        for _ in 0..<200 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(isTrue(), what)
    }

    // MARK: On or off

    /// Only the server's own word for "no text" is a yes, never just any 400.
    func testOnlyTheServersOwnWordIsOn() async {
        let on = home.onAnswer.1
        let answers: [(Int, [String: Any], DirectMessagesServer.Switch)] = [
            (400, on, .on(.init(text: 140, lapseDays: 14, againDays: 30))),
            (400, on.filter { $0.key != "lapse_days" }, .off),
            (403, ["errcode": "M_FORBIDDEN"], .off),
            (400, ["errcode": "M_UNSUPPORTED_ROOM_VERSION"], .off),
            (400, ["errcode": "M_BAD_JSON"], .noAnswer), (400, [:], .noAnswer), (200, ["room_id": "!x:test"], .noAnswer),
            (404, [:], .noAnswer), (429, ["errcode": "M_LIMIT_EXCEEDED"], .noAnswer), (500, [:], .noAnswer),
        ]
        for (status, json, expected) in answers {
            home.onAnswer = (status, json)
            let answer = await home.server.isOn()
            XCTAssertEqual(answer, expected, "\(status) \(json)")
            DirectMessages.forget(userID: me)
            let isOn = await looked().isOn
            XCTAssertEqual(isOn, expected != .off && expected != .noAnswer, "\(status) \(json)")
        }
        home.offline = true
        let answer = await home.server.isOn()
        XCTAssertEqual(answer, .noAnswer)
    }

    /// A server that does not know the field must refuse the call, not make a room.
    func testEveryCallThatMakesARoomNamesAVersionNoServerHas() async throws {
        _ = await home.server.isOn()
        try await home.server.checkMayAsk(other)
        _ = try await home.server.ask(other, text: "Hallo")
        let bodies = home.bodies("/createRoom")
        XCTAssertEqual(bodies.count, 3)
        for body in bodies {
            XCTAssertEqual(body["room_version"] as? String, "none")
            XCTAssertEqual(Set(body.keys), ["room_version", "de.iphoneblog.dm"])
        }
        XCTAssertEqual(bodies.map { ($0["de.iphoneblog.dm"] as? [String: String]) ?? [:] }, [[:], ["to": other], ["to": other, "text": "Hallo"]])
    }

    func testTheSwitchIsAskedOnceADay() async {
        let model = await looked()
        await model.look()
        XCTAssertEqual(home.count("/createRoom"), 1)
        now += 86_400
        home.onAnswer = (500, [:])
        await model.look()
        XCTAssertTrue(model.isOn, "no answer keeps the last one")
        now += 10
        home.onAnswer = (403, [:])
        await model.look()
        XCTAssertFalse(model.isOn)
        now += 60
        await model.look()
        XCTAssertEqual(home.count("/createRoom"), 3, "off is kept for a day too")
    }

    /// Turned off, or on, shows with the next start and not only a day later.
    func testTheSwitchIsAskedAtEveryStart() async {
        home.asked("!g:test", membership: "join")
        _ = await looked()
        home.onAnswer.0 = 403
        let off = model()
        XCTAssertTrue(off.isOn, "the last answer shows until the server has spoken")
        await off.look()
        XCTAssertFalse(off.isOn)
        await off.look()
        XCTAssertEqual(home.count("/createRoom"), 2, "once a start")
        home.onAnswer.0 = 400
        let on = await looked()
        XCTAssertTrue(on.isOn)
        XCTAssertTrue(on.isConversation("!g:test"))
        XCTAssertEqual(home.count("/createRoom"), 3)
        XCTAssertEqual(home.bodies("/createRoom").map { $0["room_version"] as? String }, ["none", "none", "none"])
    }

    /// Turned on while the app was away shows without a restart (ios#656), and going back and forth
    /// between apps does not ask each time.
    func testAfterANoTheSwitchIsAskedAgainInFront() async throws {
        home.onAnswer.0 = 403
        let model = await looked()
        XCTAssertFalse(model.isOn)
        home.onAnswer.0 = 400
        home.ask("!r:test")
        for _ in 0..<2 {
            now += 300
            model.setInFront(true)
            model.setInFront(false)
            await model.look()
        }
        XCTAssertEqual(home.count("/createRoom"), 1, "within a quarter of an hour")
        now += 300
        model.setInFront(true)
        try await until("still off") { model.isOn && model.hasNewRequest }
        XCTAssertEqual(home.count("/createRoom"), 2)
        now += 3600
        model.setInFront(false)
        model.setInFront(true)
        await model.look()
        XCTAssertEqual(home.count("/createRoom"), 2, "a yes holds for a day")
        model.stop()
    }

    /// A notification leads here: a no is asked about again at once, and the requests in any case.
    func testANotificationAsksAtOnce() async {
        home.onAnswer.0 = 403
        let model = await looked()
        home.ask("!r:test")
        XCTAssertNil(model.route(toRequest: "!r:test"))
        home.onAnswer.0 = 400
        var hasAnswer = await model.lookNow(isFirst: true)
        XCTAssertTrue(hasAnswer)
        XCTAssertEqual(model.route(toRequest: "!r:test"), .requests)
        home.ask("!s:test", from: "@uma:test")
        hasAnswer = await model.lookNow(isFirst: true)
        XCTAssertTrue(hasAnswer)
        XCTAssertEqual(model.route(toRequest: "!s:test"), .request("!s:test"))
        XCTAssertEqual(model.route(toRequest: nil), .requests)
        XCTAssertNil(model.route(toRequest: "!t:test"))
        XCTAssertEqual(home.count("/createRoom"), 2, "a yes is not asked again")
        home.offline = true
        hasAnswer = await model.lookNow(isFirst: true)
        XCTAssertFalse(hasAnswer)
        isMember = nil
        hasAnswer = await model.lookNow(isFirst: true)
        XCTAssertFalse(hasAnswer, "not known yet")
        isMember = false
        hasAnswer = await model.lookNow(isFirst: true)
        XCTAssertTrue(hasAnswer)
    }

    /// Opened alone from its notification, only that one is seen.
    func testOneOfSeveralIsSeenByItself() async {
        home.ask("!r:test")
        home.ask("!s:test", from: "@uma:test")
        let model = await looked()
        model.markSeen("!r:test")
        XCTAssertTrue(model.hasNewRequest)
        model.markSeen("!s:test")
        XCTAssertFalse(model.hasNewRequest)
    }

    /// Each way a request ends takes it off the list the notifications go by, and only the server's
    /// fresh word does: the kept list does not know of one that came while the app was away.
    func testTheNotificationsGoByTheServersList() async throws {
        for id in ["!a:test", "!b:test", "!c:test", "!d:test"] { home.ask(id, from: "@\(id.dropFirst().prefix(1)):test") }
        let model = await looked()
        XCTAssertEqual(named.last, ["!a:test", "!b:test", "!c:test", "!d:test"])
        try await model.accept(XCTUnwrap(model.requests.first { $0.id == "!a:test" }))
        XCTAssertEqual(named.last, ["!b:test", "!c:test", "!d:test"], "accepted")
        try model.decline(XCTUnwrap(model.requests.first { $0.id == "!b:test" }))
        XCTAssertEqual(named.last, ["!c:test", "!d:test"], "declined")
        home.rooms["!c:test"] = nil
        await model.refresh()
        XCTAssertEqual(named.last, ["!d:test"], "withdrawn or lapsed")
        model.setBlocked(["@d:test"])
        XCTAssertEqual(named.last, [], "blocked")
        await model.refresh()

        named = []
        home.offline = true
        let kept = await looked()
        XCTAssertTrue(kept.isOn)
        XCTAssertEqual(named, [], "without an answer nothing is said")
    }

    /// A start without an answer keeps the last one, still reads the requests, and asks again.
    func testAStartWithoutAnAnswerAsksAgain() async {
        _ = await looked()
        home.ask("!r:test")
        home.onAnswer = (429, ["errcode": "M_LIMIT_EXCEEDED"])
        let model = await looked()
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(model.requests.map(\.id), ["!r:test"])
        await model.look()
        XCTAssertEqual(home.count("/createRoom"), 2, "not at once")
        now += 5
        await model.look()
        XCTAssertEqual(home.count("/createRoom"), 3)
        XCTAssertTrue(model.isOn)
    }

    func testOnlyMembersAsk() async {
        isMember = nil
        let model = await looked()
        isMember = false
        await model.look()
        XCTAssertEqual(home.calls, [])
        isMember = true
        await model.look()
        XCTAssertTrue(model.isOn)
        isMember = nil
        await model.look()
        XCTAssertTrue(model.isOn, "not known yet: the last answer stays")
        isMember = false
        await model.look()
        XCTAssertFalse(model.isOn)
    }

    func testABuildWithoutThemAsksNothing() async {
        let model = model(isBuiltIn: false)
        model.setInFront(true)
        await model.look()
        XCTAssertEqual(home.calls, [])
        XCTAssertFalse(model.isOn)
    }

    func testOfflineKeepsTheLastAnswerAndOffForgetsIt() async {
        home.asked("!g:test", membership: "join")
        _ = await looked()
        home.offline = true
        let offline = await looked()
        XCTAssertTrue(offline.isOn)
        XCTAssertTrue(offline.isConversation("!g:test"))
        XCTAssertEqual(offline.name(inConversation: "!g:test"), "Rico")
        home.offline = false
        home.onAnswer = (403, [:])
        now += 86_400
        await offline.look()
        XCTAssertFalse(offline.isOn)
        XCTAssertFalse(offline.isConversation("!g:test"))
        XCTAssertTrue(ReceiptRule.isPrivate("!g:test"), "receipts there stay private")
    }

    func testTheRoomsAreAskedForAgainOnlyWhenSomethingMoved() async {
        let model = await looked()
        await model.look()
        XCTAssertEqual(home.count("/sync"), 1)
        home.ask("!r:test")
        revision = 1
        await model.look()
        XCTAssertEqual(home.count("/sync"), 2)
        XCTAssertEqual(model.requests, [.init(id: "!r:test", from: other, text: "Hallo")])
    }

    /// The store, and with it the revision, had the conversation before the room list did: the first
    /// question left it out, and nothing moves afterwards.
    func testAConversationTheRoomListNamesLaterIsAskedFor() async {
        home.asked("!g:test", membership: "join")
        unlisted = ["!g:test"]
        let model = await looked()
        XCTAssertFalse(model.isConversation("!g:test"))
        unlisted = []
        await model.look()
        XCTAssertTrue(model.isConversation("!g:test"))
        await model.look()
        XCTAssertEqual(home.count("/sync"), 2, "asked once more, not every time")
    }

    /// The next account asks for itself: nothing of the last one's answer is left.
    func testSignedOutNothingIsLeft() async {
        home.ask("!r:test")
        let model = await looked()
        XCTAssertTrue(model.hasNewRequest)
        model.stop()
        XCTAssertFalse(model.isOn)
        XCTAssertFalse(model.hasNewRequest)
        XCTAssertEqual(model.requests, [])
    }

    // MARK: Every refusal

    /// Each row of the interface's table, for the question on the tap and for the request itself.
    func testEveryRefusal() async {
        let table: [(Int, [String: Any], DirectMessagesFailure)] = [
            (400, ["errcode": "DE.IPHONEBLOG.DM_LINK"], .link),
            (403, ["errcode": "M_FORBIDDEN"], .off),
            (403, ["errcode": "DE.IPHONEBLOG.DM_OFF"], .takesNone),
            (404, ["errcode": "M_NOT_FOUND"], .notPossible),
            (409, ["errcode": "DE.IPHONEBLOG.DM_WAITING", "room_id": "!a:test"], .waiting),
            (409, ["errcode": "DE.IPHONEBLOG.DM_ANSWER", "room_id": "!a:test"], .answerTheirs(roomID: "!a:test")),
            (409, ["errcode": "DE.IPHONEBLOG.DM_CONVERSATION", "room_id": "!a:test"], .conversation(roomID: "!a:test")),
            (429, ["errcode": "DE.IPHONEBLOG.DM_LATER", "again_ts": 5000], .later(Date(timeIntervalSince1970: 5))),
            (429, ["errcode": "M_LIMIT_EXCEEDED"], .tooMany),
            (400, ["errcode": "M_UNSUPPORTED_ROOM_VERSION"], .noAnswer), (502, [:], .noAnswer),
        ]
        let model = await looked()
        for (status, json, expected) in table {
            home.refusal = (status, json)
            do { try await model.checkMayAsk(other); XCTFail("may ask: \(json)") } catch { XCTAssertEqual(error, expected) }
            do { try await model.ask(other, text: "Hallo"); XCTFail("sent: \(json)") } catch { XCTAssertEqual(error, expected) }
            XCTAssertFalse(expected.message(name: "Rico").isEmpty)
            XCTAssertEqual(model.waiting, [], "\(expected)")
        }
        // No text: a yes to the question, a no to a request.
        home.refusal = (400, ["errcode": "DE.IPHONEBLOG.DM_TEXT"])
        do { try await model.checkMayAsk(other) } catch { XCTFail("\(error)") }
        do { try await model.ask(other, text: ""); XCTFail("sent") } catch { XCTAssertEqual(error, .tooLongOrEmpty) }
        home.offline = true
        do { try await model.ask(other, text: "Hallo"); XCTFail("sent") } catch { XCTAssertEqual(error, .noAnswer) }
    }

    /// The button on the profile stays dimmed only where another tap cannot help.
    func testOnlyALastingNoDimsTheButton() {
        for no in [DirectMessagesFailure.takesNone, .notPossible, .off, .later(nil)] { XCTAssertTrue(no.isLasting, "\(no)") }
        for passing in [DirectMessagesFailure.noAnswer, .tooMany, .gone, .waiting] { XCTAssertFalse(passing.isLasting, "\(passing)") }
    }

    /// After a no, a lapse and a withdrawal the answer is the same, and so are the words.
    func testAskedTooEarlyNeverReadsAsANo() {
        let text = DirectMessagesFailure.later(Date(timeIntervalSince1970: 1_800_000_000)).message(name: "Rico")
        XCTAssertEqual(text, "Du kannst Rico ab dem 15. Januar wieder eine Kontaktanfrage senden.")
        XCTAssertFalse(text.lowercased().contains("abgelehnt"))
    }

    // MARK: The dot

    func testANewRequestHasADotUntilItWasSeenOnAnyDevice() async throws {
        home.ask("!r1:test")
        let model = await looked()
        XCTAssertTrue(model.hasNewRequest)
        model.markSeen()
        XCTAssertFalse(model.hasNewRequest)
        XCTAssertEqual(model.requests.count, 1, "the request stays")
        try await until("seen on the server") { writtenMarks == .init(seen: ["!r1:test"]) }
        // The next one, seen on another device; this one learns it from the sync.
        home.ask("!r2:test")
        revision = 1
        await model.look()
        XCTAssertTrue(model.hasNewRequest)
        synced = .init(seen: ["!r1:test", "!r2:test", "!gone:test"])
        await model.look()
        XCTAssertFalse(model.hasNewRequest)
        // An older entry of another device takes nothing back.
        synced = .init(seen: ["!r1:test"])
        await model.look()
        XCTAssertFalse(model.hasNewRequest)
    }

    /// Blocked in another client: the server is not asked again, for nothing moved on this device.
    func testARequestFromSomeoneBlockedHasNoRowAndNoDot() async {
        home.ask("!r:test")
        let model = await looked()
        XCTAssertTrue(model.hasNewRequest)
        model.setBlocked([other])
        XCTAssertEqual(model.requests, [])
        XCTAssertFalse(model.hasNewRequest)
        model.setBlocked([])
        XCTAssertEqual(model.requests.map(\.id), ["!r:test"], "unblocked while it is still open")
        XCTAssertTrue(model.hasNewRequest)
    }

    func testSeenWithoutANetworkGoesOutLaterAlsoAfterARestart() async throws {
        home.ask("!r:test")
        let model = await looked()
        home.offline = true
        model.markSeen()
        await model.look()
        XCTAssertNil(home.data[marksType])
        home.offline = false
        _ = await looked()
        XCTAssertEqual(writtenMarks, .init(seen: ["!r:test"]))
    }

    /// Another device's entries stay; what is no longer open goes.
    func testWritingAddsToTheNewestValue() async {
        home.ask("!r1:test")
        home.ask("!r2:test")
        home.data[marksType] = ["seen": ["!r2:test", "!closed:test"], "hidden": ["!old:test"]]
        let isWritten = await home.server.write(.init(seen: ["!r1:test"]))
        XCTAssertTrue(isWritten)
        XCTAssertEqual(writtenMarks, .init(seen: ["!r1:test", "!r2:test"]))
        let writes = home.count(marksType)
        _ = await home.server.write(.init(seen: ["!r1:test"]))
        XCTAssertEqual(home.count(marksType), writes, "nothing new, nothing written")
    }

    // MARK: Asking

    func testAskWaitWithdraw() async throws {
        let model = await looked()
        try await model.ask(other, text: "  Hallo\nRico ")
        XCTAssertEqual((home.bodies("/createRoom").last?["de.iphoneblog.dm"] as? [String: Any])?["text"] as? String, "Hallo Rico")
        XCTAssertEqual(model.waiting.map(\.to), [other])
        XCTAssertEqual(home.data["m.direct"]?[other] as? [String], ["!new:test"])
        let waiting = try XCTUnwrap(model.waiting.first)
        XCTAssertEqual(model.offer(for: other), .waiting(waiting))
        XCTAssertFalse(model.isConversation("!new:test"))
        try await model.withdraw(waiting)
        XCTAssertEqual(home.count("POST /_matrix/client/v3/rooms/!new:test/leave"), 1)
        XCTAssertEqual(model.waiting, [])
        await model.refresh()
        XCTAssertEqual(model.waiting, [])
        XCTAssertEqual(model.offer(for: other), .ask)
        // Asked for by a device that still counts the room as joined.
        let look = await home.server.look(at: ["!new:test"], known: [], lapseDays: 14)
        XCTAssertEqual(look?.sent, [])
    }

    /// The time of the request is the room's, and 14 days later it is over here too.
    func testARequestLapses() async {
        home.asked("!s:test", madeTS: 1000)
        let model = await looked()
        XCTAssertEqual(model.waiting, [.init(id: "!s:test", to: other, text: "Hallo", sentTS: 1000, lapsesTS: 1000 + 14 * 86_400_000)])
        now += 14 * 86_400
        XCTAssertEqual(model.waiting, [])
    }

    /// With the list open: its row goes at that moment, not with the server's next word (ios#621).
    func testALapsingRequestRedrawsTheList() async throws {
        home.asked("!s:test", madeTS: 1000)
        now = Date(timeIntervalSince1970: 1 + 14 * 86_400 - 0.3)
        let model = await looked()
        XCTAssertEqual(model.waiting.map(\.id), ["!s:test"])
        var redraws = 0
        let watch = model.objectWillChange.sink { redraws += 1 }
        defer { watch.cancel() }
        now += 1
        try await until("nobody told the list") { redraws > 0 }
        XCTAssertEqual(model.waiting, [])
    }

    /// A no given in another client leaves the room. It is not shown: the request goes on waiting.
    func testANoFromAnotherClientStillWaits() async {
        home.asked("!s:test", membership: "leave")
        let model = await looked()
        XCTAssertEqual(model.waiting.map(\.id), ["!s:test"])
        XCTAssertEqual(model.waiting.map(\.text), ["Hallo"])
        XCTAssertFalse(model.isConversation("!s:test"))
    }

    func testWithdrawnTooLate() async throws {
        home.asked("!s:test")
        let model = await looked()
        home.leaveStatus = 403
        home.rooms = [:]
        do { try await model.withdraw(try XCTUnwrap(model.waiting.first)); XCTFail("withdrawn") } catch {
            XCTAssertEqual(error as? DirectMessagesFailure, .gone)
        }
        XCTAssertEqual(model.waiting, [])
    }

    // MARK: Answering

    func testAcceptOpensAConversationAndLeavesNoRequest() async throws {
        home.ask("!r:test")
        home.data["m.direct"] = ["@jo:test": ["!jo:test"]]
        let model = await looked()
        XCTAssertFalse(model.isConversation("!r:test"))
        try await model.accept(try XCTUnwrap(model.requests.first))
        XCTAssertEqual(model.requests, [])
        XCTAssertFalse(model.hasNewRequest)
        XCTAssertTrue(model.isConversation("!r:test"))
        XCTAssertEqual(model.offer(for: other), .conversation(roomID: "!r:test"))
        XCTAssertEqual(home.data["m.direct"] as? [String: [String]], ["@jo:test": ["!jo:test"], other: ["!r:test"]])
        await model.refresh()
        XCTAssertEqual(model.conversation("!r:test")?.with, other)
        XCTAssertEqual(model.conversation("!r:test")?.writable, true)
    }

    /// 403: lapsed, withdrawn, or one of the two is no longer in #one.
    func testAcceptedTooLate() async throws {
        home.ask("!r:test")
        let model = await looked()
        let request = try XCTUnwrap(model.requests.first)
        home.joinStatus = 502
        do { try await model.accept(request); XCTFail("accepted") } catch { XCTAssertEqual(error as? DirectMessagesFailure, .noAnswer) }
        XCTAssertEqual(model.requests, [request])
        home.joinStatus = 403
        home.rooms = [:]
        do { try await model.accept(request); XCTFail("accepted") } catch { XCTAssertEqual(error as? DirectMessagesFailure, .gone) }
        XCTAssertEqual(model.requests, [])
        XCTAssertFalse(model.isConversation("!r:test"))
    }

    /// A no hides the request on all devices, and never leaves the room, which the sender would see.
    func testDeclineOnlyHides() async throws {
        home.ask("!r:test")
        let model = await looked()
        model.decline(try XCTUnwrap(model.requests.first))
        XCTAssertEqual(model.requests, [])
        XCTAssertFalse(model.hasNewRequest)
        try await until("hidden on the server") { writtenMarks.hidden == ["!r:test"] }
        XCTAssertEqual(home.count("/leave"), 0)
        XCTAssertEqual(home.rooms["!r:test"]?.members[me]?.membership, "invite")
        // Another device, which knows only the server.
        DirectMessages.forget(userID: me)
        let second = await looked()
        XCTAssertEqual(second.requests, [])
        XCTAssertFalse(second.hasNewRequest)
    }

    /// The list "Direkt" shows a request that was seen until the model says that something changed: a no
    /// moves no dot and no number, here or on another device.
    func testANoToASeenRequestRedrawsTheList() async throws {
        home.ask("!r:test")
        home.ask("!r2:test", from: "@mia:test")
        let model = await looked()
        model.markSeen()
        XCTAssertFalse(model.hasNewRequest)
        try await until("seen on the server") { writtenMarks.seen == ["!r:test", "!r2:test"] }
        var redraws = 0
        let watch = model.objectWillChange.sink { redraws += 1 }
        defer { watch.cancel() }
        model.decline(try XCTUnwrap(model.requests.first { $0.id == "!r:test" }))
        XCTAssertEqual(model.requests.map(\.id), ["!r2:test"])
        XCTAssertGreaterThan(redraws, 0, "declined here, and the list keeps the row")

        redraws = 0
        synced = .init(seen: ["!r:test", "!r2:test"], hidden: ["!r:test", "!r2:test"])
        await model.look()
        XCTAssertEqual(model.requests, [])
        XCTAssertGreaterThan(redraws, 0, "declined on another device, and the list keeps the row")
    }

    /// Without a network the no counts here at once and goes out later.
    func testDeclinedWithoutANetwork() async throws {
        home.ask("!r:test")
        let model = await looked()
        home.offline = true
        model.decline(try XCTUnwrap(model.requests.first))
        XCTAssertEqual(model.requests, [])
        home.offline = false
        await model.look()
        XCTAssertEqual(writtenMarks.hidden, ["!r:test"])
    }

    /// Blocked first, so the invitation is gone from the sync when the no is written.
    func testDeclinedAfterABlockIsStillWritten() async {
        let isWritten = await home.server.write(.init(hidden: ["!r:test"]))
        XCTAssertTrue(isWritten)
        XCTAssertEqual(writtenMarks.hidden, ["!r:test"])
    }

    /// Asking someone whose request was declined: the server says to answer it, so it comes back.
    func testAHiddenRequestComesBackToBeAnswered() async throws {
        home.ask("!r:test")
        let model = await looked()
        model.decline(try XCTUnwrap(model.requests.first))
        XCTAssertEqual(model.offer(for: other), .ask)
        home.refusal = (409, ["errcode": "DE.IPHONEBLOG.DM_ANSWER", "room_id": "!r:test"])
        do { try await model.checkMayAsk(other); XCTFail("may ask") } catch { XCTAssertEqual(error as? DirectMessagesFailure, .answerTheirs(roomID: "!r:test")) }
        XCTAssertEqual(model.offer(for: other), .answer(.init(id: "!r:test", from: other, text: "Hallo")))
    }

    /// The sheet of a member (hub#241) offers only what can be done now.
    func testOfferedOnlyWhereOneCanWrite() async throws {
        let model = await looked()
        var offer = await model.offerNow(for: other)
        XCTAssertEqual(offer, .ask)
        XCTAssertEqual(offer?.title, "Kontaktanfrage senden…")
        for (status, code) in [(403, "DE.IPHONEBLOG.DM_OFF"), (404, "M_NOT_FOUND"), (429, "DE.IPHONEBLOG.DM_LATER"), (403, "M_FORBIDDEN")] {
            home.refusal = (status, ["errcode": code])
            offer = await model.offerNow(for: other)
            XCTAssertNil(offer, code)
        }
        // Nobody said no: the request itself will say.
        for (status, code) in [(502, ""), (429, "M_LIMIT_EXCEEDED")] {
            home.refusal = (status, ["errcode": code])
            offer = await model.offerNow(for: other)
            XCTAssertEqual(offer, .ask, code)
        }
        home.refusal = nil
        offer = await model.offerNow(for: me)
        XCTAssertNil(offer, "oneself")
        model.setBlocked([other])
        offer = await model.offerNow(for: other)
        XCTAssertNil(offer, "blocked")
        model.setBlocked([])

        // What this device knows already costs no question.
        try await model.ask(other, text: "Hallo")
        let asked = home.count("POST /_matrix/client/v3/createRoom")
        offer = await model.offerNow(for: other)
        XCTAssertEqual(offer?.title, "Anfrage wartet")
        XCTAssertEqual(offer.flatMap(model.route), .sent("!new:test"))
        XCTAssertEqual(home.count("POST /_matrix/client/v3/createRoom"), asked)
    }

    func testOfferedAsAMessageOnceThereIsAConversation() async throws {
        home.ask("!r:test")
        let model = await looked()
        var offer = await model.offerNow(for: other)
        XCTAssertEqual(offer?.title, "Anfrage beantworten")
        XCTAssertEqual(offer.flatMap(model.route), .requests)
        try await model.accept(try XCTUnwrap(model.requests.first))
        offer = await model.offerNow(for: other)
        XCTAssertEqual(offer?.title, "Direktnachricht senden…")
        XCTAssertEqual(offer.flatMap(model.route), .conversation("!r:test", eventID: nil))
        // Blocked, not even that: the profile has the way to lift it.
        model.setBlocked([other])
        offer = await model.offerNow(for: other)
        XCTAssertNil(offer)
    }

    func testWithdrawnByTheOtherOneItIsGone() async {
        home.ask("!r:test")
        let model = await looked()
        home.rooms = [:]
        revision = 1
        await model.look()
        XCTAssertEqual(model.requests, [])
        XCTAssertFalse(model.hasNewRequest)
    }

    func testRequestsOff() async throws {
        home.ask("!r:test")
        let model = await looked()
        XCTAssertEqual(model.answer?.receive, true, "missing means yes")
        try await model.setReceive(false)
        XCTAssertEqual(home.data["de.iphoneblog.dm_settings"]?["receive"] as? Bool, false)
        XCTAssertEqual(model.answer?.receive, false)
        await model.refresh()
        XCTAssertEqual(model.answer?.receive, false)
        XCTAssertEqual(model.requests.count, 1, "open ones stay")
        home.offline = true
        do { try await model.setReceive(true); XCTFail("set") } catch { XCTAssertEqual(error as? DirectMessagesFailure, .noAnswer) }
        XCTAssertEqual(model.answer?.receive, false)
    }

    // MARK: Which rooms are conversations

    /// Only the server's mark, and only once both are in the room; never `m.direct`.
    func testOnlyTheServersMarkMakesAConversation() async {
        home.asked("!g:test", membership: "join")
        home.asked("!element:test", "@jo:test", membership: "join")
        home.rooms["!element:test"]?.mark = nil
        home.asked("!old:test", "@kim:test", membership: "join")
        home.rooms["!old:test"]?.mark = 1
        home.asked("!waits:test", "@uli:test")
        home.data["m.direct"] = ["@jo:test": ["!element:test"]]
        let model = await looked()
        XCTAssertEqual(model.conversationIDs, ["!g:test"])
        XCTAssertEqual(model.waiting.map(\.id), ["!waits:test"])
        // An invitation of another kind, or marked for someone else, is no request.
        home.ask("!r:test")
        home.rooms["!r:test"]?.mark = "@jo:test"
        await model.refresh()
        XCTAssertEqual(model.requests, [])
    }

    func testTheirYesMakesAConversation() async {
        home.asked("!s:test")
        let model = await looked()
        XCTAssertEqual(model.waiting.count, 1)
        home.asked("!s:test", membership: "join", hasJoined: true)
        revision = 1
        await model.look()
        XCTAssertEqual(model.waiting, [])
        XCTAssertTrue(model.isConversation("!s:test"))
    }

    /// The one who left is still named, nobody can write, and a new request can follow.
    func testAConversationTheOtherOneLeft() async {
        home.asked("!s:test", membership: "leave", hasJoined: true)
        let model = await looked()
        XCTAssertEqual(model.conversation("!s:test")?.with, other)
        XCTAssertEqual(model.conversation("!s:test")?.writable, false)
        XCTAssertEqual(model.waiting, [])
        XCTAssertEqual(model.offer(for: other), .ask)
    }

    /// Whose conversations a block silences here (C127).
    func testTheConversationsWithSomeone() async {
        home.asked("!g:test", membership: "join")
        let model = await looked()
        XCTAssertEqual(model.conversations(with: [other]), ["!g:test"])
        XCTAssertEqual(model.conversations(with: ["@jo:test"]), [])
    }

    /// Only the first yes in the room counts; a later one with the same field is somebody's own text.
    func testOnlyTheFirstYesCounts() async {
        let yes: [String: Any] = ["msgtype": "m.emote", "body": "hat deine Anfrage angenommen.", "de.iphoneblog.dm_accepted": true]
        home.asked("!g:test", membership: "join")
        let model = await looked()
        XCTAssertEqual(model.yes, [:], "not written yet")
        home.rooms["!g:test"]?.messages = [("$own", ["body": "Hallo"]), ("$first", yes), ("$later", yes)]
        await model.look()
        XCTAssertEqual(home.count("/messages"), 1, "not at every look")
        now += 60
        await model.look()
        XCTAssertEqual(model.yes, ["!g:test": "$first"])
        now += 60
        await model.look()
        XCTAssertEqual(home.count("/messages"), 2, "known is not asked again")
        let restarted = await looked()
        XCTAssertEqual(restarted.yes, ["!g:test": "$first"])
    }

    /// The server refuses to leave, withdraw or join with a reason, and to delete with one in a
    /// closed conversation.
    func testNothingIsSentWithAReason() async throws {
        home.asked("!s:test")
        home.ask("!r:test", from: "@jo:test")
        let model = await looked()
        try await model.withdraw(try XCTUnwrap(model.waiting.first))
        try await model.accept(try XCTUnwrap(model.requests.first))
        for body in [home.bodies("/leave"), home.bodies("/join/!r:test")] {
            XCTAssertEqual(body.count, 1)
            XCTAssertEqual(body.first?.isEmpty, true)
        }
        ChatConversations.shared.set(["!r:test": .init(name: "Jo", isWritable: false, theirYes: "", myYes: "")])
        defer { ChatConversations.shared.reset() }
        XCTAssertNil(ChatConversations.deletionReason("Tippfehler", in: "!r:test"))
        XCTAssertEqual(ChatConversations.deletionReason("Tippfehler", in: "!room:test"), "Tippfehler")
    }

    /// "Deine Beiträge sind für #one-Mitglieder sichtbar" is not true of a conversation: no notice
    /// there, and it is not used up for the first post in #one.
    func testNoPostingNoticeInAConversation() async {
        ChatConversations.shared.set(["!r:test": .init(name: "Jo", isWritable: true, theirYes: "", myYes: "")])
        defer { ChatConversations.shared.reset() }
        let notice = ChatPostingNotice()
        let mayWrite = await notice.ensureAcknowledged(in: "!r:test")
        XCTAssertTrue(mayWrite)
        XCTAssertFalse(notice.acknowledged)
    }

    /// The invitation's reason is the first message; who came or went has no line.
    func testTheSentenceIsTheFirstMessage() {
        XCTAssertEqual(ChatConversations.sentence(.invited, reason: "Hallo"), "Hallo")
        XCTAssertNil(ChatConversations.sentence(.invited, reason: nil))
        XCTAssertNil(ChatConversations.sentence(.left, reason: "Hallo"))
    }

    // MARK: Read first, then block

    func testABlockReadsFirst() async throws {
        var order: [String] = []
        try await SessionModeration.block(reading: [{ order.append("read 1") }, { order.append("read 2") }]) { order.append("block") }
        XCTAssertEqual(order, ["read 1", "read 2", "block"])
    }

    /// A read that hangs or fails holds nothing up.
    func testABlockNeverWaitsForTheRead() async throws {
        var isBlocked = false
        let start = ContinuousClock.now
        try await SessionModeration.block(reading: [{ try? await Task.sleep(for: .seconds(60)) }], patience: .milliseconds(100)) { isBlocked = true }
        XCTAssertTrue(isBlocked)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
    }

    // MARK: The text

    func testTheTextIsCountedInCodePoints() {
        XCTAssertEqual(DirectMessageText.cleaned(" Hallo\r\nRico\u{2028}du \n"), "Hallo Rico du")
        // "e" and a combining accent are one after NFC; a family emoji is seven.
        XCTAssertEqual(DirectMessageText.count("e\u{301}"), 1)
        XCTAssertEqual(DirectMessageText.count("👨‍👩‍👧‍👦"), 7)
        XCTAssertFalse(DirectMessageText.fits(" \n ", limit: 140))
        XCTAssertTrue(DirectMessageText.fits(String(repeating: "ä", count: 140), limit: 140))
        XCTAssertFalse(DirectMessageText.fits(String(repeating: "ä", count: 141), limit: 140))
    }

    func testTheBuildSwitch() {
        XCTAssertTrue(Brand.directMessages)
    }
}
#else
import XCTest
@testable import iphoneblog

/// A build without direct messages (DirectMessagesOff).
@MainActor
final class DirectMessagesOffTests: XCTestCase {
    func testTheBuildSwitch() {
        XCTAssertFalse(Brand.directMessages)
        XCTAssertFalse(DirectMessages().isOn)
        XCTAssertNil(PushText.accepted("hat deine Anfrage angenommen."))
    }
}
#endif
