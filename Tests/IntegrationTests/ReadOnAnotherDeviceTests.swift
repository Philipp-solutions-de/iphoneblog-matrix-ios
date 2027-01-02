import IBChatKit
import XCTest
@testable import iphoneblog

/// C42, C43 (ios#551): what another device of this account reads or marks reaches the marks here,
/// while the app sits in front and nobody touches it. Against a real Synapse; the other device is
/// plain requests, as the web chat's. The room lies below everything the list shows first.
@MainActor
final class ReadOnAnotherDeviceTests: XCTestCase {
    func testAnIdleAppFollowsAnotherDevice() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"], let other = env["IPHONEBLOG_TEST_USER2"],
              let otherPassword = env["IPHONEBLOG_TEST_PASSWORD2"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let web = try await Device(server: server, user: user, password: password)
        let writer = try await Device(server: server, user: other, password: otherPassword)
        _ = try await web.call("PUT", "/user/\(web.path)/account_data/de.iphoneblog.read_base",
                               ["ts": Int(Date().timeIntervalSince1970 * 1000)])

        // The room under test first, then 30 newer ones, each with a message and a thread reply.
        var rooms: [(id: String, message: String, reply: String)] = []
        addTeardownBlock { [web, writer] in
            // Read first: "Für dich" goes on listing the news of rooms the member has left, and the
            // tests after this one would find their rows below these.
            for room in await web.joined {
                try? await web.readAll(room)
                _ = try? await web.call("POST", "/rooms/\(Device.encode(room))/leave", [:])
            }
            let notes = try? await web.call("GET", "/notifications?limit=200", [:])["notifications"] as? [[String: Any]]
            let left = await web.joined
            let unread = (notes ?? []).filter { left.contains($0["room_id"] as? String ?? "") && $0["read"] as? Bool != true }
            XCTAssertNotNil(notes, "the notifications could not be asked for")
            XCTAssertEqual(unread.count, 0, "news left behind for the tests that follow")
            for device in [web, writer] { _ = try? await device.call("POST", "/logout", [:]) }
        }
        for n in 0...30 {
            let made = try await writer.call("POST", "/createRoom", ["name": "Woanders \(n)", "preset": "private_chat", "invite": [web.userID]])
            let id = try XCTUnwrap(made["room_id"] as? String)
            try await web.join(id)
            let message = try await writer.send("Im Raum", in: id)
            let reply = try await writer.send("Im Thread", in: id, root: message)
            rooms.append((id: id, message: message, reply: reply))
        }
        let room = rooms[0]

        let store = SessionStore(service: "read-on-another-device-tests.\(UUID().uuidString)")
        let model = AppModel(homeserverURL: server, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else {
            return XCTFail("not signed in: \(model.errorMessage ?? "no message")")
        }
        session.news.start()
        session.news.setInFront(true)
        let marks = ChatNewsStore.shared
        func has(_ mark: ChatNews.Mark?) -> Bool { mark != nil && mark != ChatNews.Mark.none }
        let start = await waitFor(90) { rooms.allSatisfy { has(marks.mark(roomID: $0.id)) && has(marks.mark(roomID: $0.id, root: $0.message)) } }
        XCTAssertTrue(start, "not every room and thread is marked to start with")
        // Idle: what the start brought has settled.
        try await Task.sleep(for: .seconds(5))

        // The receipt itself, in the SDK's own store: not there before, there after the read.
        func stored(_ thread: ReadThread, _ event: String) async -> Bool {
            await ReadState.shared.receipts?(room.id, thread).contains(event) == true
        }
        let earlyMain = await stored(.main, room.message), earlyThread = await stored(.thread(room.message), room.reply)
        XCTAssertFalse(earlyMain || earlyThread, "read before anybody read it")

        // One look over all these places, as the phone does it every few seconds.
        let places = marks.placesWithNews
        var spent = rusage(), before = rusage()
        getrusage(RUSAGE_SELF, &before)
        let clock = ContinuousClock(), begin = clock.now
        for place in places { await ReadState.shared.refresh(roomID: place.roomID, root: place.root) }
        let took = begin.duration(to: clock.now)
        getrusage(RUSAGE_SELF, &spent)
        print("look: \(places.count) places in \(took), CPU \(Self.cpu(spent) - Self.cpu(before)) s")

        var sent = clock.now
        try await web.read(room.message, in: room.id, thread: "main")
        let roomRead = await waitFor(15) { marks.newCount(roomID: room.id, root: nil) == 0 }
        let mainStored = await stored(.main, room.message)
        XCTAssertTrue(mainStored, "the room's receipt is not in the SDK's store")
        XCTAssertTrue(roomRead, "the room read on the other device is still new here")
        print("room read elsewhere: seen after \(sent.duration(to: clock.now))")
        XCTAssertTrue(has(marks.mark(roomID: room.id, root: room.message)), "the room's receipt read its thread")

        sent = clock.now
        try await web.read(room.reply, in: room.id, thread: room.message)
        let threadRead = await waitFor(15) { !has(marks.mark(roomID: room.id, root: room.message)) && !has(marks.mark(roomID: room.id)) }
        let threadStored = await stored(.thread(room.message), room.reply)
        XCTAssertTrue(threadStored, "the thread's receipt is not in the SDK's store")
        XCTAssertTrue(threadRead, "the thread read on the other device is still marked here")
        print("thread read elsewhere: seen after \(sent.duration(to: clock.now))")

        // The room's own mark is Matrix's, and the SDK reports it: no hint.
        sent = clock.now
        let roomMark = "/user/\(web.path)/rooms/\(Device.encode(room.id))/account_data/m.marked_unread"
        _ = try await web.call("PUT", roomMark, ["unread": true])
        let roomMarked = await waitFor(15) { has(marks.mark(roomID: room.id)) }
        XCTAssertTrue(roomMarked, "the room marked unread on the other device has no mark here")
        print("room marked unread elsewhere: seen after \(sent.duration(to: clock.now)), \(roomMarked)")
        _ = try await web.call("PUT", roomMark, ["unread": false])
        let roomCleared = await waitFor(15) { !has(marks.mark(roomID: room.id)) }
        XCTAssertTrue(roomCleared, "the room's mark cleared on the other device stays here")

        // A thread's mark is ours: whoever writes it writes the hint after it.
        sent = clock.now
        let flags = "/user/\(web.path)/rooms/\(Device.encode(room.id))/account_data/de.iphoneblog.marked_unread_threads"
        _ = try await web.call("PUT", flags, ["roots": [room.message]])
        let hintPath = "/user/\(web.path)/account_data/\(ReadHint.eventType)"
        _ = try await web.call("PUT", hintPath, ["ts": Int(Date().timeIntervalSince1970 * 1000)])
        let marked = await waitFor(15) { has(marks.mark(roomID: room.id, root: room.message)) }
        XCTAssertTrue(marked, "marked unread on the other device, no mark here")
        print("marked unread elsewhere: seen after \(sent.duration(to: clock.now)), \(marked)")

        // The other way round: opening the marked thread here clears the mark, and says so.
        let hintBefore = try await web.call("GET", hintPath, [:])["ts"] as? Int
        await session.news.sender.read(.seen(room.reply, root: room.message), roomID: room.id)
        let left = try await web.call("GET", flags, [:])["roots"] as? [String], after = try await web.call("GET", hintPath, [:])["ts"] as? Int
        XCTAssertEqual(left, [], "the mark is still on the server")
        XCTAssertNotEqual(hintBefore, after, "the mark was cleared without a hint")

        await model.signOut()
        store.delete()
    }

    private static func cpu(_ usage: rusage) -> Double {
        Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    private func waitFor(_ seconds: Double, _ condition: @MainActor () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    /// Another device, as plain requests.
    @MainActor
    private final class Device {
        let server: String, token: String, userID: String
        private(set) var joined: [String] = []
        private var count = 0
        var path: String { Self.encode(userID) }

        init(server: String, user: String, password: String) async throws {
            let base = server.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let json = try await Self.request(base, "POST", "/login", [
                "type": "m.login.password", "identifier": ["type": "m.id.user", "user": user], "password": password,
            ], token: nil)
            self.server = base
            token = try XCTUnwrap(json["access_token"] as? String)
            userID = try XCTUnwrap(json["user_id"] as? String)
        }

        static func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text }

        func call(_ method: String, _ path: String, _ body: [String: Any]) async throws -> [String: Any] {
            try await Self.request(server, method, path, body, token: token)
        }

        func join(_ room: String) async throws {
            _ = try await call("POST", "/rooms/\(Self.encode(room))/join", [:])
            joined.append(room)
        }

        func send(_ text: String, in room: String, root: String? = nil) async throws -> String {
            var content: [String: Any] = ["msgtype": "m.text", "body": text]
            if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": root] }
            count += 1
            let sent = try await call("PUT", "/rooms/\(Self.encode(room))/send/m.room.message/d\(count)", content)
            return try XCTUnwrap(sent["event_id"] as? String)
        }

        func read(_ event: String, in room: String, thread: String) async throws {
            _ = try await call("POST", "/rooms/\(Self.encode(room))/receipt/m.read/\(Self.encode(event))", ["thread_id": thread])
        }

        /// The room and all its threads: an unthreaded receipt on the newest event.
        func readAll(_ room: String) async throws {
            let page = try await call("GET", "/rooms/\(Self.encode(room))/messages?dir=b&limit=1", [:])
            let newest = try XCTUnwrap((page["chunk"] as? [[String: Any]])?.first?["event_id"] as? String)
            _ = try await call("POST", "/rooms/\(Self.encode(room))/receipt/m.read/\(Self.encode(newest))", [:])
        }

        private static func request(_ server: String, _ method: String, _ path: String, _ body: [String: Any], token: String?) async throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: server + "/_matrix/client/v3" + path)))
            request.httpMethod = method
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            if method != "GET" { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "\(method) \(path)")
            return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }
    }
}
