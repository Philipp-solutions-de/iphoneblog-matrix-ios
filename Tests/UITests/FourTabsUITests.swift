import XCTest

/// The four-tab layout (Thorsten, 2026-11-17): #one with its room bar (variant A), Für dich,
/// the Neu divider and the bot badge. Each test writes its own messages as another member.
final class FourTabsUITests: XCTestCase {
    private var room: String { env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "" }

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: #one

    /// A tap on a room's chip opens that room; nothing else changes rooms.
    func testRoomBarSwitchesByTap() throws {
        let app = launch(tab: "chat", room: room)
        let chips = app.buttons.matching(identifier: "one-room")
        XCTAssertTrue(chips.element(boundBy: 1).waitForExistence(timeout: 120), "fewer than two rooms in the bar")
        let raum2 = chips.matching(NSPredicate(format: "label CONTAINS 'Raum 2'")).firstMatch
        raum2.tap()
        XCTAssertTrue(app.textViews["Nachricht an #Raum 2"].waitForExistence(timeout: 60), "Raum 2 did not open")
        XCTAssertTrue(raum2.isSelected, "the chip of the open room is not marked")
        save(app, "room-bar")
        // The tab opens the last room read.
        app.terminate()
        let again = launch(tab: "chat")
        XCTAssertTrue(again.textViews["Nachricht an #Raum 2"].waitForExistence(timeout: 120), "the tab did not open the last room read")
    }

    /// A read-only room (#releases): only the team posts. No composer, one quiet line in its
    /// place (Thorsten, 2026-11-20); the room still opens and shows its messages.
    func testReadOnlyRoomShowsNoComposer() throws {
        let me = try TestServer.signIn(1)
        let team = try TestServer.signIn(2)
        defer { me.signOut(); team.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let releases = try team.createReadOnlyRoom("Releases \(stamp)")
        try team.send("Build \(stamp) ist live", in: releases)
        try me.join(releases)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        try me.addChild(releases, toSpace: space, order: "x\(stamp)")
        let app = launch(tab: "chat", room: releases)
        let line = app.staticTexts["Nur das Team schreibt hier"]
        XCTAssertTrue(line.waitForExistence(timeout: 120), "no line in place of the composer")
        let message = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Build \(stamp) ist live")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 30), "the room's message is not shown")
        XCTAssertFalse(app.buttons["room-send_button"].exists, "a composer in a read-only room")
        XCTAssertFalse(app.textViews.matching(NSPredicate(format: "label BEGINSWITH 'Nachricht an'")).firstMatch.exists, "a text field in a read-only room")
        save(app, "read-only-room")
    }

    // MARK: Für dich

    /// Für dich is an inbox without filters (design A2, Thorsten 2026-12-06): a mention and a
    /// reply in my thread both wait there, the tab's badge counts them; "Alle gelesen" reads both:
    /// the mention goes to the read part, the thread leaves (it stays in #one › Threads).
    func testFuerDichInboxBadgeAndAlleGelesen() throws {
        closeRunningApp()
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        // My own message first: sending moves my read receipt, which would read an older mention.
        let root = try me.send("Fd Thread \(stamp)", in: room)
        try other.send("Fd Erwähnung \(stamp)", in: room, mention: me.userID)
        // A mention: Für dich lists notifications only (ios#413).
        try other.send("Fd Antwort \(stamp)", in: room, mention: me.userID, thread: root)

        let app = launch(tab: "foryou")
        let mentionRow = row(app, "Fd Erwähnung \(stamp)"), threadRow = row(app, "Fd Thread \(stamp)")
        XCTAssertTrue(mentionRow.waitForExistence(timeout: 120) && threadRow.waitForExistence(timeout: 30), "the inbox lacks a mention or a thread")
        XCTAssertTrue(waitForBadge(app, atLeast: 2), "the badge does not count mention and thread: \(badge(app) ?? 0)")
        XCTAssertFalse(app.segmentedControls["foryou.filter"].exists, "Für dich still has filters")
        save(app, "fuer-dich-inbox")

        app.buttons["foryou.markAllRead"].tap()
        XCTAssertTrue(waitForBadge(app, atMost: 0), "Alle gelesen left something unread: \(badge(app) ?? 0)")
        // Read entries stay in the list, open (ios#467); neither says "ungelesen".
        XCTAssertTrue(mentionRow.waitForExistence(timeout: 10), "the read mention left the list")
        XCTAssertFalse(mentionRow.label.contains("ungelesen"), "the mention is still new after Alle gelesen")
        // Read, the thread goes to the read part or leaves; it is in #one › Threads either way.
        XCTAssertTrue(threadRow.waitForNonExistence(timeout: 10) || !threadRow.label.contains("ungelesen"), "the thread is still new after Alle gelesen")
    }

    // MARK: - Helpers

    /// The previous test's app still runs until the next launch. With the channel open it reads
    /// what a test sends before launching, and the Für dich badge counts one short. Not for every
    /// test: the Neu test needs the running app to have synced its room.
    private func closeRunningApp() { XCUIApplication().terminate() }

    private func launch(tab: String, room: String? = nil, extra: [String: String] = [:]) -> XCUIApplication {
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": tab, "IPHONEBLOG_EXPOSE_BADGES": "1",
            "IPHONEBLOG_START_ROOM": room ?? "",
        ].merging(extra) { _, new in new })
        return app
    }

    private func row(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func badge(_ app: XCUIApplication) -> Int? {
        let label = app.descendants(matching: .any)["debug.badges"].label
        guard let part = label.split(separator: " ").first(where: { $0.hasPrefix("foryou=") }) else { return nil }
        return Int(part.dropFirst("foryou=".count))
    }

    /// The thread's count reaches the badge a sync after the mention's.
    private func waitForBadge(_ app: XCUIApplication, atLeast value: Int) -> Bool {
        waitUntil(timeout: 20) { (self.badge(app) ?? Int.min) >= value }
    }

    private func waitForBadge(_ app: XCUIApplication, atMost value: Int) -> Bool {
        waitUntil(timeout: 20) { (self.badge(app) ?? Int.max) <= value }
    }

    private func waitForBadge(_ app: XCUIApplication, above value: Int) -> Bool {
        waitUntil(timeout: 30) { (self.badge(app) ?? Int.min) > value }
    }

    private func save(_ app: XCUIApplication, _ name: String) {
        guard env["IPHONEBLOG_SHOTS"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iphoneblog-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let style = env["IPHONEBLOG_SHOTS_STYLE"].map { "-" + $0 } ?? ""
        try? app.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("\(name)\(style).png"))
    }
}
