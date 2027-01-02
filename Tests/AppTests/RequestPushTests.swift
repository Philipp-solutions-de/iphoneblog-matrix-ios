#if DIRECT_MESSAGES
import XCTest
@testable import iphoneblog

/// The notification for a request (ios#659): who asks, no message, and gone once it is answered.
@MainActor
final class RequestPushTests: XCTestCase {
    private let me = "@ich:test", other = "@rico:test"

    private func answer(name: String? = "Rico", asked: String = "@ich:test", key: String = "invite_state") -> [String: Any] {
        var person: [String: Any] = ["membership": "join"]
        person["displayname"] = name
        let state: [[String: Any]] = [
            ["type": "m.room.create", "state_key": "", "sender": other, "content": ["de.iphoneblog.dm": asked]],
            ["type": "m.room.member", "state_key": other, "sender": other, "content": person],
            ["type": "m.room.member", "state_key": me, "sender": other, "content": ["membership": "invite", "reason": "Hallo"]],
        ]
        return ["rooms": ["!r:test": [key: state]]]
    }

    func testTheNameOfTheOneWhoAsks() {
        XCTAssertEqual(RequestPush.name(in: answer(), roomID: "!r:test", me: me), "Rico")
        XCTAssertEqual(RequestPush.name(in: answer(key: "stripped_state"), roomID: "!r:test", me: me), "Rico")
        XCTAssertEqual(RequestPush.name(in: answer(name: nil), roomID: "!r:test", me: me), "rico")
        XCTAssertFalse(RequestPush.body(name: "Rico").contains("Hallo"))
    }

    /// The server tells by the pusher which devices open a push for a request; the rest of a push for a
    /// message stays as it was, and is none for a request.
    func testThePusherSaysThatRequestsOpen() throws {
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(ChatSession.pushPayload.utf8)) as? [String: Any])
        XCTAssertEqual(payload["de.iphoneblog.requests"] as? Int, 1)
        let aps = try XCTUnwrap(payload["aps"] as? [String: Any])
        XCTAssertEqual(aps["mutable-content"] as? Int, 1)
        XCTAssertEqual(aps["category"] as? String, "message")
        XCTAssertNotNil(aps["alert"])
        var push = payload
        push["room_id"] = "!r:test"
        push["event_id"] = "$e"
        XCTAssertFalse(PushActions.isRequest(push))
        XCTAssertNotNil(PushActions.Target(userInfo: push))
    }

    func testNoNameWithoutAnOpenRequest() {
        XCTAssertNil(RequestPush.name(in: answer(), roomID: "!other:test", me: me))
        XCTAssertNil(RequestPush.name(in: answer(asked: other), roomID: "!r:test", me: me), "asked by this account")
        XCTAssertNil(RequestPush.name(in: ["rooms": [:]], roomID: "!r:test", me: me))
        XCTAssertNil(RequestPush.name(in: [:], roomID: "!r:test", me: me))
    }

    /// No answer, no 👍, no reading: whatever handles a message push leaves this one alone.
    func testItIsNoMessage() {
        for mark in [true, 1, "true", "1"] as [Any] {
            let info: [AnyHashable: Any] = ["room_id": "!r:test", "event_id": "$e", "request": mark]
            XCTAssertTrue(PushActions.isRequest(info), "\(mark)")
            XCTAssertNil(PushActions.Target(userInfo: info), "\(mark)")
            XCTAssertNil(ReadPushCounts.Push(id: "p", userInfo: info), "\(mark)")
        }
        XCTAssertFalse(PushActions.isRequest(["room_id": "!r:test", "event_id": "$e"]))
        XCTAssertFalse(PushActions.isRequest(["request": false]))
    }

    private final class Shelf: PushShelf {
        var pushes: [(id: String, userInfo: [AnyHashable: Any])]
        init(_ pushes: [(id: String, userInfo: [AnyHashable: Any])]) { self.pushes = pushes }
        func delivered() async -> [(id: String, userInfo: [AnyHashable: Any])] { pushes }
        func remove(_ ids: [String]) { pushes.removeAll { ids.contains($0.id) } }
    }

    func testOnlyTheNotificationsOfOpenRequestsStay() async {
        let shelf = Shelf([("open", ["room_id": "!r:test", "request": true]), ("done", ["room_id": "!s:test", "request": true]),
                           ("unnamed", ["request": true]), ("message", ["room_id": "!s:test", "event_id": "$e"])])
        await RequestPushes.sweep(open: ["!r:test"], shelf: shelf)
        XCTAssertEqual(shelf.pushes.map(\.id), ["open", "unnamed", "message"])
        await RequestPushes.sweep(open: [], shelf: shelf)
        XCTAssertEqual(shelf.pushes.map(\.id), ["message"])
    }
}
#endif
