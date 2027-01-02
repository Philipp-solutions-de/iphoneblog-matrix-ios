import XCTest

/// Quote-reply, as in the web chat (issue 430, Thorsten 2026-12-16: "Yes, quote-reply should go in
/// the app"). A message's menu offers "Mit Zitat antworten"; the composer shows the quote, and the
/// reply shows it above its text. The event is a Matrix reply (`m.relates_to.m.in_reply_to`), the
/// form the web chat reads for its quote line (`replyTarget` in iphoneblog-chat-web src/ui.tsx),
/// so a quote sent from the app shows the same on the web. The other way, the app shows the web's
/// own quotes: a Markdown "> " quote as the web composer writes it, and a reply in the form above.
final class QuoteReplyUITests: XCTestCase {

    override func setUp() { continueAfterFailure = false }

    /// In a channel: another member's message, quoted from its menu, then the reply's event on the
    /// server, read the way the web reads it.
    func testQuoteReplyInAChannelIsTheWebsFormat() throws {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        try? other.join(room)
        let stamp = Int.random(in: 100_000...999_999)
        // A reader who is up to date: with more unread posts than fit, the channel leaves its end for
        // the first of them a moment after it opened (ChatVisit), and the press meets another message.
        try me.readToNewest(in: room)
        let quoted = try other.send("Zitierquelle \(stamp)", in: room)

        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitUntilHittable(timeout: 120), "the channel did not open")
        XCTAssertTrue(text(app, "Zitierquelle \(stamp)").waitForExistence(timeout: 60), "the message to quote did not arrive")
        sleep(2)

        try quote(app, above: composer, expecting: "Zitierquelle \(stamp)", inChannel: true)
        save(app, "quote-composer-channel")
        composer.tap()
        composer.typeText("Zitatantwort \(stamp)")
        app.buttons["room-send_button"].tap()

        XCTAssertTrue(text(app, "Zitatantwort \(stamp)").waitForExistence(timeout: 60), "the reply did not show")
        let shown = app.descendants(matching: .any).matching(identifier: "row-quote")
            .matching(NSPredicate(format: "label CONTAINS %@", "Zitierquelle \(stamp)")).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 30), "the reply shows no quote of the message")
        XCTAssertFalse(composerQuote(app, "Zitierquelle \(stamp)").exists, "the composer kept the quote after sending")
        save(app, "quote-sent-channel")

        let content = try XCTUnwrap(me.message(in: room, containing: "Zitatantwort \(stamp)"), "the reply is not on the server")
        XCTAssertEqual(WebChat.quoteTarget(content), quoted, "the web would not show the quote: \(content)")
        XCTAssertEqual(WebChat.shownText(content), "Zitatantwort \(stamp)", "the web would show other text: \(content)")
        let relation = content["m.relates_to"] as? [String: Any]
        XCTAssertNil(relation?["rel_type"], "a channel's quote-reply went into a thread: \(content)")
    }

    /// In a thread: a reply quoted from its menu; the quote-reply stays in the thread and quotes
    /// the reply (`m.thread` with `m.in_reply_to`, as the spec and Element write it).
    func testQuoteReplyInAThreadStaysInTheThread() throws {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        defer { me.signOut(); other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        try? other.join(room)
        let stamp = Int.random(in: 100_000...999_999)
        try me.readToNewest(in: room) // as above
        let root = try me.send("Zitatthread \(stamp)", in: room)
        let quoted = try other.send("Threadzitat \(stamp)", in: room, thread: root)

        // The channel, then the thread by its card under the start post (the newest message): the
        // same way on the iPhone and in the iPad's columns.
        let app = launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitUntilHittable(timeout: 120), "the channel did not open")
        XCTAssertTrue(text(app, "Zitatthread \(stamp)").waitForExistence(timeout: 60), "the thread's start post did not arrive")
        sleep(2)
        let cards = app.buttons.matching(identifier: "thread-row").allElementsBoundByIndex.filter(\.isHittable)
        let card = try XCTUnwrap(cards.max { $0.frame.minY < $1.frame.minY }, "the start post has no thread card")
        card.tap()
        let composer = app.textViews["Antworten…"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 30), "the thread did not open")
        XCTAssertTrue(text(app, "Threadzitat \(stamp)").waitForExistence(timeout: 30), "the thread's reply is missing")
        sleep(2)

        try quote(app, above: composer, expecting: "Threadzitat \(stamp)", inChannel: false)
        save(app, "quote-composer-thread")
        // The thread's own composer (an iPad shows the channel's beside it); quoting a thread reply
        // names the thread in its placeholder.
        let field = app.textViews.matching(NSPredicate(format: "label IN %@", ["Antworten…", "Im Thread antworten"])).firstMatch
        XCTAssertTrue(field.exists, "the thread's composer went away")
        field.tap()
        field.typeText("Threadantwort \(stamp)")
        app.buttons["room-send_button"].tap()

        XCTAssertTrue(text(app, "Threadantwort \(stamp)").waitForExistence(timeout: 60), "the reply did not show")
        let shown = app.descendants(matching: .any).matching(identifier: "row-quote")
            .matching(NSPredicate(format: "label CONTAINS %@", "Threadzitat \(stamp)")).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 30), "the thread's reply shows no quote")
        save(app, "quote-sent-thread")

        let content = try XCTUnwrap(me.message(in: room, containing: "Threadantwort \(stamp)"), "the reply is not on the server")
        let relation = try XCTUnwrap(content["m.relates_to"] as? [String: Any])
        XCTAssertEqual(relation["rel_type"] as? String, "m.thread", "the quote-reply left the thread: \(content)")
        XCTAssertEqual(relation["event_id"] as? String, root, "the quote-reply is in another thread: \(content)")
        XCTAssertEqual((relation["m.in_reply_to"] as? [String: Any])?["event_id"] as? String, quoted,
                       "the quote-reply quotes another message: \(content)")
        // The spec: a missing is_falling_back is false, so this is a real quote, not the thread's
        // fallback. The SDK leaves the field out; Element reads it so.
        XCTAssertNotEqual(relation["is_falling_back"] as? Bool, true, "the quote is marked as a thread fallback: \(content)")
        XCTAssertEqual(WebChat.shownText(content), "Threadantwort \(stamp)", "the web would show other text: \(content)")
        // The web chat shows it too since its replyTarget reads a missing is_falling_back as false
        // (iphoneblog-chat-web#139, v0.6.90).
        XCTAssertEqual(WebChat.quoteTarget(content), quoted, "the web would not show the quote: \(content)")
    }

    // MARK: - Helpers

    /// Long-presses the message, picks "Mit Zitat antworten" and waits for the composer's quote.
    /// The press goes where the message rests, and the menu must be that message's: pressed blindly
    /// above the composer, another one under the finger would be quoted, and a missing quote did
    /// not say which of the two it was (#638).
    private func quote(_ app: XCUIApplication, above composer: XCUIElement, expecting quoted: String, inChannel: Bool) throws {
        guard let place = restingPlace(app, of: quoted, above: composer.frame.minY) else {
            return XCTFail("\(quoted) does not rest above the composer; \(ScreenReport.make(app, "quote-no-place"))")
        }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.x, dy: place.y)).press(forDuration: 1.2)
        let action = app.buttons["Mit Zitat antworten"]
        XCTAssertTrue(action.waitForExistence(timeout: 20),
                      "no \"Mit Zitat antworten\" after the press at \(place); \(ScreenReport.make(app, "quote-no-menu"))")
        // The menu's head: name, text and time of its message, read as one.
        let head = app.descendants(matching: .any).matching(identifier: "room-timeline_item_action_menu")
            .matching(NSPredicate(format: "label CONTAINS %@", quoted)).firstMatch
        XCTAssertTrue(head.waitForExistence(timeout: 5),
                      "the menu is another message's; \(ScreenReport.make(app, "quote-other-menu"))")
        if inChannel {
            XCTAssertTrue(app.buttons["Im Thread antworten"].exists, "the menu lost \"Im Thread antworten\"")
        }
        save(app, inChannel ? "quote-menu-channel" : "quote-menu-thread")
        action.tap()
        XCTAssertTrue(composerQuote(app, quoted).waitForExistence(timeout: 15),
                      "the composer shows no quote of \(quoted), menu \(action.exists ? "still open" : "closed"); \(ScreenReport.make(app, "quote-missing"))")
    }

    /// A point on the message's drawn text, once its row is the same in two looks. **Counted from the
    /// row's lower edge**, as a fresh message has nothing under its text. The element that carries the
    /// text will not do: it is VoiceOver's stand-in, drawn a line too high (RowsOnScreen), on the
    /// sender's name, where a long press shares contact details instead.
    private func restingPlace(_ app: XCUIApplication, of quoted: String, above composerTop: CGFloat) -> CGPoint? {
        func look() -> CGRect? {
            guard let root = try? app.snapshot() else { return nil }
            func holds(_ node: XCUIElementSnapshot) -> Bool {
                node.label == quoted || node.value as? String == quoted || node.children.contains(where: holds)
            }
            func row(_ node: XCUIElementSnapshot) -> CGRect? {
                if node.elementType == .cell { return node.frame.height > 0 && holds(node) ? node.frame : nil }
                for child in node.children { if let found = row(child) { return found } }
                return nil
            }
            return row(root)
        }
        var last: CGRect?
        for _ in 0..<20 {
            let now = look()
            if let now, now == last, now.maxY <= composerTop { return CGPoint(x: now.minX + now.width * 0.4, y: now.maxY - 13) }
            last = now
            usleep(300_000)
        }
        return nil
    }

    /// The quote above the composer (Element X's reply header, inside the composer, so it carries
    /// the composer's identifier): "Als Antwort auf <name>" and the quoted text.
    private func composerQuote(_ app: XCUIApplication, _ quoted: String) -> XCUIElement {
        app.staticTexts.matching(identifier: "room-message_composer")
            .matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Als Antwort auf", quoted)).firstMatch
    }

    private func text(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "value CONTAINS %@", text)).firstMatch
    }

    private func launch(_ extra: [String: String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ].merging(extra) { $1 }
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    /// A passing run drops its attachments, so each screenshot is kept and, with IPHONEBLOG_SHOTS
    /// set (as TEST_RUNNER_…), also written to the runner's temporary folder (MessageMenuUITests).
    private func save(_ app: XCUIApplication, _ name: String) {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(device)-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
        guard env["IPHONEBLOG_SHOTS"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iphoneblog-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("\(device)-\(name).png"))
    }
}

/// How the web chat (iphoneblog-chat-web, main 06c7d4b) reads a message, line for line, so a test
/// can tell what the web would show for an event the app sent.
enum WebChat {
    /// `replyTarget` (src/replies.ts): the quoted message's ID, or nil when the web shows no quote.
    /// Only a thread's own fallback (`is_falling_back: true`) is no quote; a missing value is false,
    /// as the Matrix spec reads it (chat-web#139).
    static func quoteTarget(_ content: [String: Any]) -> String? {
        guard let relation = content["m.relates_to"] as? [String: Any] else { return nil }
        if relation["rel_type"] as? String == "m.thread", relation["is_falling_back"] as? Bool == true { return nil }
        return (relation["m.in_reply_to"] as? [String: Any])?["event_id"] as? String
    }

    /// The text the web shows under the quote: `formatted_body` without `<mx-reply>` (src/render.ts,
    /// clean), else `body` without the "> <@user>" fallback lines (`stripReplyFallback`). Tags
    /// are dropped here, the test messages are plain text.
    static func shownText(_ content: [String: Any]) -> String {
        if content["format"] as? String == "org.matrix.custom.html", let html = content["formatted_body"] as? String {
            let withoutReply = html.replacingOccurrences(of: #"<mx-reply>[\s\S]*?</mx-reply>"#, with: "", options: .regularExpression)
            return withoutReply.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let body = content["body"] as? String ?? ""
        var lines = body.components(separatedBy: "\n")
        guard lines.first?.hasPrefix("> ") == true else { return body }
        while let first = lines.first, first.hasPrefix(">") { lines.removeFirst() }
        if lines.first == "" { lines.removeFirst() }
        return lines.joined(separator: "\n")
    }
}
