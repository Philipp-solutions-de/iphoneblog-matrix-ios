import XCTest
@testable import iphoneblog

/// StepsWriter against a fake server: what protects an account when the migration meets a
/// failing server or a second device (contract 4.1).
@MainActor
final class StepsWriterTests: StepRulesTestCase {
    /// One account on a fake homeserver: its push rules, its account data, and every write.
    @MainActor
    final class Server {
        var rules: StepRules.Rules
        var account: [String: Data] = [:]
        /// "METHOD path" of every call that writes, in order.
        var writes: [String] = []
        /// An error for a call, or nil to answer it.
        var fail: (_ method: String, _ path: String) -> Error? = { _, _ in nil }
        /// Runs before a call is answered (another device in between).
        var before: ((_ method: String, _ path: String) async -> Void)?

        init(rules: StepRules.Rules) { self.rules = rules }

        func call(_ method: String, _ path: String, _ body: Data?, apply: (StepRules.Request) -> Void) async throws -> Data {
            if let before { await before(method, path) }
            if let error = fail(method, path) {
                if method != "GET" { writes.append("\(method) \(path) (failed)") }
                throw error
            }
            if method != "GET" { writes.append("\(method) \(path)") }
            if path == "/_matrix/client/v3/pushrules/" {
                return try JSONSerialization.data(withJSONObject: ["global": rules])
            }
            if let range = path.range(of: "/account_data/") {
                let type = String(path[range.upperBound...])
                if method == "PUT" { account[type] = body; return Data("{}".utf8) }
                guard let data = account[type] else { throw StepsWriterTests.status(404) }
                return data
            }
            let rest = path.replacingOccurrences(of: "/_matrix/client/v3/pushrules/global/", with: "")
            let parts = rest.split(separator: "?", maxSplits: 1).map(String.init)
            let segments = parts[0].split(separator: "/", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
            let after = parts.count > 1 ? parts[1].replacingOccurrences(of: "after=", with: "").removingPercentEncoding : nil
            if method == "DELETE" {
                guard (rules[segments[0]] ?? []).contains(where: { StepRules.id($0) == segments[1] }) else { throw StepsWriterTests.status(404) }
                apply(.delete(kind: segments[0], id: segments[1]))
            } else {
                apply(.put(kind: segments[0], id: segments[1], body: String(decoding: body ?? Data(), as: UTF8.self), after: after))
            }
            return Data("{}".utf8)
        }

        var backup: StepsMigration.Backup? {
            account[StepsMigration.Backup.type].flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                .flatMap(StepsMigration.Backup.init)
        }
    }

    static func status(_ code: Int) -> URLError { URLError(.badServerResponse, userInfo: ["MatrixRESTStatus": code]) }

    let hiddenKey = "!raum:iphoneblog.de|$h"
    var hidden: Set<String> { [hiddenKey] }

    /// An "Aus" room, a hidden thread with notifications on, "Alle" alone in the Blog room.
    var old: StepRules.Rules {
        ["override": [rule(room, notify: false)],
         "underride": [threadRule(room, "$h"), rule(StepRules.alle(blog), notify: true)]]
    }

    func writer(_ server: Server, hiddenSet: @escaping (Bool, String, String) async -> Bool = { _, _, _ in true }) -> StepsWriter {
        StepsWriter(api: { [unowned self] method, path, body in
            try await server.call(method, path, body) { server.rules = self.apply([$0], to: server.rules) }
        }, userID: me, hidden: .init(set: hiddenSet),
           build: "test", now: { Date(timeIntervalSince1970: 1) })
    }

    /// One device's start: read, then repair after the backup.
    func start(_ writer: StepsWriter) async -> StepRules.StepsData? {
        guard let fresh = await writer.readFresh() else { return nil }
        await writer.lookForBackup()
        let change = StepRules.repairs(oneRooms: [room, blog], rules: fresh.rules, hidden: hidden, steps: fresh.steps, me: me, mentionsOn: true)
        return await writer.apply(change, rules: fresh.rules, steps: fresh.steps)
    }

    func own(_ rules: StepRules.Rules) -> [String] {
        ["override", "room", "underride"].flatMap { kind in ids(rules, kind).map { "\(kind) \($0)" } }
    }

    // MARK: The backup cannot be written

    func testABackupThatCannotBeWrittenChangesNothing() async {
        for error in [Self.status(500), Self.status(403), URLError(.timedOut)] {
            let server = Server(rules: old)
            server.fail = { method, path in method == "PUT" && path.hasSuffix(StepsMigration.Backup.type) ? error : nil }
            let result = await start(writer(server))
            XCTAssertNil(result, "\(error)")
            XCTAssertEqual(server.writes, ["PUT /_matrix/client/v3/user/\(MatrixREST.segment(me))/account_data/\(StepsMigration.Backup.type) (failed)"],
                           "only the backup was tried: \(error)")
            XCTAssertEqual(own(server.rules), own(old), "\(error)")
        }
    }

    func testABackupThatCannotBeReadWritesNothing() async {
        for error in [Self.status(500), Self.status(403), URLError(.timedOut)] {
            let server = Server(rules: old)
            server.fail = { method, path in method == "GET" && path.hasSuffix(StepsMigration.Backup.type) ? error : nil }
            let result = await start(writer(server))
            XCTAssertNil(result, "\(error)")
            XCTAssertEqual(server.writes, [], "no write at all: \(error)")
            XCTAssertNil(server.account[StepsMigration.Backup.type])
        }
    }

    func testAHiddenListThatCannotBeWrittenStopsTheChangeAfterTheBackup() async {
        let server = Server(rules: [:])
        let writer = writer(server, hiddenSet: { _, _, _ in false })
        let change = StepRules.writeThread(room: room, root: root, to: .stumm, roomStep: .normal, rules: [:], steps: .init(), me: me, mentionsOn: true)
        let result = await writer.apply(change, rules: [:], steps: .init())
        XCTAssertNil(result)
        XCTAssertNotNil(server.backup, "the backup is first, and stays")
    }

    func testAHiddenListThatCannotBeReadMeansNoBackupAndNoChange() async throws {
        for error in [Self.status(500), URLError(.timedOut)] {
            let server = Server(rules: old)
            server.fail = { method, path in method == "GET" && path.hasSuffix(StepsWriter.hiddenType) ? error : nil }
            let result = await start(writer(server))
            XCTAssertNil(result, "\(error)")
            XCTAssertEqual(server.writes, [], "no backup, no change: \(error)")
        }
        // Read: it goes into the backup as it is; not there (404): an empty list.
        let server = Server(rules: old)
        let list: [String: Any] = ["hidden": [["room_id": room, "event_id": "$h", "hidden_ts": 1]]]
        server.account[StepsWriter.hiddenType] = try JSONSerialization.data(withJSONObject: list)
        _ = await start(writer(server))
        XCTAssertEqual(try XCTUnwrap(server.backup).hidden, AnyHashableJSON(list))
        let empty = Server(rules: old)
        _ = await start(writer(empty))
        XCTAssertEqual(try XCTUnwrap(empty.backup).hidden, AnyHashableJSON([String: Any]()))
    }

    // MARK: Reading fails

    func testRulesThatCannotBeReadWriteNothing() async {
        let server = Server(rules: old)
        server.fail = { method, path in method == "GET" && path == "/_matrix/client/v3/pushrules/" ? Self.status(502) : nil }
        let result = await start(writer(server))
        XCTAssertNil(result)
        XCTAssertEqual(server.writes, [])
    }

    func testAStepsEntryThatCannotBeReadWritesNothing() async {
        let server = Server(rules: old)
        server.fail = { method, path in method == "GET" && path.hasSuffix(StepRules.StepsData.type) ? URLError(.timedOut) : nil }
        let result = await start(writer(server))
        XCTAssertNil(result)
        XCTAssertEqual(server.writes, [])
    }

    // MARK: The backup

    func testTheBackupIsWrittenFirstWithTheOldRules() async throws {
        let server = Server(rules: old)
        let result = await start(writer(server))
        XCTAssertNotNil(result)
        XCTAssertTrue(try XCTUnwrap(server.writes.first).hasSuffix(StepsMigration.Backup.type), "the backup first: \(server.writes)")
        XCTAssertEqual(own(try XCTUnwrap(server.backup).rules), own(old))
        XCTAssertEqual(StepRules.room(room, rules: server.rules, steps: result ?? .init()), .stumm)
    }

    func testABackupThereIsNeverOverwritten() async throws {
        let server = Server(rules: old)
        let earlier = StepsMigration.Backup(ts: 7, build: "earlier", rules: ["room": [rule(blog, notify: false)]], hidden: [String: Any]())
        server.account[StepsMigration.Backup.type] = earlier.body
        let result = await start(writer(server))
        XCTAssertNotNil(result)
        XCTAssertFalse(server.writes.contains { $0.contains(StepsMigration.Backup.type) }, "\(server.writes)")
        XCTAssertEqual(server.backup, earlier)
    }

    // MARK: Two devices

    func testASecondDeviceThatReadsTheRulesBeforeTheFirstChangesThem() async throws {
        let alone = Server(rules: old)
        _ = await start(writer(alone))

        // B reads the old rules; A migrates the whole account; then B goes on with what it read.
        let server = Server(rules: old)
        let a = writer(server), b = writer(server)
        let read = await b.readFresh()
        let fresh = try XCTUnwrap(read)
        _ = await start(a)
        await b.lookForBackup()
        let change = StepRules.repairs(oneRooms: [room, blog], rules: fresh.rules, hidden: hidden, steps: fresh.steps, me: me, mentionsOn: true)
        _ = await b.apply(change, rules: fresh.rules, steps: fresh.steps)

        XCTAssertEqual(own(try XCTUnwrap(server.backup).rules), own(old), "the backup holds the old settings")
        XCTAssertEqual(server.writes.filter { $0.contains(StepsMigration.Backup.type) }.count, 1, "one backup")
        XCTAssertEqual(Set(own(server.rules)), Set(own(alone.rules)), "the same end as one device alone")
        let endRead = await a.readFresh()
        let end = try XCTUnwrap(endRead)
        XCTAssertEqual(StepRules.repairs(oneRooms: [room, blog], rules: end.rules, hidden: hidden, steps: end.steps, me: me, mentionsOn: true).requests,
                       [], "nothing left to repair")
    }

    func testASecondDeviceWhoseBackupLandsAfterTheFirstChangedTheRules() async throws {
        let alone = Server(rules: old)
        _ = await start(writer(alone))

        // B finds no backup; before its backup PUT is answered, A writes its own and migrates.
        let server = Server(rules: old)
        let a = writer(server), b = writer(server)
        var once = true
        server.before = { method, path in
            guard once, method == "PUT", path.hasSuffix(StepsMigration.Backup.type) else { return }
            once = false
            server.before = nil
            _ = await self.start(a)
        }
        _ = await start(b)

        XCTAssertEqual(own(try XCTUnwrap(server.backup).rules), own(old), "the backup holds the old settings, not half-migrated ones")
        XCTAssertEqual(Set(own(server.rules)), Set(own(alone.rules)), "the same end as one device alone")
        let endRead = await a.readFresh()
        let end = try XCTUnwrap(endRead)
        XCTAssertEqual(StepRules.repairs(oneRooms: [room, blog], rules: end.rules, hidden: hidden, steps: end.steps, me: me, mentionsOn: true).requests,
                       [], "nothing left to repair")
    }

    // MARK: The way back

    func testTheWayBackWritesBackFirstAndRestoresTheRooms() async throws {
        let server = Server(rules: old)
        let w = writer(server)
        _ = await start(w)
        let ok = await w.wayBack(rooms: [room, blog])
        XCTAssertTrue(ok)
        let stepsWrites = server.writes.enumerated().filter { $0.element.hasSuffix(StepRules.StepsData.type) }.map(\.offset)
        let wayBackStart = try XCTUnwrap(stepsWrites.last)
        XCTAssertTrue(server.writes[(wayBackStart + 1)...].allSatisfy { $0.contains("/pushrules/") }, "back first (C98)")
        XCTAssertEqual(Set(own(server.rules)), Set(own(old)))
        let entryRead = await w.readFresh()
        let entry = try XCTUnwrap(entryRead).steps
        XCTAssertNotNil(entry.back)
    }

    func testTheWayBackWithoutAReadableBackupChangesNothing() async {
        let server = Server(rules: old)
        server.fail = { method, path in method == "GET" && path.hasSuffix(StepsMigration.Backup.type) ? Self.status(500) : nil }
        let ok = await writer(server).wayBack(rooms: [room, blog])
        XCTAssertFalse(ok)
        XCTAssertEqual(server.writes, [])
    }
}
