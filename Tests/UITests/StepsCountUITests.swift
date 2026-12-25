import XCTest

/// Folgen counts, Stumm shows nothing but what means me, and "Für dich" agrees (C57, C59, C61, C74,
/// C83). What only a running app shows: the server's count reaches the tile, and how soon.
final class StepsCountUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testAFollowedRoomShowsANumberAndAMutedOneOnlyWhatMeansMe() throws {
        try XCTSkipIf(RedDotsRig.isPad, "the hub's tiles are the iPhone's")
        let rig = try RedDotsRig(self, room: "Zahl")
        // Read once: in a room never read, the server's count can hold the invitation too, once
        // Synapse has summed it (event_push_summary).
        try rig.member.readReceipt(rig.anna.send("Anfang", in: rig.room), in: rig.room, thread: nil)
        let app = rig.launch(extra: ["IPHONEBLOG_EXPOSE_BADGES": "1"])
        rig.showRooms(app)
        let tile = rig.roomEntry(app)
        XCTAssertTrue(tile.waitForExistence(timeout: 120), "the room is not listed")
        choose("Folgen", tile, app)
        XCTAssertTrue(wait(30) { (try? rig.member.pushRules("underride").keys.contains { $0.hasSuffix(rig.room) }) == true }, "Folgen wrote no rule")

        var last = ""
        for (n, spoken) in ["1 neuer Beitrag", "2 neue Beiträge", "3 neue Beiträge"].enumerated() {
            let sent = Date()
            last = try rig.anna.send("Post \(n + 1) \(rig.stamp)", in: rig.room)
            var looks: [String] = []
            let isThere = wait(30, every: 0.1) {
                let mark = String(tile.label.drop { $0 != "," })
                if looks.last?.hasSuffix(mark) != true || mark.isEmpty && looks.isEmpty {
                    looks.append(String(format: "%.1f s", Date().timeIntervalSince(sent)) + mark)
                }
                return mark.contains(spoken)
            }
            print("steps-count post \(n + 1): \(looks)")
            XCTAssertTrue(isThere, "no number after post \(n + 1): \(looks)")
            if n > 0 { XCTAssertFalse(looks.contains { $0.hasSuffix(", neu") }, "the number fell back to a dot: \(looks)") }
        }
        XCTAssertTrue(wait(15) { self.badges(app) == [3, 3] }, "tab and icon: \(badges(app))")
        attach(app, "steps-count-followed")

        choose("Stumm", tile, app)
        XCTAssertTrue(wait(15) { RedDotsRig.isClear(tile) }, "on Stumm the room keeps a mark: \(tile.label)")
        XCTAssertTrue(wait(15) { self.badges(app) == [0, 0] }, "tab and icon still count them: \(badges(app))")
        attach(app, "steps-count-muted")

        let mention = try rig.anna.send("Punkte Test: schau mal \(rig.stamp)", in: rig.room, mention: rig.member.userID)
        XCTAssertTrue(wait(30) { tile.label.contains(", 1 Erwähnung") }, "a mention on Stumm: \(tile.label)")
        XCTAssertTrue(wait(15) { self.badges(app) == [1, 1] }, "tab and icon: \(badges(app))")
        app.tabBars.buttons["Für dich"].tap()
        let count = app.staticTexts["foryou.count"]
        XCTAssertTrue(wait(30) { count.exists && count.label == "1 ungelesen" }, "the list: \(count.exists ? count.label : "no count")")
        attach(app, "steps-count-foryou")

        // Off Stumm: what came before the mention is read, on the server too; the mention stays.
        app.tabBars.buttons["one"].tap()
        XCTAssertTrue(wait(15) { tile.isHittable }, "not back on the hub")
        choose("Normal", tile, app)
        XCTAssertTrue(wait(30) { rig.isRead(last) }, "off Stumm, the posts before the mention are not read")
        XCTAssertTrue(rig.isNew(mention), "off Stumm read the mention")
        XCTAssertTrue(tile.label.contains(", 1 Erwähnung"), "the mention lost its number: \(tile.label)")
    }

    /// The tab's number and the icon's (MainView's debug.badges).
    private func badges(_ app: XCUIApplication) -> [Int] {
        app.descendants(matching: .any)["debug.badges"].label.split(separator: " ")
            .compactMap { $0.split(separator: "=").last.flatMap { Int($0) } }
    }

    private func choose(_ step: String, _ tile: XCUIElement, _ app: XCUIApplication) {
        tile.press(forDuration: 1.0)
        let choice = app.buttons[step]
        XCTAssertTrue(choice.waitForExistence(timeout: 10), "no \(step) in the menu")
        choice.tap()
    }

    private func wait(_ seconds: TimeInterval, every pause: TimeInterval = 0.5, _ check: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if check() { return true }
            Thread.sleep(forTimeInterval: pause)
        }
        return check()
    }
}
