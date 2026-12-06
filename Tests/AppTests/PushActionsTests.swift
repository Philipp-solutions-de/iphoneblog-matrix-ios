@testable import iphoneblog
import MediaPlayer
import UserNotifications
import XCTest

/// The buttons under a push (PushActions, PushActionHandler) and the lock screen's skip buttons.
final class PushActionsTests: XCTestCase {
    private func object(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testCategoriesCarryTheButtons() throws {
        let categories = PushActions.categories
        let message = try XCTUnwrap(categories.first { $0.identifier == PushActions.messageCategory })
        XCTAssertEqual(message.actions.map(\.identifier), ["reply", "react", "read"])
        let reply = try XCTUnwrap(message.actions.first as? UNTextInputNotificationAction)
        XCTAssertEqual(reply.title, "Antworten")
        // Background actions: nothing opens, and the lock screen and the watch may answer.
        XCTAssertFalse(message.actions.contains { $0.options.contains(.foreground) })
        XCTAssertFalse(message.actions.contains { $0.options.contains(.authenticationRequired) })
        let article = try XCTUnwrap(categories.first { $0.identifier == PushActions.articleCategory })
        XCTAssertEqual(article.actions.map(\.identifier), ["read"])
        XCTAssertEqual(PushActions.category(fromBot: true), "article")
        XCTAssertEqual(PushActions.category(fromBot: false), "message")
    }

    func testTargetFromUserInfo() {
        XCTAssertNil(PushActions.Target(userInfo: ["room_id": "!r:x"]))
        XCTAssertNil(PushActions.Target(userInfo: ["room_id": "", "event_id": "$e"]))
        let target = PushActions.Target(userInfo: ["room_id": "!r:x", "event_id": "$e", "thread_root": "$root", "sender": "@alex:x"])
        XCTAssertEqual(target, PushActions.Target(roomID: "!r:x", eventID: "$e", threadRoot: "$root", sender: "@alex:x"))
        // The root of a thread is a main-timeline message.
        XCTAssertNil(PushActions.Target(userInfo: ["room_id": "!r:x", "event_id": "$root", "thread_root": "$root"])?.threadRoot)
    }

    func testActionFromIdentifier() {
        XCTAssertEqual(PushActions.action(identifier: "reply", text: "  Passt!\n"), .reply("Passt!"))
        XCTAssertNil(PushActions.action(identifier: "reply", text: "   "))
        XCTAssertEqual(PushActions.action(identifier: "react", text: nil), .react)
        XCTAssertEqual(PushActions.action(identifier: "read", text: nil), .markRead)
        XCTAssertNil(PushActions.action(identifier: UNNotificationDefaultActionIdentifier, text: nil))
        XCTAssertNil(PushActions.action(identifier: UNNotificationDismissActionIdentifier, text: nil))
    }

    func testReplyInTheMainTimelineQuotesAndMentions() throws {
        let target = PushActions.Target(roomID: "!r:x", eventID: "$e", sender: "@alex:x")
        let content = try object(PushActions.json(PushActions.replyContent("Ja", to: target, me: "@me:x")))
        XCTAssertEqual(content["msgtype"] as? String, "m.text")
        XCTAssertEqual(content["body"] as? String, "Ja")
        let relates = try XCTUnwrap(content["m.relates_to"] as? [String: Any])
        XCTAssertNil(relates["rel_type"])
        XCTAssertEqual((relates["m.in_reply_to"] as? [String: Any])?["event_id"] as? String, "$e")
        XCTAssertEqual((content["m.mentions"] as? [String: Any])?["user_ids"] as? [String], ["@alex:x"])
    }

    func testReplyInAThreadStaysInTheThread() throws {
        let target = PushActions.Target(roomID: "!r:x", eventID: "$e", threadRoot: "$root", sender: "@me:x")
        let content = try object(PushActions.json(PushActions.replyContent("Ja", to: target, me: "@me:x")))
        let relates = try XCTUnwrap(content["m.relates_to"] as? [String: Any])
        XCTAssertEqual(relates["rel_type"] as? String, "m.thread")
        XCTAssertEqual(relates["event_id"] as? String, "$root")
        XCTAssertEqual(relates["is_falling_back"] as? Bool, true)
        XCTAssertEqual((relates["m.in_reply_to"] as? [String: Any])?["event_id"] as? String, "$e")
        // Answering one's own message mentions nobody.
        XCTAssertEqual((content["m.mentions"] as? [String: Any])?.isEmpty, true)
    }

    func testReaction() throws {
        let content = try object(PushActions.json(PushActions.reactionContent(to: .init(roomID: "!r:x", eventID: "$e"))))
        let relates = try XCTUnwrap(content["m.relates_to"] as? [String: Any])
        XCTAssertEqual(relates["rel_type"] as? String, "m.annotation")
        XCTAssertEqual(relates["event_id"] as? String, "$e")
        XCTAssertEqual(relates["key"] as? String, "👍")
    }

    func testEachActionSendsWhatItShould() async throws {
        let target = PushActions.Target(roomID: "!r:x", eventID: "$e", threadRoot: "$root", sender: "@alex:x")
        let room = FakeRoom()
        let port = FakePort(room: room)

        try await PushActionHandler.perform(.reply("Schau ich an"), on: target, port: port)
        var calls = await room.calls
        XCTAssertEqual(calls.count, 2)
        XCTAssertTrue(calls[0].hasPrefix("send m.room.message "))
        XCTAssertTrue(calls[0].contains(#""body":"Schau ich an""#))
        XCTAssertEqual(calls[1], "receipt $e in $root")

        await room.reset()
        try await PushActionHandler.perform(.react, on: target, port: port)
        calls = await room.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertTrue(calls[0].hasPrefix("send m.reaction "))

        await room.reset()
        try await PushActionHandler.perform(.markRead, on: .init(roomID: "!r:x", eventID: "$e"), port: port)
        calls = await room.calls
        XCTAssertEqual(calls, ["receipt $e in main"])
        XCTAssertEqual(port.asked, "!r:x")
    }

    func testAFailedSendStopsBeforeTheReceipt() async {
        let room = FakeRoom(failSend: true)
        do {
            try await PushActionHandler.perform(.reply("x"), on: .init(roomID: "!r:x", eventID: "$e"), port: FakePort(room: room))
            XCTFail("no error")
        } catch {}
        let calls = await room.calls
        XCTAssertEqual(calls.count, 1, "a receipt after a failed answer would hide the push's message")
    }

    // MARK: - Now Playing

    func testSkipSeconds() {
        XCTAssertEqual(NowPlayingSkip.seconds(interval: 15, sign: -1, fallback: 15), -15)
        XCTAssertEqual(NowPlayingSkip.seconds(interval: nil, sign: 1, fallback: 30), 30)
        XCTAssertEqual(NowPlayingSkip.seconds(interval: 0, sign: 1, fallback: 30), 30)
    }

    @MainActor
    func testSkipCommandsAreOn() {
        NowPlayingSkip.install()
        let center = MPRemoteCommandCenter.shared()
        XCTAssertTrue(center.skipBackwardCommand.isEnabled)
        XCTAssertTrue(center.skipForwardCommand.isEnabled)
        XCTAssertEqual(center.skipBackwardCommand.preferredIntervals, [15])
        XCTAssertEqual(center.skipForwardCommand.preferredIntervals, [30])
    }
}

private actor FakeRoom: PushActionRoom {
    private(set) var calls: [String] = []
    let failSend: Bool

    init(failSend: Bool = false) { self.failSend = failSend }

    func reset() { calls = [] }

    func send(type: String, content: String) async throws {
        calls.append("send \(type) \(content)")
        if failSend { throw URLError(.notConnectedToInternet) }
    }

    func receipt(eventID: String, threadRoot: String?) async throws {
        calls.append("receipt \(eventID) in \(threadRoot ?? "main")")
    }
}

private final class FakePort: PushActionPort, @unchecked Sendable {
    let roomToGive: FakeRoom
    let userID: String? = "@me:x"
    var asked: String?

    init(room: FakeRoom) { roomToGive = room }

    func room(_ roomID: String) async throws -> PushActionRoom {
        asked = roomID
        return roomToGive
    }
}
