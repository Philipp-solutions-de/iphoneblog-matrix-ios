import XCTest

/// "Threads" shows every thread of every room (Thorsten, 2026-12-24; hub#214): no switch, the old
/// ones too, in one order over all rooms; and naming one's own thread pins it (C72).
final class EveryThreadUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The member wrote in none of them, and all are read: the old list never got further than each
    /// room's five newest.
    func testEveryThreadOfEveryRoomIsListedInOrder() throws {
        let rig = try RedDotsRig(self, room: "Viele Threads")
        let second = try rig.anotherRoom(self, "Alte Threads"), empty = try rig.anotherRoom(self, "Ohne Threads")
        // Oldest first: the second room's six lie below all but the first of the other's.
        var expected: [String] = []
        func thread(_ name: String, in room: String) throws {
            let root = try rig.anna.send(name, in: room)
            try rig.anna.send("Antwort zu \(name)", in: room, thread: root)
            expected.insert(name, at: 0)
        }
        try thread("Ganz unten \(rig.stamp)", in: rig.room)
        for number in 1...6 { try thread("Alt \(number) \(rig.stamp)", in: second.id) }
        for number in 1...14 { try thread("Neu \(number) \(rig.stamp)", in: rig.room) }
        // Everything so far counts as read (C53).
        try rig.member.setAccountData("de.iphoneblog.read_base", ["ts": Int(Date().timeIntervalSince1970 * 1000) + 1])

        let app = openThreads(rig)
        XCTAssertFalse(app.buttons["Meine"].exists, "the switch is still there")
        XCTAssertTrue(row(expected[0], app).waitForExistence(timeout: 60), "the newest thread is not listed")
        attach(app, "every-thread-top")
        let seen = scrollThrough(app, stamp: rig.stamp, until: expected.count)
        XCTAssertEqual(seen, expected)
        XCTAssertFalse(app.buttons["threads.more.recent"].exists, "Mehr anzeigen stays at the end")
        attach(app, "every-thread-end")

        // One the member starts on another device while the list is open.
        let mine = "Von mir \(rig.stamp)"
        let root = try rig.member.send(mine, in: rig.room)
        try rig.member.send("Antwort", in: rig.room, thread: root)
        for _ in 0..<12 where !row(expected[0], app).isHittable { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(row(mine, app).waitForExistence(timeout: 40), "a thread started since is not listed")
        // And the first one of a room that had none.
        let first = "Erster \(rig.stamp)"
        let start = try rig.member.send(first, in: empty.id)
        try rig.member.send("Antwort", in: empty.id, thread: start)
        XCTAssertTrue(row(first, app).waitForExistence(timeout: 40), "the first thread of a room is not listed")
        XCTAssertTrue(row(mine, app).exists, "the one before it is gone")
    }

    /// A thread without a name of its own is listed by its start post as it reads now: edited before the app
    /// started, and while the list is open.
    func testAnEditedStartPostNamesItsRow() throws {
        continueAfterFailure = true // two questions, one start
        let rig = try RedDotsRig(self, room: "Titel")
        let before = try rig.anna.send("Vorher alt \(rig.stamp)", in: rig.room), open = try rig.anna.send("Offen alt \(rig.stamp)", in: rig.room)
        for root in [before, open] { try rig.anna.send("Eine Antwort", in: rig.room, thread: root) }
        try rig.anna.edit(before, in: rig.room, to: "Vorher neu \(rig.stamp)")
        let app = openThreads(rig)
        XCTAssertTrue(row("Offen alt \(rig.stamp)", app).waitForExistence(timeout: 60), "the threads are not listed")
        sleep(3)
        attach(app, "threads-edited-before")
        XCTAssertTrue(row("Vorher neu \(rig.stamp)", app).exists, "edited before the start: the row has not the new text")
        XCTAssertFalse(row("Vorher alt \(rig.stamp)", app).exists, "edited before the start: still the old text")
        try rig.anna.edit(open, in: rig.room, to: "Offen neu \(rig.stamp)")
        XCTAssertTrue(row("Offen neu \(rig.stamp)", app).waitForExistence(timeout: 30), "edited while the list is open: the row keeps the old text")
        attach(app, "threads-edited-open")
    }

    /// Old threads with a new reply, away from the room's last posts. A thread just read stands where
    /// its newest reply puts it, not where it began; also once the old replies load with the room's
    /// earlier pages, and after the next start (ios#575).
    func testAThreadJustReadKeepsItsPlace() throws {
        let rig = try RedDotsRig(self, room: "Reihenfolge")
        func title(_ n: Int) -> String { String(format: "Faden %02d %d", n, rig.stamp) }
        let old = try (1...4).map { n in
            let root = try rig.anna.send(title(n), in: rig.room)
            for reply in 1...3 { try rig.anna.send("Alte Antwort \(reply)", in: rig.room, thread: root) }
            return root
        }
        for n in 5...12 { try rig.anna.send("Antwort", in: rig.room, thread: rig.anna.send(title(n), in: rig.room)) }
        for n in 1...60 { try rig.anna.send("Zwischendurch \(n)", in: rig.room) }
        // Everything so far counts as read (C53).
        try rig.member.setAccountData("de.iphoneblog.read_base", ["ts": Int(Date().timeIntervalSince1970 * 1000) + 1])
        let replies = try old.map { try rig.anna.send("Neue Antwort", in: rig.room, thread: $0) }
        for n in 61...99 { try rig.anna.send("Zwischendurch \(n)", in: rig.room) }
        // Read, the room opens at its end and loads its earlier pages from there.
        try rig.member.readReceipt(rig.anna.send("Zwischendurch 100", in: rig.room), in: rig.room, thread: "main")
        let expected = ([4, 3, 2, 1] + (5...12).reversed()).map(title)

        let app = openThreads(rig)
        XCTAssertTrue(row(title(4), app).waitForExistence(timeout: 60), "the thread with the newest reply is not listed")
        for n in 1...4 {
            row(title(n), app).tap()
            XCTAssertTrue(waitUntil(timeout: 40) { rig.isRead(replies[n - 1], root: old[n - 1]) }, "thread \(n) was open and is not read")
            closeThread(app)
        }
        checkOrder(expected, app, "read one after the other")
        loadOldReplies(rig, app)
        checkOrder(expected, app, "the room's earlier pages loaded")

        app.terminate()
        let again = openThreads(rig)
        XCTAssertTrue(row(title(4), again).waitForExistence(timeout: 60), "the thread is not listed after the restart")
        checkOrder(expected, again, "after a restart")
        loadOldReplies(rig, again)
        checkOrder(expected, again, "after a restart, the room's earlier pages loaded")
    }

    func testNamingMyThreadPinsItOnce() throws {
        let rig = try RedDotsRig(self, room: "Benennen")
        let root = try rig.member.send("Mein Start \(rig.stamp)", in: rig.room)
        try rig.member.send("Antwort", in: rig.room, thread: root)
        let app = rig.launch(extra: ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(rig.room)|\(root)"])
        if RedDotsRig.isPad {
            // The wide window starts in the thread's room; its card there opens the thread.
            let card = app.buttons.matching(identifier: "thread-row").firstMatch
            XCTAssertTrue(card.waitUntilHittable(timeout: 120), "no card of the thread in the room")
            card.tap()
        }
        name("Reise \(rig.stamp)", in: app)
        XCTAssertTrue(waitUntil(timeout: 20) { self.isPinned(root, rig) }, "naming did not pin the thread")
        // Taken away by hand, a new name does not bring it back.
        try rig.member.setAccountData("de.iphoneblog.pinned_threads", ["pins": []])
        sleep(3)
        name(" neu", in: app)
        sleep(6)
        XCTAssertFalse(isPinned(root, rig), "a rename pinned the thread again")
    }

    // MARK: Helpers

    private func isPinned(_ root: String, _ rig: RedDotsRig) -> Bool {
        let pins = (try? rig.member.accountData("de.iphoneblog.pinned_threads"))?["pins"] as? [[String: Any]] ?? []
        return pins.contains { $0["event_id"] as? String == root }
    }

    private func name(_ text: String, in app: XCUIApplication) {
        let menu = app.buttons["thread.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 120), "no thread menu")
        // Until the thread is loaded it stands there invisible and off (ThreadHeader).
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true AND isHittable == true"), object: menu)],
                                      timeout: 60), .completed, "the thread menu cannot be tapped")
        menu.tap()
        XCTAssertTrue(app.buttons["thread.rename"].waitForExistence(timeout: 20), "the owner may not name the thread")
        app.buttons["thread.rename"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no alert")
        field.typeText(text)
        app.alerts.buttons["Sichern"].firstMatch.tap()
    }

    /// Back to the list the thread was opened from; beside it on a wide iPad.
    private func closeThread(_ app: XCUIApplication) {
        for button in [app.navigationBars.buttons["BackButton"], app.buttons["thread.back"], app.buttons["Thread schließen"]] where button.exists && button.isHittable {
            button.tap()
            return
        }
    }

    /// Opens the room, goes up to its first posts and comes back to "Threads".
    private func loadOldReplies(_ rig: RedDotsRig, _ app: XCUIApplication) {
        showRooms(rig, app)
        let room = rig.roomEntry(app)
        XCTAssertTrue(room.waitUntilHittable(timeout: 30), "the room is not listed")
        room.tap()
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 60), "the room did not open")
        let first = "Faden 01 \(rig.stamp)"
        for _ in 0..<30 {
            if RedDotsRig.isOnScreen(first, app) { break }
            app.swipeDown(velocity: .fast)
        }
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isOnScreen(first, app) }, "the room's first posts did not load")
        showRooms(rig, app)
        rig.threadsEntry(app).tap()
    }

    /// Where the rooms are listed: the hub, on the iPad the Foyer.
    private func showRooms(_ rig: RedDotsRig, _ app: XCUIApplication) {
        if RedDotsRig.isPad {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foyer'")).firstMatch.tap()
            return
        }
        for _ in 0..<3 where !app.buttons["one.threads"].exists && !app.descendants(matching: .any)["one.coverflow"].exists {
            app.tabBars.buttons["one"].tap()
            sleep(1)
        }
        rig.showRooms(app)
    }

    /// The rows from the top of the list as far as the screen shows them, four at least.
    private func checkOrder(_ expected: [String], _ app: XCUIApplication, _ when: String, line: UInt = #line) {
        XCTAssertTrue(row(expected[0], app).waitForExistence(timeout: 30), "no list, \(when)", line: line)
        // One look at the whole screen: the times in the rows change meanwhile.
        func rows() -> [String] {
            guard let root = try? app.snapshot() else { return [] }
            var rows: [(top: CGFloat, title: String)] = []
            func walk(_ node: XCUIElementSnapshot) {
                if node.elementType == .button, root.frame.contains(node.frame), let title = expected.first(where: { node.label.contains($0) }) {
                    rows.append((node.frame.minY, title))
                }
                node.children.forEach(walk)
            }
            walk(root)
            return rows.sorted { $0.top < $1.top }.map(\.title)
        }
        var seen: [String] = []
        // The dots of the threads just read go first.
        waitUntil(timeout: 15) { seen = rows(); return seen.count >= 4 && seen == Array(expected.prefix(seen.count)) }
        attach(app, "order, \(when)")
        XCTAssertGreaterThanOrEqual(seen.count, 4, "too few rows, \(when)", line: line)
        XCTAssertEqual(seen, Array(expected.prefix(seen.count)), when, line: line)
    }

    private func openThreads(_ rig: RedDotsRig) -> XCUIApplication {
        let app = rig.launch()
        let threads = rig.threadsEntry(app)
        XCTAssertTrue(threads.waitForExistence(timeout: 120), "no way to Threads")
        threads.tap()
        return app
    }

    private func row(_ text: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The list's own rows from top to bottom, by the start post, tapping "Mehr anzeigen" on the way.
    private func scrollThrough(_ app: XCUIApplication, stamp: Int, until count: Int) -> [String] {
        var seen: [String] = []
        let more = app.buttons["threads.more.recent"]
        for _ in 0..<40 {
            let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", " \(stamp)")).allElementsBoundByIndex
                .map { (top: $0.frame.minY, label: $0.label) }.sorted { $0.top < $1.top }
            for row in rows {
                guard let match = row.label.range(of: "(Ganz unten|Alt [0-9]+|Neu [0-9]+) \(stamp)", options: .regularExpression) else { continue }
                let name = String(row.label[match])
                if !seen.contains(name) { seen.append(name) }
            }
            if seen.count >= count { break }
            if more.exists, more.isHittable { more.tap(); sleep(2) } else { app.swipeUp(velocity: .slow) }
        }
        // The end may still offer more: a tap finds out that there is none.
        for _ in 0..<4 {
            if more.exists, more.isHittable { more.tap(); sleep(2) }
            app.swipeUp()
        }
        return seen
    }
}
