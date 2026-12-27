import XCTest
@testable import iphoneblog

/// StepsWriter and StepRules against a real Synapse (ios#565, before the beta): the order of the
/// rules the server keeps after the start and after the way back, and two devices of one account
/// starting together. Each run makes fresh accounts through the admin API, so no shared test
/// account is touched. Skipped unless STEPS_SERVER, STEPS_ADMIN and STEPS_ADMIN_PASSWORD are set
/// (a local run only: `UNIT_ONLY=StepsServerTests`).
@MainActor
final class StepsServerTests: XCTestCase {
    struct Account {
        let base: String
        let token: String
        let userID: String
    }

    // The account's #one rooms; push rules may name rooms that do not exist.
    let aus = "!aus:localhost", alt = "!alt:localhost", element = "!element:localhost"
    let hid = "!hid:localhost", fol = "!fol:localhost"
    var ones: [String] { [aus, alt, element, hid, fol] }
    var hidden: Set<String> { [StepRules.key(hid, "$h")] }

    // MARK: The server

    static func call(_ base: String, _ method: String, _ path: String, token: String?, body: Data?) async throws -> Data {
        var request = URLRequest(url: try XCTUnwrap(URL(string: base + path)), timeoutInterval: 20)
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse, userInfo: ["MatrixRESTStatus": status]) }
        return data
    }

    static func json(_ object: Any) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }

    func login(_ base: String, _ user: String, _ password: String) async throws -> Account {
        let data = try await Self.call(base, "POST", "/_matrix/client/v3/login", token: nil, body: Self.json([
            "type": "m.login.password", "identifier": ["type": "m.id.user", "user": user], "password": password,
        ]))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return Account(base: base, token: try XCTUnwrap(object["access_token"] as? String), userID: try XCTUnwrap(object["user_id"] as? String))
    }

    /// A fresh account, signed in on `devices` devices.
    func freshAccount(devices: Int) async throws -> [Account] {
        let env = ProcessInfo.processInfo.environment
        guard let base = env["STEPS_SERVER"], let adminName = env["STEPS_ADMIN"], let adminPassword = env["STEPS_ADMIN_PASSWORD"] else {
            throw XCTSkip("no steps server configured")
        }
        let admin = try await login(base, adminName, adminPassword)
        let host = admin.userID.split(separator: ":").dropFirst().joined(separator: ":")
        let localpart = "steps\(Int(Date().timeIntervalSince1970 * 1000))\(Int.random(in: 100...999))"
        let password = UUID().uuidString
        _ = try await Self.call(base, "PUT", "/_synapse/admin/v2/users/\(MatrixREST.segment("@\(localpart):\(host)"))", token: admin.token,
                                body: Self.json(["password": password, "admin": false]))
        var out: [Account] = []
        for _ in 0..<devices { out.append(try await login(base, localpart, password)) }
        return out
    }

    /// The writer of one device; `delay` holds a call back before it is sent.
    func writer(_ account: Account, delay: @escaping (_ method: String, _ path: String) -> Duration? = { _, _ in nil }) -> StepsWriter {
        let api: StepsWriter.API = { method, path, body in
            if let pause = delay(method, path) { try await Task.sleep(for: pause) }
            return try await Self.call(account.base, method, path, token: account.token, body: body)
        }
        return StepsWriter(api: api, userID: account.userID, hidden: .init(set: { on, room, root in
            await self.setHidden(account, on, room, root)
        }), build: "steps-server-test")
    }

    func hiddenPath(_ account: Account) -> String {
        "/_matrix/client/v3/user/\(MatrixREST.segment(account.userID))/account_data/\(StepsWriter.hiddenType)"
    }

    func setHidden(_ account: Account, _ on: Bool, _ room: String, _ root: String) async -> Bool {
        var list: [[String: Any]] = []
        if let data = try? await Self.call(account.base, "GET", hiddenPath(account), token: account.token, body: nil),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            list = object["hidden"] as? [[String: Any]] ?? []
        }
        list.removeAll { $0["room_id"] as? String == room && $0["event_id"] as? String == root }
        if on { list.append(["room_id": room, "event_id": root, "hidden_ts": 1]) }
        return (try? await Self.call(account.base, "PUT", hiddenPath(account), token: account.token, body: Self.json(["hidden": list]))) != nil
    }

    func put(_ account: Account, _ kind: String, _ id: String, _ body: String) async throws {
        _ = try await Self.call(account.base, "PUT", "/_matrix/client/v3/pushrules/global/\(kind)/\(MatrixREST.segment(id))",
                                token: account.token, body: Data(body.utf8))
    }

    /// Every old form at once: "Aus", the old "Alle", Element's silent rule with a followed
    /// thread, a hidden thread with notifications on, "Alle" alone below a followed thread.
    func seed(_ account: Account) async throws {
        try await put(account, "override", aus, StepRules.json(["conditions": [["kind": "event_match", "key": "room_id", "pattern": aus]], "actions": [String]()]))
        try await put(account, "room", alt, StepRules.json(["actions": StepRules.ring]))
        try await put(account, "room", element, #"{"actions":[]}"#)
        try await put(account, "underride", StepRules.thread(element, "$e"), StepRules.threadBody(element, "$e"))
        try await put(account, "underride", StepRules.thread(hid, "$h"), StepRules.threadBody(hid, "$h"))
        try await put(account, "underride", StepRules.alle(fol), StepRules.alleBody(fol))
        try await put(account, "underride", StepRules.thread(fol, "$f"), StepRules.threadBody(fol, "$f"))
        _ = await setHidden(account, true, hid, "$h")
    }

    /// One device's start, as StepsModel does it: rules first, then the backup, then the repairs.
    func start(_ writer: StepsWriter, me: String) async -> StepRules.StepsData? {
        guard let fresh = await writer.readFresh() else { return nil }
        await writer.lookForBackup()
        let change = StepRules.repairs(oneRooms: ones, rules: fresh.rules, hidden: hidden, steps: fresh.steps, me: me, mentionsOn: true)
        return await writer.apply(change, rules: fresh.rules, steps: fresh.steps)
    }

    /// The account's own rules, kind by kind, in the server's order.
    func own(_ rules: StepRules.Rules) -> [String] {
        ["override", "room", "underride"].flatMap { kind in
            (rules[kind] ?? []).compactMap(StepRules.id).filter { !$0.hasPrefix(".") }.map { "\(kind) \($0)" }
        }
    }

    func read(_ writer: StepsWriter) async throws -> (rules: StepRules.Rules, steps: StepRules.StepsData) {
        let fresh = await writer.readFresh()
        return try XCTUnwrap(fresh, "no answer from the server")
    }

    // MARK: The order on the server

    func testTheStartAndTheWayBackOnARealServer() async throws {
        let accounts = try await freshAccount(devices: 1)
        let account = try XCTUnwrap(accounts.first)
        try await seed(account)
        let w = writer(account)
        let before = try await read(w)
        let result = await start(w, me: account.userID)
        XCTAssertNotNil(result, "the start failed")

        let after = try await read(w)
        let ids = own(after.rules)
        print("steps-server: before \(own(before.rules))")
        print("steps-server: after start \(ids)")
        func at(_ id: String) -> Int { ids.firstIndex(of: id) ?? -1 }
        XCTAssertEqual(StepRules.room(aus, rules: after.rules, steps: after.steps), .stumm, "Aus is Stumm")
        XCTAssertFalse(ids.contains("override \(aus)"), "removal 1")
        XCTAssertFalse(ids.contains("underride \(StepRules.thread(hid, "$h"))"), "removal 2")
        XCTAssertLessThan(at("underride \(StepRules.thread(fol, "$f"))"), at("underride \(StepRules.alleThreads(fol))"), "thread > alle_threads")
        XCTAssertLessThan(at("underride \(StepRules.alleThreads(fol))"), at("underride \(StepRules.alle(fol))"), "alle_threads > alle")
        XCTAssertGreaterThanOrEqual(at("override \(StepRules.liftedMe(element, "$e"))"), 0, "the mention override is there")
        XCTAssertLessThan(at("override \(StepRules.liftedMe(element, "$e"))"), at("override \(StepRules.lifted(element, "$e"))"), "the mention rule on top")
        XCTAssertEqual(StepRules.repairs(oneRooms: ones, rules: after.rules, hidden: hidden, steps: after.steps, me: account.userID,
                                         mentionsOn: true).requests, [], "a second start on the server changes nothing")

        let ok = await w.wayBack(rooms: ones)
        XCTAssertTrue(ok, "the way back failed")
        let back = try await read(w)
        print("steps-server: after the way back \(own(back.rules))")
        XCTAssertEqual(own(back.rules), own(before.rules), "the rules as they were, in their order")
        XCTAssertNotNil(back.steps.back)
    }

    // MARK: A followed article discussion (ios#567)

    /// The unread notifications the server counts in one thread. Each request differs: Synapse keeps
    /// the answer to an identical one for a while.
    func unread(_ account: Account, _ room: String, _ root: String) async throws -> Int {
        let filter: [String: Any] = ["room": ["rooms": [room], "not_rooms": ["!\(UUID().uuidString):x"],
                                              "timeline": ["limit": 1, "unread_thread_notifications": true]]]
        let query = MatrixREST.segment(String(decoding: Self.json(filter), as: UTF8.self))
        let data = try await Self.call(account.base, "GET", "/_matrix/client/v3/sync?timeout=0&filter=\(query)", token: account.token, body: nil)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let joined = ((json?["rooms"] as? [String: Any])?["join"] as? [String: Any])?[room] as? [String: Any]
        let threads = joined?["unread_thread_notifications"] as? [String: [String: Int]]
        return threads?[root]?["notification_count"] ?? 0
    }

    func say(_ account: Account, _ room: String, _ text: String, root: String? = nil) async throws -> String {
        var content: [String: Any] = ["msgtype": "m.text", "body": text, "m.mentions": [String: Any]()]
        if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": root] }
        let path = "/_matrix/client/v3/rooms/\(MatrixREST.segment(room))/send/m.room.message/\(UUID().uuidString)"
        let data = try await Self.call(account.base, "PUT", path, token: account.token, body: Self.json(content))
        return try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["event_id"] as? String)
    }

    /// Followed on the web, then the app's first start: its silence for the Blog room, then the
    /// repairs. A comment there counts; one in another discussion does not.
    func testACommentInAFollowedDiscussionNotifies() async throws {
        let readers = try await freshAccount(devices: 1), writers = try await freshAccount(devices: 1)
        let reader = try XCTUnwrap(readers.first), other = try XCTUnwrap(writers.first)
        let made = try await Self.call(other.base, "POST", "/_matrix/client/v3/createRoom", token: other.token, body: Self.json(["preset": "public_chat"]))
        let blog = try XCTUnwrap((try JSONSerialization.jsonObject(with: made) as? [String: Any])?["room_id"] as? String)
        _ = try await Self.call(reader.base, "POST", "/_matrix/client/v3/join/\(MatrixREST.segment(blog))", token: reader.token, body: Data("{}".utf8))
        // Off for every account, as the app and the web chat set it once.
        _ = try await Self.call(reader.base, "PUT", "/_matrix/client/v3/pushrules/global/underride/.m.rule.message/enabled",
                                token: reader.token, body: Data(#"{"enabled":false}"#.utf8))
        let followed = try await say(other, blog, "Artikel eins"), quiet = try await say(other, blog, "Artikel zwei")
        try await put(reader, "underride", StepRules.thread(blog, followed), StepRules.threadBody(blog, followed))

        let w = writer(reader)
        let first = try await read(w)
        let silence = try XCTUnwrap(StepRules.silenceBlog(blog, rules: first.rules))
        let silenced = await w.send(silence)
        XCTAssertTrue(silenced)
        _ = try await say(other, blog, "vor der Reparatur", root: followed)
        let before = try await unread(reader, blog, followed)
        XCTAssertEqual(before, 0, "the thread's rule alone is silent in the Blog room")

        let result = await start(w, me: reader.userID)
        XCTAssertNotNil(result, "the start failed")
        _ = try await say(other, blog, "danach", root: followed)
        _ = try await say(other, blog, "anderswo", root: quiet)
        let after = try await unread(reader, blog, followed), elsewhere = try await unread(reader, blog, quiet)
        XCTAssertEqual(after, 1, "a comment in the followed discussion")
        XCTAssertEqual(elsewhere, 0, "the other discussions stay quiet")
    }

    // MARK: Two devices

    /// Both start at once; B is held back before its backup PUT, A between every rule it writes.
    func testTwoDevicesStartingTogether() async throws {
        let references = try await freshAccount(devices: 1)
        let reference = try XCTUnwrap(references.first)
        try await seed(reference)
        _ = await start(writer(reference), me: reference.userID)
        let alone = try await read(writer(reference))

        for variant in ["B late with its backup", "A slow between its writes"] {
            let devices = try await freshAccount(devices: 2)
            try await seed(devices[0])
            let original = try await read(writer(devices[0]))
            let me = devices[0].userID
            let a = writer(devices[0]) { method, path in
                variant == "A slow between its writes" && method != "GET" && path.contains("/pushrules/") ? .milliseconds(300) : nil
            }
            let b = writer(devices[1]) { method, path in
                variant == "B late with its backup" && method == "PUT" && path.hasSuffix(StepsMigration.Backup.type) ? .seconds(2) : nil
            }
            async let first = start(a, me: me)
            try await Task.sleep(for: .milliseconds(variant == "A slow between its writes" ? 400 : 0))
            async let second = start(b, me: me)
            _ = await (first, second)

            let end = try await read(a)
            print("steps-server: \(variant): end \(own(end.rules))")
            XCTAssertEqual(Set(own(end.rules)), Set(own(alone.rules)), "\(variant): the same end as one device alone")
            XCTAssertEqual(end.steps.rooms, alone.steps.rooms, variant)
            XCTAssertEqual(StepRules.repairs(oneRooms: ones, rules: end.rules, hidden: hidden, steps: end.steps, me: me, mentionsOn: true).requests,
                           [], "\(variant): nothing left to repair")
            guard case .present(let object) = await a.accountData(StepsMigration.Backup.type),
                  let backup = StepsMigration.Backup(object) else { return XCTFail("\(variant): no backup") }
            XCTAssertEqual(own(backup.rules), own(original.rules), "\(variant): the backup holds the old settings, in their order")
        }
    }
}
