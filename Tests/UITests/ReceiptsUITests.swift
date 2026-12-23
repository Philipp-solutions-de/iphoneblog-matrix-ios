import SQLite3
import XCTest

/// The receipts the timelines leave on the server (ChatSession+Receipts.swift):
/// a room read to its newest event moves the unthreaded receipt there, which the Rust SDK's room
/// count needs; and a thread never sends a receipt the server refuses (its root went with the
/// root as its own thread_id, a 400). Each test writes its own messages as another member.
final class ReceiptsUITests: XCTestCase {
    private var room: String { env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "" }

    override func setUp() {
        continueAfterFailure = false
    }

    /// Other people's read receipts show no avatars and no "Gelesen von" under a message
    /// (Philip, 2026-11-20; the website shows none either). Our own receipts still go out, as
    /// the tests below check.
    func testOthersReceiptsShowNoAvatars() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let mine = try me.send("Gelesen? \(Int(Date().timeIntervalSince1970))", in: room)
        try other.readReceipt(mine, in: room, thread: nil)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "room did not open")
        let receipts = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'gelesen von' OR label CONTAINS[c] 'read by'"))
        assertStays(for: 3, "read receipts are shown: \(receipts.allElementsBoundByIndex.map(\.label))") { receipts.count == 0 }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "no-receipt-avatars"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testRoomReadToTheEndMovesTheRoomsReceipt() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        // A clean start: everything up to now read, unthreaded, so no older thread mention holds
        // the receipt back.
        let before = try other.send("Quittung vorher \(stamp)", in: room)
        try me.readReceipt(before, in: room, thread: nil)
        XCTAssertEqual(try storedReceipt(me.userID, in: room, thread: nil), before)
        var last = ""
        for n in 1...3 { last = try other.send("Quittung \(n) \(stamp)", in: room) }

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "room did not open")
        XCTAssertTrue(waitFor(30) { (try? self.storedReceipt(me.userID, in: room, thread: "main")) == last },
                      "the room's receipt did not move to the newest message")
        XCTAssertEqual(try storedReceipt(me.userID, in: room, thread: nil), before, "reading the room read its threads too (C12)")
    }

    /// Philip's #bugs (2026-11-18): a room rule "notify" counts every event, and a reaction's
    /// redaction after the last message stayed counted, because no timeline shows it. Read to
    /// the end, the room's count on the server is 0.
    func testHiddenEventsAfterTheLastMessageAreReadToo() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        // A teardown block, not defer: a failed assertion stops the test with an exception that
        // skips defer, and the rule would stay for every test after.
        let channel = room
        // The app moves the old room rule to the "Alle" underride on start; both go.
        addTeardownBlock {
            try? me.setRoomRule(channel, notify: nil); me.deleteRule("underride", "de.iphoneblog.alle.\(channel)")
            me.signOut(); other.signOut()
        }
        try me.setRoomRule(room, notify: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let before = try other.send("Quittung vorher C \(stamp)", in: room)
        try me.readReceipt(before, in: room, thread: nil)
        let last = try other.send("Quittung letzte C \(stamp)", in: room)
        let reaction = try other.react("👍", to: last, in: room)
        let redaction = try other.redact(reaction, in: room)
        XCTAssertGreaterThan(try me.notificationCount(in: room), 0, "the room rule counts nothing; the test proves nothing")

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "room did not open")
        XCTAssertTrue(waitFor(30) { (try? self.storedReceipt(me.userID, in: room, thread: "main")) == redaction },
                      "the room's receipt is not on the redaction after the last message")
        XCTAssertTrue(waitFor(30) { (try? me.notificationCount(in: room)) == 0 },
                      "the server still counts the room: \((try? me.notificationCount(in: room)) ?? -1), main receipt \((try? self.storedReceipt(me.userID, in: room, thread: "main")) ?? "none"), last \(last), redaction \(redaction)")
    }

    func testOpeningAThreadSendsNoReceiptTheServerRefuses() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let log = try XCTUnwrap(env["IPHONEBLOG_TEST_SYNAPSE_LOG"], "no IPHONEBLOG_TEST_SYNAPSE_LOG")
        let offset = (try? FileManager.default.attributesOfItem(atPath: log)[.size] as? Int) ?? 0
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Quittung Wurzel \(stamp)", in: room)
        let first = try other.send("Quittung Antwort 1 \(stamp)", in: room, thread: root)
        let reply = try other.send("Quittung Antwort 2 \(stamp)", in: room, thread: root)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(root)"])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "thread did not open")
        // Read from the server's database: a sync's receipts can leave out the thread's one.
        XCTAssertTrue(waitFor(60) { (try? self.storedReceipt(me.userID, in: room, thread: root)) == reply }, // 60: a slow CI runner
                      "the thread's receipt is not on its newest reply \(reply): thread \((try? self.storedReceipt(me.userID, in: room, thread: root)) ?? "none"), main \((try? self.storedReceipt(me.userID, in: room, thread: "main")) ?? "none"), unthreaded \((try? self.storedReceipt(me.userID, in: room, thread: nil)) ?? "none"); root \(root), first reply \(first)")
        sleep(3)
        let refused = try refusedReceipts(log, from: offset)
        XCTAssertTrue(refused.isEmpty, "the server refused receipts:\n" + refused.joined(separator: "\n"))
    }

    /// A thread opened on one of its replies instead of its root (a link, a push or a list
    /// that carries the wrong ID): the receipts still name a thread the server knows.
    func testAThreadOpenedOnAReplySendsNoReceiptTheServerRefuses() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let log = try XCTUnwrap(env["IPHONEBLOG_TEST_SYNAPSE_LOG"], "no IPHONEBLOG_TEST_SYNAPSE_LOG")
        let offset = (try? FileManager.default.attributesOfItem(atPath: log)[.size] as? Int) ?? 0
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Quittung Wurzel B \(stamp)", in: room)
        let first = try other.send("Quittung Antwort B1 \(stamp)", in: room, thread: root)
        _ = try other.send("Quittung Antwort B2 \(stamp)", in: room, thread: root)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(first)"])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "thread did not open")
        sleep(8)
        let refused = try refusedReceipts(log, from: offset)
        XCTAssertTrue(refused.isEmpty, "the server refused receipts:\n" + refused.joined(separator: "\n"))
    }

    /// C12, C28 (ios#551): a room read to its end sends its own receipt, "main", and no unthreaded
    /// one, which would read the replies in its threads that nobody saw.
    func testC28ARoomReadToItsEndSendsTheMainReceiptAlone() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let before = try other.send("Quittung vorher D \(stamp)", in: room)
        try me.readReceipt(before, in: room, thread: nil)
        let root = try other.send("Quittung Wurzel D \(stamp)", in: room)
        let reply = try other.send("Quittung Antwort D \(stamp)", in: room, thread: root)
        let last = try other.send("Quittung letzte D \(stamp)", in: room)

        _ = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        XCTAssertTrue(waitFor(120) { (try? self.storedReceipt(me.userID, in: room, thread: "main")) == last },
                      "the room's receipt is not on its newest message")
        sleep(5) // an unthreaded receipt would follow the main one within a second
        XCTAssertEqual(try storedReceipt(me.userID, in: room, thread: nil), before, "the room sent an unthreaded receipt")
        XCTAssertNil(try storedReceipt(me.userID, in: room, thread: root), "the room sent a receipt for its thread")
        XCTAssertFalse(try me.receiptsCover(reply, in: room, thread: root), "a reply nobody saw is read")
    }

    /// A message without replies, opened as a thread: the first post is no part of a thread yet, so
    /// the server refuses a receipt that names one (400). The post belongs to the room (ios#551).
    func testAMessageWithoutRepliesOpenedAsAThreadSendsNoReceiptTheServerRefuses() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let log = try XCTUnwrap(env["IPHONEBLOG_TEST_SYNAPSE_LOG"], "no IPHONEBLOG_TEST_SYNAPSE_LOG")
        // The room is read up to the post before, so the first post is the next to read.
        try me.readReceipt(try other.send("Quittung davor \(Int(Date().timeIntervalSince1970))", in: room), in: room, thread: "main")
        let root = try other.send("Quittung ohne Antwort \(Int(Date().timeIntervalSince1970))", in: room)
        let offset = (try? FileManager.default.attributesOfItem(atPath: log)[.size] as? Int) ?? 0

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(root)"])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "thread did not open")
        // It is read, so a receipt went out: silence alone would prove nothing.
        XCTAssertTrue(waitFor(30) { (try? self.storedReceipt(me.userID, in: self.room, thread: "main")) == root }, "the first post seen is not read")
        sleep(3)
        let refused = try refusedReceipts(log, from: offset)
        XCTAssertTrue(refused.isEmpty, "the server refused receipts:\n" + refused.joined(separator: "\n"))
    }

    // MARK: Helpers

    /// The event of this user's m.read receipt in the room, as Synapse stores it: `thread` nil for
    /// the unthreaded one, "main", or a root's ID. From the test server's database, because a
    /// sync's receipt content has one entry per user and event, so a main and an unthreaded
    /// receipt on the same event hide each other there.
    private func storedReceipt(_ user: String, in room: String, thread: String?) throws -> String? {
        let log = try XCTUnwrap(env["IPHONEBLOG_TEST_SYNAPSE_LOG"], "no IPHONEBLOG_TEST_SYNAPSE_LOG")
        let path = (log as NSString).deletingLastPathComponent + "/homeserver.db"
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            // The test homeserver's database is always there; missing, the setup is broken.
            XCTFail("cannot open \(path)")
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)
        let sql = "SELECT event_id FROM receipts_linearized WHERE room_id = ? AND user_id = ? AND receipt_type = 'm.read' AND "
            + (thread == nil ? "thread_id IS NULL" : "thread_id = ?")
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, room, -1, transient)
        sqlite3_bind_text(statement, 2, user, -1, transient)
        if let thread { sqlite3_bind_text(statement, 3, thread, -1, transient) }
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }

    /// Receipt requests Synapse answered with 400 since `offset` in its access log.
    private func refusedReceipts(_ path: String, from offset: Int) throws -> [String] {
        let handle = try XCTUnwrap(FileHandle(forReadingAtPath: path), "cannot read \(path)")
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        let text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        return text.split(separator: "\n").map(String.init)
            .filter { $0.contains("/receipt/") && $0.contains(" 400 \"") }
    }

    private func waitFor(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let until = Date().addingTimeInterval(seconds)
        repeat {
            if condition() { return true }
            sleep(1)
        } while Date() < until
        return false
    }

    private func launch(_ extra: [String: String]) -> XCUIApplication {
        let app = TestApp.launch(extra)
        return app
    }
}
