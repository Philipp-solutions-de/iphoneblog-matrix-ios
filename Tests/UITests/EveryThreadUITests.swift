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

    func testNamingMyThreadPinsItOnce() throws {
        let rig = try RedDotsRig(self, room: "Benennen")
        let root = try rig.member.send("Mein Start \(rig.stamp)", in: rig.room)
        try rig.member.send("Antwort", in: rig.room, thread: root)
        let app = rig.launch(extra: ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(rig.room)|\(root)"])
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
