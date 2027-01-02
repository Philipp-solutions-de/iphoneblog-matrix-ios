import XCTest

/// A jump to one message (hub#164): a tap on a quote, as a search hit or a link does, puts the
/// message in the middle of the screen; one taller than the screen starts at its top edge. Posts
/// of very different heights lie on the way, whose rows the table has not measured yet.
final class JumpUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testAQuoteLeadsToItsMessageInTheMiddle() throws {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        let stamp = Int.random(in: 100_000...999_999)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom("Sprungtest \(stamp)")
        try me.addChild(room, toSpace: space, order: "z\(Int(Date().timeIntervalSince1970))")
        try other.join(room)
        var ids: [Int: String] = [:]
        for n in 1...36 {
            let lines = n == 12 ? 70 : n.isMultiple(of: 3) ? 9 : 1
            let body = "Sprung \(n) \(stamp)" + (1..<lines).map { "\nZeile \($0)" }.joined()
            ids[n] = try other.send(body, in: room)
        }
        try reply("Zurück zu lang \(stamp)", to: try XCTUnwrap(ids[12]), in: room, as: other)
        try reply("Zurück zu kurz \(stamp)", to: try XCTUnwrap(ids[22]), in: room, as: other)

        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
                                  "IPHONEBLOG_READ_START": "1", "IPHONEBLOG_READ_START_WAIT": "40"])
        XCTAssertTrue(app.textViews["room-message_composer"].waitForExistence(timeout: 120), "the room did not open")
        if app.windows.firstMatch.frame.width > 700 {
            // The iPad's Foyer shows its first room while the new one is not in the list yet.
            let entry = app.descendants(matching: .any)["foyer.room.Sprungtest \(stamp)"].firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 60), "the new room is not in the Foyer")
            entry.tap()
        }

        // All posts are new: the room opens on the first one, as for a reader, and the quotes stand
        // at its end. Opened at the end instead, the list goes to the first new post by itself.
        let toEnd = app.buttons["room.jumpToEnd"]
        XCTAssertTrue(toEnd.waitForExistence(timeout: 60), "the room did not open on its first new post")
        toEnd.tap()

        // The light behind a new post, and behind the one jumped to, is no part of the row: dark,
        // before and after it, the quote's element keeps the row's margin (VoiceOver's frame).
        sleep(3) // the new posts have lit up
        let quote = try XCTUnwrap(elements(app).first { $0.identifier == "row-quote" && $0.label.contains("Sprung 22 \(stamp)") }?.frame, "no quote")
        XCTAssertGreaterThan(quote.minX, 10, "the quote's element is as wide as the screen: \(quote)")

        // A short post, between tall ones.
        try tapQuote(app, of: 22, stamp)
        XCTAssertNotNil(waitFor(app, 22, stamp), "the jump did not reach the message")
        attach(app, "jump-light")
        sleep(2) // the glide and the light are over
        let short = try XCTUnwrap(waitFor(app, 22, stamp), "the message went away again")
        attach(app, "jump-middle")
        XCTAssertEqual(short.row.midY, short.visible.midY, accuracy: 60, "not in the middle: \(short)")
        XCTAssertFalse(app.buttons["thread.header"].exists, "the tap on the quote opened a thread, too")
        let texts = elements(app).filter { $0.elementType == .other && $0.identifier != "row-quote" && $0.label.hasPrefix("Sprung ") && $0.frame.height > 0 }
        let beside = try XCTUnwrap(texts.first { $0.label.hasPrefix("Sprung 21 ") || $0.label.hasPrefix("Sprung 23 ") }?.frame, "no message beside it")
        XCTAssertEqual(short.row.minX, beside.minX, accuracy: 1, "the light stays in the row after it has faded: \(short.row), beside it \(beside)")

        // A post taller than the screen, further up.
        app.buttons["room.jumpToEnd"].tap()
        sleep(1)
        try tapQuote(app, of: 12, stamp)
        XCTAssertNotNil(waitFor(app, 12, stamp), "the jump did not reach the long message")
        sleep(2)
        XCTAssertFalse(app.buttons["thread.header"].exists, "the tap on the quote of the long message opened a thread, too")
        let long = try XCTUnwrap(waitFor(app, 12, stamp), "the long message went away again")
        attach(app, "jump-long")
        XCTAssertGreaterThan(long.row.height, long.visible.height, "the long message fits, the test proves nothing")
        XCTAssertEqual(long.row.minY, long.visible.minY, accuracy: 60, "the long message does not start at its top edge: \(long)")
    }

    // MARK: Helpers

    private func reply(_ body: String, to event: String, in room: String, as user: TestServer) throws {
        try user.sendContent(["msgtype": "m.text", "body": body, "m.relates_to": ["m.in_reply_to": ["event_id": event]]], in: room)
    }

    /// Every element of the app, from one snapshot: a query per element took 15 s each.
    private func elements(_ app: XCUIApplication) -> [XCUIElementSnapshot] {
        guard let root = try? app.snapshot() else { return [] }
        var all: [XCUIElementSnapshot] = []
        func walk(_ node: XCUIElementSnapshot) {
            all.append(node)
            node.children.forEach(walk)
        }
        walk(root)
        return all
    }

    private func tapQuote(_ app: XCUIApplication, of number: Int, _ stamp: Int) throws {
        var frame: CGRect?
        for _ in 0..<30 where frame == nil {
            frame = elements(app).first { $0.identifier == "row-quote" && $0.label.contains("Sprung \(number) \(stamp)") }?.frame
            if frame == nil { sleep(1) }
        }
        let quote = try XCTUnwrap(frame, "no quote of message \(number)")
        // Its top left: a long quote reaches under the composer.
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: quote.minX + 30, dy: quote.minY + min(15, quote.height / 2))).tap()
    }

    /// Where the message's own text stands (its label starts with the text, a quote's with the
    /// sender; the text view inside has no frame), and the part of the screen between the room's
    /// bar, on the iPad the top of the room's card, and the composer; nil when it does not come on screen.
    private func waitFor(_ app: XCUIApplication, _ number: Int, _ stamp: Int) -> (row: CGRect, visible: CGRect)? {
        for _ in 0..<15 {
            let all = elements(app)
            if let row = all.first(where: { $0.elementType == .other && $0.identifier != "row-quote" && $0.label.hasPrefix("Sprung \(number) \(stamp)") })?.frame,
               let composer = all.first(where: { $0.identifier == "room-message_composer" })?.frame,
               let top = all.first(where: { $0.identifier == "one.roomBar.back" })?.frame.maxY
                   ?? all.first(where: { $0.elementType == .table && $0.frame.minX <= composer.midX && $0.frame.maxX >= composer.midX })?.frame.minY,
               row.maxY > top, row.minY < composer.minY {
                return (row, CGRect(x: 0, y: top, width: composer.width, height: composer.minY - top))
            }
            sleep(1)
        }
        return nil
    }
}
