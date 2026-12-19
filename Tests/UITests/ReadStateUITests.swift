import XCTest

/// "Wenn ich eine Erwähnung oder einen Thread lese, muss er auf gelesen gehen" (Thorsten,
/// 2026-11-17), with Matrix's "read up to here" (his decision A): a receipt marks every mention
/// up to it read on the server, the one truth the app and the web share. Each test writes its
/// own messages as another member, so the seeded ones stay as they are.
final class ReadStateUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var room: String { env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "" }

    override func setUp() {
        continueAfterFailure = false
    }

    // 1) @Mentions → a mention in a thread → back: read, the badge one lower. 4) Still read after a relaunch.
    func testThreadMentionTurnsReadAndStaysRead() throws {
        let (me, other) = try accounts()
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Lesetest Wurzel \(stamp)", in: room)
        let mention = try other.send("Lesetest Thread \(stamp)", in: room, mention: me.userID, thread: root)

        var app = launch(tab: "mentions")
        let row = self.row(app, "Lesetest Thread \(stamp)")
        XCTAssertTrue(row.waitForExistence(timeout: 120), "the mention is not in @Mentions")
        XCTAssertTrue(row.label.contains("ungelesen"), "the mention is not unread to start with")
        let before = try XCTUnwrap(mentionsBadge(app))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["thread.header"].waitForExistence(timeout: 30), "the thread did not open")
        sleep(2)
        app.tabBars.buttons["Für dich"].tap()
        XCTAssertTrue(waitUntilRead(row), "the row is still unread after reading the thread")
        XCTAssertTrue(waitForBadge(app, atMost: before - 1), "the badge did not drop")
        XCTAssertTrue(try waitForReceipts(me, mention, thread: root), "no receipt of this account covers it (the web would show it unread)")

        app.terminate()
        app = launch(tab: "mentions")
        let again = self.row(app, "Lesetest Thread \(stamp)")
        XCTAssertTrue(reveal(again, timeout: 120), "the mention left @Mentions")
        sleep(3)
        XCTAssertFalse(again.label.contains("ungelesen"), "unread again after a relaunch")
    }

    // ios#467: a thread mention opened from Für dich is read the moment you are back: it sits in
    // the read part, under the gap, without leaving the tab; read entries need no tap to show. On
    // the iPad the thread opens beside the list, and the entry moves while it is open.
    func testAnEntryReadInItsThreadMovesToTheReadPartAtOnce() throws {
        let (me, other) = try accounts()
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Sofort Wurzel \(stamp)", in: room)
        try other.send("Sofort Thread \(stamp)", in: room, mention: me.userID, thread: root)
        // Another one that stays unread, newer, so the unread part is not empty and the gap shows.
        let otherRoot = try other.send("Bleibt Wurzel \(stamp)", in: room)
        try other.send("Bleibt neu \(stamp)", in: room, mention: me.userID, thread: otherRoot)

        let app = launch(tab: "mentions")
        let row = self.row(app, "Sofort Thread \(stamp)")
        let stays = self.row(app, "Bleibt neu \(stamp)")
        XCTAssertTrue(row.waitForExistence(timeout: 120) && stays.waitForExistence(timeout: 30), "the mentions are not in Für dich")
        XCTAssertTrue(row.label.contains("ungelesen"), "the mention is not unread to start with")
        row.tap()
        // The thread's composer: the iPad's thread beside the list has no header bar.
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        sleep(2)
        if UIDevice.current.userInterfaceIdiom != .pad {
            // A swipe while the thread still loads its root can come to nothing: again, up to three times.
            for _ in 0..<3 where app.textViews["Antworten…"].exists { goBack(app) }
            XCTAssertFalse(app.textViews["Antworten…"].exists, "still in the thread after going back")
        }

        let gap = app.descendants(matching: .any)["foryou.readGap"]
        let moved = waitFor(20) {
            gap.exists && row.exists && !row.label.contains("ungelesen") && row.frame.minY > gap.frame.minY
        }
        attach(app, "foryou-read-at-once")
        XCTAssertTrue(moved, "back from its thread, the entry is not in the read part under the gap")
        XCTAssertTrue(stays.frame.maxY <= gap.frame.minY + 1, "the unread entry is not above the gap")
        XCTAssertFalse(app.buttons["foryou.readToggle"].exists, "read entries are folded away")
    }

    // 2) @Mentions → a mention in the room's own timeline → back: read, on the server too (so
    // the web shows it read). 4) Still read after a relaunch.
    func testRoomMentionTurnsReadAndStaysRead() throws {
        let (me, other) = try accounts()
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        // As after "Alle als gelesen": an unthreaded receipt in the room, which made Synapse
        // ignore every later "main" receipt (Thorsten's account; ChatSession.sendUnthreadedReceipt).
        let earlier = try other.send("Vorher \(stamp)", in: room)
        try me.readReceipt(earlier, in: room, thread: nil)
        let mention = try other.send("Lesetest Raum \(stamp)", in: room, mention: me.userID)

        var app = launch(tab: "mentions")
        let row = self.row(app, "Lesetest Raum \(stamp)")
        XCTAssertTrue(row.waitForExistence(timeout: 120), "the mention is not in @Mentions")
        XCTAssertTrue(row.label.contains("ungelesen"), "the mention is not unread to start with")
        let before = try XCTUnwrap(mentionsBadge(app))
        row.tap()
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 30), "the room did not open")
        sleep(2) // longer than the dwell
        app.tabBars.buttons["Für dich"].tap()
        XCTAssertTrue(waitUntilRead(row), "the row is still unread after reading it in the room")
        XCTAssertTrue(waitForBadge(app, atMost: before - 1), "the badge did not drop")
        XCTAssertTrue(try waitForReceipts(me, mention, thread: nil), "no receipt of this account covers it (the web would show it unread)")

        app.terminate()
        app = launch(tab: "mentions")
        let again = self.row(app, "Lesetest Raum \(stamp)")
        XCTAssertTrue(reveal(again, timeout: 120), "the mention left @Mentions")
        sleep(3)
        XCTAssertFalse(again.label.contains("ungelesen"), "unread again after a relaunch")
    }

    // 5) The other way round: read elsewhere (a second client) → the iPhone clears both kinds.
    func testReadElsewhereClearsOnTheIPhone() throws {
        let (me, other) = try accounts()
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Anderswo Wurzel \(stamp)", in: room)
        let inThread = try other.send("Anderswo Thread \(stamp)", in: room, mention: me.userID, thread: root)
        let inRoom = try other.send("Anderswo Raum \(stamp)", in: room, mention: me.userID)

        let app = launch(tab: "mentions")
        let threadRow = row(app, "Anderswo Thread \(stamp)"), roomRow = row(app, "Anderswo Raum \(stamp)")
        XCTAssertTrue(threadRow.waitForExistence(timeout: 120) && roomRow.waitForExistence(timeout: 30), "mentions missing")
        XCTAssertTrue(threadRow.label.contains("ungelesen") && roomRow.label.contains("ungelesen"), "not unread to start with")

        // The web chat reads both: the thread's receipt; for the room, "main" and, against the
        // Synapse bug (ChatSession.sendUnthreadedReceipt), unthreaded too.
        try me.readReceipt(inThread, in: room, thread: root)
        try me.readReceipt(inRoom, in: room, thread: "main")
        try me.readReceipt(inRoom, in: room, thread: nil)
        // Sync brings it; the list reloads whenever it is shown.
        app.tabBars.buttons["Ich"].tap()
        app.tabBars.buttons["Für dich"].tap()
        XCTAssertTrue(waitUntilRead(threadRow), "a thread read elsewhere is still unread here")
        XCTAssertTrue(waitUntilRead(roomRow), "a room mention read elsewhere is still unread here")
    }

    // 6) A mention newer than what was seen stays unread: the room was read, then the person
    // went to another tab, then the mention came.
    func testAMentionAfterReadingStaysUnread() throws {
        let (me, other) = try accounts()
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let app = launch(tab: "chat", room: room)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        sleep(3)
        app.tabBars.buttons["Ich"].tap()
        sleep(1)
        let mention = try other.send("Danach \(stamp)", in: room, mention: me.userID)
        sleep(5) // sync brings it; the room's timeline is not on screen
        app.tabBars.buttons["Für dich"].tap()
        let row = self.row(app, "Danach \(stamp)")
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the mention is not in @Mentions")
        sleep(2)
        XCTAssertTrue(row.label.contains("ungelesen"), "a mention that came after reading turned read")
        XCTAssertFalse(try me.receiptsCover(mention, in: room, thread: nil), "a receipt covers it although it came after")
    }

    // 3) Für dich › Threads → a thread with new replies → back: read, the badge lower.
    func testThreadsListClearsWhenAThreadIsRead() throws {
        let (me, other) = try accounts()
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try me.send("Mein Thread \(stamp)", in: room)
        // Mentions: Für dich lists notifications only, not every thread I am in (ios#413).
        try other.send("Neue Antwort eins", in: room, mention: me.userID, thread: root)
        try other.send("Neue Antwort zwei", in: room, mention: me.userID, thread: root)

        let app = launch(tab: "foryou")
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "not signed in")
        let threadRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mein Thread \(stamp)")).firstMatch
        XCTAssertTrue(threadRow.waitForExistence(timeout: 30), "the thread is not in Für dich › Threads")
        let unread = NSPredicate(format: "label CONTAINS 'ungelesen'")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: unread, evaluatedWith: threadRow)], timeout: 20), .completed,
                       "the thread is not marked new")
        let before = try XCTUnwrap(mentionsBadge(app))
        threadRow.tap()
        XCTAssertTrue(app.descendants(matching: .any)["thread.header"].waitForExistence(timeout: 30), "the thread did not open")
        sleep(2)
        app.tabBars.buttons["Für dich"].tap()
        // Read, it leaves the inbox (design A2: every thread is in #one › Threads), or shows read.
        let readOrGone = NSPredicate(format: "exists == false OR NOT (label CONTAINS 'ungelesen')")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: readOrGone, evaluatedWith: threadRow)], timeout: 20), .completed,
                       "the thread is still marked new")
        XCTAssertTrue(waitForBadge(app, atMost: before - 1), "the badge did not drop")
    }

    /// "Alle als gelesen" (build 133 did nothing for thread replies): mentions in the timelines
    /// and in threads of both #one rooms → badge 0, no dot, still so after a relaunch, and the
    /// server (which the web reads) has them read.
    func testAlleAlsGelesenClearsTimelinesAndThreads() throws {
        let (me, other) = try accounts()
        defer { me.signOut(); other.signOut() }
        let room2 = try XCTUnwrap(env["IPHONEBLOG_TEST_ROOM2"].flatMap { $0.isEmpty ? nil : $0 }, "no second room")
        try other.join(room2)
        let stamp = Int(Date().timeIntervalSince1970)
        var mentions: [(String, String?)] = []
        for target in [room, room2] {
            // As on Thorsten's account: an unthreaded receipt from an earlier "Alle als gelesen".
            let earlier = try other.send("Früher \(stamp)", in: target)
            try me.readReceipt(earlier, in: target, thread: nil)
            let root = try other.send("Alle Wurzel \(stamp)", in: target)
            mentions.append((try other.send("Alle Zeitleiste \(stamp)", in: target, mention: me.userID), nil))
            mentions.append((try other.send("Alle Thread \(stamp)", in: target, mention: me.userID, thread: root), root))
        }

        var app = launch(tab: "mentions")
        let threadRow = row(app, "Alle Thread \(stamp)")
        XCTAssertTrue(threadRow.waitForExistence(timeout: 120), "the mentions are not listed")
        sleep(3)
        let button = app.buttons["foryou.markAllRead"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no Alle als gelesen")
        button.tap()
        let anyUnread = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'ungelesen'")).firstMatch
        XCTAssertTrue(anyUnread.waitForNonExistence(timeout: 20), "a row still has its dot")
        XCTAssertTrue(waitForBadge(app, atMost: 0), "the badge is not 0")
        for (index, mention) in mentions.enumerated() {
            let target = index < 2 ? room : room2
            XCTAssertTrue(try waitForReceipts(me, mention.0, in: target, thread: mention.1), "no receipt covers a mention (the web would show it unread)")
        }

        app.terminate()
        app = launch(tab: "mentions")
        XCTAssertTrue(reveal(row(app, "Alle Thread \(stamp)"), timeout: 120), "the mentions left the list")
        sleep(4)
        XCTAssertFalse(anyUnread.exists, "a dot is back after a relaunch")
        XCTAssertTrue(waitForBadge(app, atMost: 0), "the badge is back after a relaunch")
    }

    // MARK: - Helpers

    private func accounts() throws -> (TestServer, TestServer) {
        (try TestServer.signIn(1), try TestServer.signIn(2))
    }

    private func launch(tab: String, room: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": tab, "IPHONEBLOG_EXPOSE_BADGES": "1",
            "IPHONEBLOG_START_ROOM": room ?? "",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    /// Back, as a person does it: the swipe from the screen's left edge.
    private func goBack(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        sleep(1)
    }

    private func row(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Read: the row shows without "ungelesen" (in the read part under the gap, ios#467).
    private func waitUntilRead(_ row: XCUIElement, timeout: TimeInterval = 20) -> Bool {
        waitFor(timeout) { row.exists && !row.label.contains("ungelesen") }
    }

    /// The row in the list, read or not: no fold since ios#467.
    private func reveal(_ row: XCUIElement, timeout: TimeInterval) -> Bool {
        row.waitForExistence(timeout: timeout)
    }

    private func waitFor(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return condition()
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func mentionsBadge(_ app: XCUIApplication) -> Int? {
        let label = app.descendants(matching: .any)["debug.badges"].label
        guard let part = label.split(separator: " ").first(where: { $0.hasPrefix("foryou=") }) else { return nil }
        return Int(part.dropFirst("foryou=".count))
    }

    private func waitForBadge(_ app: XCUIApplication, atMost value: Int) -> Bool {
        for _ in 0..<20 {
            if let badge = mentionsBadge(app), badge <= value { return true }
            sleep(1)
        }
        return false
    }



    private func waitForReceipts(_ me: TestServer, _ eventID: String, in target: String? = nil, thread: String?) throws -> Bool {
        for _ in 0..<20 {
            if try me.receiptsCover(eventID, in: target ?? room, thread: thread) { return true }
            sleep(1)
        }
        return false
    }

    private func waitForServer(_ me: TestServer, _ eventID: String, read: Bool) throws -> Bool? {
        var last: Bool?
        for _ in 0..<20 {
            last = try me.mentionIsRead(eventID)
            if last == read { return last }
            sleep(1)
        }
        return last
    }
}
