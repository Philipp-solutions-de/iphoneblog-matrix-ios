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
    private func openChannel(text given: String? = nil, appearance: String = "") throws -> (XCUIApplication, XCUIElement) {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"], let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let text = given ?? "Swipe \(Int(Date().timeIntervalSince1970))"
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        _ = try me.send(text, in: room)
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room, "IPHONEBLOG_APPEARANCE": appearance,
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
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: app.frame.width * by, dy: 0)),
                    withVelocity: velocity, thenHoldForDuration: 0.05)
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

        // Swipe-back from the screen's edge still leaves the thread.
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)),
                   withVelocity: .default, thenHoldForDuration: 0.1)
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
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 60)))
        XCTAssertTrue(quote.waitForNonExistence(timeout: 5), "a scroll did not close the row")
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -200)))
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

    /// The buttons start at the left edge of the message column, as in Apple Mail, and the whole
    /// row moves with the finger (hub#210, Thorsten 2026-12-24); on the iPad that edge is the
    /// timeline's, beside the sidebar. In light and dark, for the pictures.
    func testShortSwipeRightStartsTheButtonsAtTheEdge() throws {
        for appearance in ["light", "dark"] {
            let (app, row) = try openChannel(text: "Randwisch \(appearance) \(Int(Date().timeIntervalSince1970))", appearance: appearance)
            let column = try XCTUnwrap(app.tables.allElementsBoundByIndex.first { $0.frame.contains(CGPoint(x: row.frame.midX, y: row.frame.midY)) },
                                       "no timeline around the message")
            let textBefore = row.frame.minX
            swipe(app, on: row, from: 0.3, by: 0.3, velocity: .slow)
            let thread = threadButton(app)
            XCTAssertTrue(thread.waitForExistence(timeout: 5) && quoteButton(app).exists, "a short swipe did not leave both buttons")
            attach(app, "swipe-edge-\(appearance)")
            XCTAssertLessThan(abs(thread.frame.minX - column.frame.minX), 1.5,
                              "the first button starts at \(thread.frame.minX), the column at \(column.frame.minX)")
            XCTAssertGreaterThan(row.frame.minX, textBefore + 40, "the message did not move with the finger")
            XCTAssertLessThan(quoteButton(app).frame.maxX, row.frame.minX, "a button lies over the message")
            app.terminate()
        }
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
        XCTAssertTrue(header.firstMatch.waitForExistence(timeout: 120), "the thread did not open")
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

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.4)),
                   withVelocity: .default, thenHoldForDuration: 0.1)
        XCTAssertTrue(header.firstMatch.waitForNonExistence(timeout: 10), "swipe-back from the edge did not leave the thread")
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
