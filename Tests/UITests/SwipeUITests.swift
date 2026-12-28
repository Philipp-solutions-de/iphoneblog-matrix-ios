import XCTest

/// Swipes on a message. Right as in Apple Mail (hub#145): a full swipe opens its thread, or inside
/// a thread quotes it; a short one leaves the row open with its buttons. Left: the menu with its
/// reactions. A swipe from the screen's left edge still goes back.
final class SwipeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Sends a message of its own and opens the channel on it; returns the app and the row's text.
    /// Other tests leave GIFs and photos at the channel's end, so the screen's middle may fall
    /// between two pictures (2026-11-20): the swipe goes along this message instead.
    private func openChannel(text given: String? = nil) throws -> (XCUIApplication, XCUIElement) {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"], let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let text = given ?? "Swipe \(Int(Date().timeIntervalSince1970))"
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        _ = try me.send(text, in: room)
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
        ])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        // The row's label holds sender, time and text together.
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the test's own message is not in the channel")
        sleep(2)
        return (app, row)
    }

    /// A drag that starts on the message itself, `from` across its width, and moves `by` a share
    /// of the screen's width.
    private func swipe(_ app: XCUIApplication, on row: XCUIElement, from: CGFloat, by: CGFloat,
                       velocity: XCUIGestureVelocity = .fast) {
        // A drag at the screen's lower edge is the system's: on an iPad it shrinks the app's window,
        // for the tests after this one too.
        XCTAssertLessThan(row.frame.midY, app.frame.height - 60, "the message is not on screen")
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: app.frame.width * by, dy: 0)),
                    withVelocity: velocity, thenHoldForDuration: 0.05)
    }

    /// The swipe back from the page's left edge. On a wide iPad held upright the room list stands at
    /// the screen's edge and the thread beside it: the thread's own left edge counts there (ios#662).
    private func swipeBack(_ app: XCUIApplication, y: CGFloat) throws {
        var from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: y)), by = 0.845
        if UIDevice.current.userInterfaceIdiom == .pad {
            sleep(2)
            let list = try XCTUnwrap(app.tables.allElementsBoundByIndex.map(\.frame).max { $0.minX < $1.minX }, "no list in the thread")
            from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: list.minX + 2, dy: app.frame.height * 0.35))
            by = 0.6
        }
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: app.frame.width * by, dy: 0)),
                   withVelocity: .default, thenHoldForDuration: 0.1)
    }

    /// A start in a thread (IPHONEBLOG_START_THREAD). The iPad's wide window starts in the thread's
    /// room; its card there, the lowest one, opens it. `last`: the room's last message.
    private func waitForTheThread(_ app: XCUIApplication, last: String) throws {
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", last))
                .firstMatch.waitForExistence(timeout: 120), "the room does not show its end")
            sleep(2)
            let cards = app.buttons.matching(identifier: "thread-row").allElementsBoundByIndex.filter(\.isHittable)
            try XCTUnwrap(cards.max { $0.frame.minY < $1.frame.minY }, "no card of the thread in the room").tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["thread.header"].waitForExistence(timeout: 120), "the thread did not open")
    }

    private func quoteButton(_ app: XCUIApplication) -> XCUIElement { app.buttons["message.swipe.quote"] }
    private func threadButton(_ app: XCUIApplication) -> XCUIElement { app.buttons["message.swipe.thread"] }

    /// The quote above the composer (QuoteReplyUITests).
    private func composerQuote(_ app: XCUIApplication, _ quoted: String) -> XCUIElement {
        app.staticTexts.matching(identifier: "room-message_composer")
            .matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Als Antwort auf", quoted)).firstMatch
    }

    func testSwipeRightOpensTheThread() throws {
        let (app, row) = try openChannel()
        swipe(app, on: row, from: 0.3, by: 0.6)
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 20), "swipe right did not open the thread")

        // Swipe-back from the edge still leaves the thread.
        try swipeBack(app, y: 0.5)
        XCTAssertTrue(app.textViews["Antworten…"].waitForNonExistence(timeout: 10), "swipe-back from the edge did not leave the thread")
    }

    /// A short swipe leaves the row open with both buttons and runs neither; a tap on the message
    /// or a scroll closes it, and each button does what it says.
    func testShortSwipeRightOffersQuoteAndThread() throws {
        let text = "Kurzwisch \(Int(Date().timeIntervalSince1970))"
        let (app, row) = try openChannel(text: text)
        let quote = quoteButton(app), thread = threadButton(app)

        swipe(app, on: row, from: 0.3, by: 0.3, velocity: .slow)
        XCTAssertTrue(quote.waitForExistence(timeout: 5) && thread.exists, "a short swipe did not leave both buttons")
        XCTAssertEqual(quote.label, "Zitieren")
        XCTAssertEqual(thread.label, "Thread öffnen")
        XCTAssertFalse(app.descendants(matching: .any)["thread.header"].exists, "a short swipe opened the thread")
        attach(app, "swipe-right-channel")

        // A tap on the message closes the row and does not open the thread.
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: quote.frame.maxX + 40, dy: quote.frame.midY)).tap()
        XCTAssertTrue(quote.waitForNonExistence(timeout: 5), "a tap on the message did not close the row")
        XCTAssertFalse(app.descendants(matching: .any)["thread.header"].waitForExistence(timeout: 2), "the tap opened the thread")

        // So does a scroll.
        swipe(app, on: row, from: 0.3, by: 0.3, velocity: .slow)
        XCTAssertTrue(quote.waitForExistence(timeout: 5), "the row did not open again")
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        // Slowly, with a stop: a fling carries the iPad's long page further than the way back.
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 60)),
                     withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(quote.waitForNonExistence(timeout: 5), "a scroll did not close the row")
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -200)),
                     withVelocity: .slow, thenHoldForDuration: 0.1)
        sleep(1)

        swipe(app, on: row, from: 0.3, by: 0.3, velocity: .slow)
        XCTAssertTrue(quote.waitUntilHittable(timeout: 5), "no \"Zitieren\" to tap")
        quote.tap()
        XCTAssertTrue(composerQuote(app, text).waitForExistence(timeout: 15), "\"Zitieren\" did not quote the message")
        XCTAssertTrue(quote.waitForNonExistence(timeout: 5), "the row stayed open after \"Zitieren\"")
        attach(app, "swipe-right-quoted")
        // The room keeps its draft for the next test: drop the quote.
        app.buttons["Schließen"].firstMatch.tap()
        XCTAssertTrue(composerQuote(app, text).waitForNonExistence(timeout: 5), "the quote did not go")

        swipe(app, on: row, from: 0.3, by: 0.3, velocity: .slow)
        XCTAssertTrue(thread.waitUntilHittable(timeout: 5), "no \"Thread öffnen\" to tap")
        thread.tap()
        XCTAssertTrue(app.descendants(matching: .any)["thread.header"].waitForExistence(timeout: 20), "\"Thread öffnen\" did not open the thread")
    }

    /// Inside a thread a short swipe offers "Zitieren" alone, a full swipe quotes at once, no other
    /// thread opens, and the swipe from the screen's edge still goes back.
    func testSwipeRightQuotesInsideAThread() throws {
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let other = try TestServer.signIn(2)
        defer { other.signOut() }
        try? other.join(room)
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Wischthread \(stamp)", in: room)
        try other.send("Wischantwort \(stamp)", in: room, thread: root)
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(room)|\(root)"])
        let header = app.descendants(matching: .any).matching(identifier: "thread.header")
        try waitForTheThread(app, last: "Wischthread \(stamp)")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Wischantwort \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the reply is not in the thread")
        sleep(2)

        swipe(app, on: row, from: 0.3, by: 0.2, velocity: .slow)
        XCTAssertTrue(quoteButton(app).waitForExistence(timeout: 5), "a short swipe did not leave \"Zitieren\"")
        XCTAssertFalse(threadButton(app).exists, "\"Thread öffnen\" inside a thread")
        XCTAssertFalse(composerQuote(app, "Wischantwort \(stamp)").exists, "a short swipe quoted at once")
        attach(app, "swipe-right-thread")
        // Swiped back, the row closes and nothing runs.
        swipe(app, on: row, from: 0.6, by: -0.3, velocity: .slow)
        XCTAssertTrue(quoteButton(app).waitForNonExistence(timeout: 5), "a swipe back did not close the row")
        XCTAssertFalse(composerQuote(app, "Wischantwort \(stamp)").exists, "a swipe back quoted")

        swipe(app, on: row, from: 0.3, by: 0.6)
        XCTAssertTrue(composerQuote(app, "Wischantwort \(stamp)").waitForExistence(timeout: 15), "a full swipe did not quote")
        XCTAssertFalse(quoteButton(app).exists, "the row stayed open after a full swipe")
        XCTAssertEqual(header.count, 1, "a second thread opened")
        attach(app, "swipe-right-thread-quoted")

        try swipeBack(app, y: 0.4)
        XCTAssertTrue(header.firstMatch.waitForNonExistence(timeout: 10), "swipe-back from the edge did not leave the thread")
    }

    /// The swipe's buttons leave the reactions under the message free (hub#240): inside a thread and
    /// in the channel, with one reaction and with several, on a short and on a long message.
    func testSwipeButtonsLeaveTheReactionsFree() throws {
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        try? other.join(room)
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Reaktionsthread \(stamp)", in: room)
        // Two people in turn: each message shows its sender's name.
        for (sender, name, keys) in [(other, "Eine", ["👍"]), (me, "Drei", ["👍", "👀", "🙌"]), (other, "Lang", ["👍"])] {
            for (place, thread) in [("Thread", root), ("Raum", nil)] {
                let more = name == "Lang" ? String(repeating: " und noch ein paar Worte dazu", count: 8) : ""
                let event = try sender.send("\(name) \(place) \(stamp)\(more)", in: room, thread: thread)
                for key in keys { _ = try other.react(key, to: event, in: room) }
            }
        }

        for (place, start) in [("Thread", ["IPHONEBLOG_START_THREAD": "\(room)|\(root)"]), ("Raum", ["IPHONEBLOG_START_ROOM": room])] {
            let app = TestApp.launch(start.merging(["IPHONEBLOG_START_TAB": "chat"]) { $1 })
            if place == "Thread" {
                try waitForTheThread(app, last: "Lang Raum \(stamp)")
            }
            for name in ["Eine", "Drei", "Lang"] {
                let text = "\(name) \(place) \(stamp)"
                let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 120), "\"\(text)\" is not on screen")
                sleep(2)
                // At the message's last line, right above its reactions; far enough for the row to stay
                // open, not for a full swipe.
                let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 1)).withOffset(CGVector(dx: 0, dy: -6))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: place == "Thread" ? 90 : 150, dy: 0)),
                           withVelocity: .slow, thenHoldForDuration: 0.05)
                let quote = quoteButton(app)
                XCTAssertTrue(quote.waitForExistence(timeout: 5), "\"\(text)\": no \"Zitieren\"")
                sleep(1)
                attach(app, "swipe-reactions-\(place)-\(name)")
                let reactions = app.buttons.matching(NSPredicate(format: "label CONTAINS '👍' OR label CONTAINS '👀' OR label CONTAINS '🙌'"))
                    .allElementsBoundByIndex.map(\.frame)
                XCTAssertFalse(reactions.isEmpty, "\"\(text)\": no reaction on screen")
                for button in [quote, threadButton(app)] where button.exists {
                    for reaction in reactions {
                        XCTAssertFalse(button.frame.insetBy(dx: 1, dy: 1).intersects(reaction),
                                       "\"\(text)\": \(button.label) \(button.frame) lies over a reaction \(reaction)")
                    }
                }
                // A tap beside the buttons closes the row, as in testShortSwipeRightOffersQuoteAndThread.
                app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: quote.frame.maxX + 40, dy: quote.frame.midY)).tap()
                XCTAssertTrue(quote.waitForNonExistence(timeout: 5), "\"\(text)\": the row stayed open")
            }
            app.terminate()
        }
    }

    /// The first button starts at the left edge of the message column, as in Apple Mail, and the whole
    /// row moves, the sender's name too (hub#210): in the channel and inside a thread, in light and
    /// dark; on an iPad beside the sidebar, held upright and sideways.
    func testTheSwipesButtonsStartAtTheColumnsEdge() throws {
        continueAfterFailure = true // each place and appearance is measured, and has its picture
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        defer { XCUIDevice.shared.orientation = .portrait }
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        try? other.join(room)
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Randthread \(stamp)", in: room)
        // Two people in turn: each message shows its sender's name.
        for (place, thread) in [("Thread", root), ("Raum", nil)] {
            _ = try me.send("Davor \(place) \(stamp)", in: room, thread: thread)
            let event = try other.send("Rand \(place) \(stamp): Der Knopf beginnt am linken Rand, wie in Mail.", in: room, thread: thread)
            _ = try other.react("👍", to: event, in: room)
        }

        for appearance in ["light", "dark"] {
            for (place, start) in [("Thread", ["IPHONEBLOG_START_THREAD": "\(room)|\(root)"]), ("Raum", ["IPHONEBLOG_START_ROOM": room])] {
                let app = TestApp.launch(start.merging(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_APPEARANCE": appearance]) { $1 })
                if place == "Thread" { try waitForTheThread(app, last: "Rand Raum \(stamp)") }
                for side in pad ? [UIDeviceOrientation.portrait, .landscapeLeft] : [.portrait] {
                    XCUIDevice.shared.orientation = side
                    let name = "\(place)-\(appearance)\(side == .portrait ? "" : "-quer")"
                    let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Rand \(place) \(stamp)")).firstMatch
                    XCTAssertTrue(row.waitForExistence(timeout: 120), "\(name): the message is not on screen")
                    sleep(3)
                    let before = row.frame
                    let middle = CGPoint(x: before.midX, y: before.midY)
                    let column = try XCTUnwrap(app.tables.allElementsBoundByIndex.map(\.frame).first { $0.contains(middle) }, "\(name): no list around the message")
                    // The name on the message's own row: the lowest one above it.
                    let names = app.descendants(matching: .any).matching(identifier: "row.senderName").allElementsBoundByIndex
                    let sender = try XCTUnwrap(names.filter { column.contains($0.frame) && $0.frame.minY < before.midY }.max { $0.frame.minY < $1.frame.minY },
                                               "\(name): no sender's name on the row")
                    let senderBefore = sender.frame.minX

                    let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
                    from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: place == "Thread" ? 90 : 150, dy: 0)),
                               withVelocity: .slow, thenHoldForDuration: 0.05)
                    let first = place == "Thread" ? quoteButton(app) : threadButton(app)
                    XCTAssertTrue(first.waitForExistence(timeout: 5), "\(name): a short swipe left no button")
                    sleep(1)
                    attach(app, "swipe-edge-\(name)")
                    print("D210 \(name) column \(column) first \(first.frame) quote \(quoteButton(app).frame) row \(before) -> \(row.frame) sender \(senderBefore) -> \(sender.frame.minX)")
                    XCTAssertEqual(first.frame.minX, column.minX, accuracy: 1.5, "\(name): the first button does not start at the column's edge")
                    XCTAssertGreaterThan(sender.frame.minX, senderBefore + 50, "\(name): the sender's name did not move with the row")
                    XCTAssertLessThan(quoteButton(app).frame.maxX, sender.frame.minX, "\(name): a button lies over the row")
                    app.coordinate(withNormalizedOffset: .zero)
                        .withOffset(CGVector(dx: quoteButton(app).frame.maxX + 90, dy: first.frame.midY)).tap()
                    XCTAssertTrue(first.waitForNonExistence(timeout: 5), "\(name): a tap did not close the row")
                }
                XCUIDevice.shared.orientation = .portrait
                app.terminate()
            }
        }
    }

    func testSwipeLeftOffersReactions() throws {
        let (app, row) = try openChannel()
        swipe(app, on: row, from: 0.9, by: -0.6)
        let reaction = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Reaktion' OR label CONTAINS '👍'")).firstMatch
        XCTAssertTrue(reaction.waitForExistence(timeout: 20), "swipe left did not offer reactions")
        // The web chat's quick reactions first, 👍 👀 🙌, then the full picker's button.
        let quick = app.buttons.matching(identifier: "quick-reaction").allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }
        guard quick.count == 3 else { return XCTFail("\(quick.count) quick reactions, not 3") }
        XCTAssertTrue(quick[0].label.contains("👍") && quick[1].label.contains("👀") && quick[2].label.contains("🙌"), "not 👍 👀 🙌")
        let addButton = app.buttons.matching(identifier: "add-reaction").firstMatch
        XCTAssertTrue(addButton.exists && addButton.frame.minX > quick[2].frame.minX, "no add-reaction button after the quick reactions")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "swipe-left-menu"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The whole row takes the swipe, also the empty space beside a short message (approved
    /// 2026-11-20); a tap there still does nothing.
    func testSwipeLeftFromBesideAShortMessage() throws {
        let short = "ok \(Int(Date().timeIntervalSince1970) % 1000)"
        let (app, row) = try openChannel(text: short)
        // Well to the right of the message's end, on its line.
        let beside = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.85, dy: row.frame.midY))
        // The row spans the width now; the text itself ends well before the swipe's start.
        let words = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", short)).firstMatch
        XCTAssertTrue(words.exists, "the message's text is not on screen")
        XCTAssertGreaterThan(app.frame.width * 0.85, words.frame.maxX + 40, "the message is not short enough to leave space beside it")

        beside.tap()
        XCTAssertFalse(app.textViews["Antworten…"].waitForExistence(timeout: 3), "a tap beside the message opened its thread")

        beside.press(forDuration: 0.05, thenDragTo: beside.withOffset(CGVector(dx: -app.frame.width * 0.6, dy: 0)),
                     withVelocity: .fast, thenHoldForDuration: 0.05)
        let reaction = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Reaktion' OR label CONTAINS '👍'")).firstMatch
        XCTAssertTrue(reaction.waitForExistence(timeout: 20), "a swipe beside a short message offered no reactions")
    }
}
