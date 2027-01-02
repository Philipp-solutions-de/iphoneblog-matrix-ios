import XCTest

/// Aufholen, the stack (hub#202): what the model's tests (CatchUpTests) cannot show. Looking at a
/// card reads nothing; "Gelesen", by button or swipe, reaches the server, where every other device
/// reads it (C42); the rest stays new. On a member of its own (RedDotsRig), so nothing of the other
/// tests is in the stack.
final class CatchUpUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// A room with a new post of its own and two threads with a new reply each: three cards, the
    /// room first, then the second thread, then the first.
    private struct Seed {
        let rig: RedDotsRig
        let root1: String, root2: String, reply1: String, reply2: String, post: String
    }

    private func seed(_ title: String) throws -> Seed {
        let rig = try RedDotsRig(self, room: title)
        let root1 = try rig.anna.send("Erster Faden \(rig.stamp)", in: rig.room)
        let root2 = try rig.anna.send("Zweiter Faden \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root2, in: rig.room, thread: "main")
        let reply1 = try rig.anna.send("Antwort eins \(rig.stamp)", in: rig.room, thread: root1)
        let reply2 = try rig.anna.send("Antwort zwei \(rig.stamp)", in: rig.room, thread: root2)
        let post = try rig.anna.send("Neu im Raum \(rig.stamp)", in: rig.room)
        return Seed(rig: rig, root1: root1, root2: root2, reply1: reply1, reply2: reply2, post: post)
    }

    /// The way in: the hub's tile on the iPhone, the row above the Foyer's rooms on the iPad. A button
    /// only while something is new.
    private func tile(_ app: XCUIApplication) -> XCUIElement { app.buttons[RedDotsRig.isPad ? "foyer.catchup" : "one.catchup"] }
    private func position(_ app: XCUIApplication) -> String { app.staticTexts["catchup.position"].label }
    private func card(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["catchup.card"].firstMatch }

    /// Opens the stack by its way in.
    private func launchIntoStack(_ rig: RedDotsRig, through proxy: CuttableProxy? = nil, extra: [String: String] = [:]) -> XCUIApplication {
        let app = rig.launch(through: proxy, extra: extra)
        if !extra.isEmpty { rig.showRooms(app) }
        XCTAssertTrue(waitUntil(timeout: 60) { self.tile(app).exists }, "no Aufholen tile with news")
        tile(app).tap()
        XCTAssertTrue(card(app).waitForExistence(timeout: 30), "the stack did not open")
        return app
    }

    private func waitForPosition(_ text: String, _ app: XCUIApplication) -> Bool {
        waitUntil(timeout: 20) { app.staticTexts["catchup.position"].exists && self.position(app) == text }
    }

    // MARK: Its place (ios#639)

    // MARK: Empty

    // MARK: Going through

    /// C56: shown, a card reads nothing; "Gelesen" by button and by swipe, "Ungelesen lassen", and the end.
    func testGoingThroughReadsOnlyWhatIsMarkedRead() throws {
        let seed = try seed("Stapel")
        let rig = seed.rig
        do {
            let app = rig.launch()
            XCTAssertTrue(waitUntil(timeout: 60) { self.tile(app).exists }, "no Aufholen tile with news")
            XCTAssertTrue(tile(app).label.contains("1 Raum, 2 Threads"), "the tile counts wrong: \(tile(app).label)")
            attach(app, "catchup-tile")
            app.terminate()
        }
        let app = launchIntoStack(rig)
        XCTAssertTrue(waitForPosition("1 von 3", app), "not 1 von 3: \(position(app))")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Neu im Raum \(rig.stamp)")).firstMatch
            .waitForExistence(timeout: 20), "the room's new post is not on the card")
        attach(app, "catchup-card-room")
        assertStays(for: 4, "looking at a card read something") {
            rig.isNew(seed.post) && rig.isNew(seed.reply1, root: seed.root1) && rig.isNew(seed.reply2, root: seed.root2)
        }

        app.buttons["catchup.read"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(seed.post) }, "\"Gelesen\" did not reach the server")
        XCTAssertTrue(rig.isNew(seed.reply1, root: seed.root1) && rig.isNew(seed.reply2, root: seed.root2),
                      "the room's \"Gelesen\" read its threads too (C12)")

        XCTAssertTrue(waitForPosition("2 von 3", app), "not 2 von 3: \(position(app))")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Antwort zwei \(rig.stamp)")).firstMatch
            .waitForExistence(timeout: 20), "the second thread's reply is not on the card")
        attach(app, "catchup-card-thread")
        app.buttons["catchup.leave"].tap()
        XCTAssertTrue(waitForPosition("3 von 3", app), "not 3 von 3: \(position(app))")

        card(app).swipeRight()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(seed.reply1, root: seed.root1) }, "the swipe to the right did not read the thread")
        XCTAssertTrue(app.staticTexts["catchup.end"].waitForExistence(timeout: 10), "no end page")
        XCTAssertTrue(app.staticTexts["2 gelesen, 1 ungelesen gelassen"].exists, "the end counts wrong")
        XCTAssertTrue(app.descendants(matching: .any)["catchup.left"].exists, "the end does not list what stayed unread")
        attach(app, "catchup-end")
        XCTAssertTrue(rig.isNew(seed.reply2, root: seed.root2), "\"Ungelesen lassen\" read the thread")

        app.buttons["catchup.done"].tap()
        XCTAssertTrue(waitUntil(timeout: 20) { self.tile(app).exists && self.tile(app).label.contains("1 Thread") },
                      "the way in does not count what is left: \(tile(app).label)")
    }

    /// Closed half way, the rest stays new; opened again, it goes on with what is left.
    /// C56 with C40: a room there only for "ungelesen", nothing new in it. "Ungelesen lassen" keeps
    /// the mark; "Gelesen" takes it away, on the server, which every device reads.
    func testARoomMarkedUnreadKeepsOrLosesItsMark() throws {
        let rig = try RedDotsRig(self, room: "Markiert")
        let post = try rig.anna.send("Schon gelesen \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(post, in: rig.room, thread: "main")
        try rig.member.setRoomAccountData("m.marked_unread", in: rig.room, ["unread": true])
        func isMarked() -> Bool? {
            (try? rig.member.roomAccountData("m.marked_unread", in: rig.room)).map { $0?["unread"] as? Bool == true }
        }
        var app = launchIntoStack(rig)
        XCTAssertTrue(waitForPosition("1 von 1", app))
        app.buttons["catchup.leave"].tap()
        XCTAssertTrue(app.staticTexts["catchup.end"].waitForExistence(timeout: 20), "no end page")
        XCTAssertEqual(isMarked(), true, "\"Ungelesen lassen\" took the mark away")
        app.terminate()

        app = launchIntoStack(rig)
        XCTAssertTrue(waitForPosition("1 von 1", app))
        app.buttons["catchup.read"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { isMarked() == false }, "\"Gelesen\" did not take the mark away")
        XCTAssertTrue(rig.isRead(post), "the post is not read any more")
    }

    func testStopAndCarryOnLater() throws {
        let seed = try seed("Pause")
        let rig = seed.rig
        let app = launchIntoStack(rig)
        XCTAssertTrue(waitForPosition("1 von 3", app))
        app.buttons["catchup.read"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(seed.post) }, "\"Gelesen\" did not reach the server")
        XCTAssertTrue(waitForPosition("2 von 3", app))
        app.buttons["catchup.close"].tap()
        XCTAssertTrue(rig.isNew(seed.reply1, root: seed.root1) && rig.isNew(seed.reply2, root: seed.root2), "closing read the rest")
        XCTAssertTrue(waitUntil(timeout: 20) { self.tile(app).label.contains("2 Threads") }, "the way in: \(tile(app).label)")
        tile(app).tap()
        XCTAssertTrue(waitForPosition("1 von 2", app), "it does not go on with what is left: \(position(app))")
    }

    /// Without a network "Gelesen" is a marking that fails (C56 as C41): the stack says so, nothing
    /// is read, and nothing goes out behind the reader's back once the network is back. The next
    /// try with a network reads it.
    func testWithoutANetworkGelesenSaysSoAndReadsNothing() throws {
        let seed = try seed("Funkloch")
        let rig = seed.rig
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        var app = launchIntoStack(rig, through: proxy)
        XCTAssertTrue(waitForPosition("1 von 3", app))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Neu im Raum \(rig.stamp)")).firstMatch
            .waitForExistence(timeout: 20), "the card did not load")
        proxy.cut()
        app.buttons["catchup.read"].tap()
        let notice = app.staticTexts["catchup.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "no notice that it did not go through")
        XCTAssertEqual(notice.label, "Das ließ sich gerade nicht als gelesen markieren.")
        attach(app, "catchup-offline-notice")
        proxy.restore()
        app.buttons["catchup.close"].tap()
        assertStays(for: 6, "the reading went out after all") { rig.isNew(seed.post) }
        // A restart sends what waits on disk: nothing may wait.
        app.terminate()
        app = launchIntoStack(rig, through: proxy)
        assertStays(for: 6, "the reading went out after a restart") { rig.isNew(seed.post) }
        XCTAssertTrue(waitForPosition("1 von 3", app), "the room's card is not back: \(position(app))")
        app.buttons["catchup.read"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(seed.post) }, "the second try with a network did not read it")
    }

    /// A thread on Stumm by itself (hub#202, Thorsten 2026-12-24 "Trotzdem zeigen"; C59): its card
    /// shows only the reply that means me, not the other one, and "Gelesen" takes the 1 off
    /// "Für dich".
    func testAMutedThreadWithAMentionShowsOnlyThatAndGelesenTakesTheOne() throws {
        let rig = try RedDotsRig(self, room: "Stumm")
        let root = try rig.anna.send("Stummer Faden \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        try rig.member.setAccountData("de.iphoneblog.hidden_threads", ["hidden": [
            ["room_id": rig.room, "event_id": root, "hidden_ts": Int(Date().timeIntervalSince1970 * 1000)]]])
        let other = try rig.anna.send("Nebenbei \(rig.stamp)", in: rig.room, thread: root)
        let mention = try rig.anna.send("Für dich \(rig.stamp)", in: rig.room, mention: rig.member.userID, thread: root)
        let app = launchIntoStack(rig, extra: ["IPHONEBLOG_EXPOSE_BADGES": "1"])
        XCTAssertTrue(waitUntil(timeout: 30) { self.forYou(app) == 1 }, "Für dich does not show the 1: \(String(describing: forYou(app)))")
        XCTAssertTrue(waitForPosition("1 von 1", app), "not 1 von 1: \(position(app))")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Für dich \(rig.stamp)")).firstMatch
            .waitForExistence(timeout: 20), "the mention is not on the card")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Nebenbei \(rig.stamp)")).firstMatch.exists,
                       "the muted thread's other reply is on the card")
        attach(app, "catchup-card-muted-mention")
        app.buttons["catchup.read"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(mention, root: root) }, "\"Gelesen\" did not reach the server")
        XCTAssertTrue(rig.isRead(other, root: root))
        XCTAssertTrue(app.staticTexts["catchup.end"].waitForExistence(timeout: 10), "no end page")
        XCTAssertTrue(waitUntil(timeout: 30) { self.forYou(app) == 0 }, "the 1 stays on Für dich: \(String(describing: forYou(app)))")
    }

    /// Für dich's number (MainView's debug.badges, "foryou=N icon=N").
    private func forYou(_ app: XCUIApplication) -> Int? {
        let label = app.descendants(matching: .any)["debug.badges"].label
        guard let part = label.split(separator: " ").first(where: { $0.hasPrefix("foryou=") }) else { return nil }
        return Int(part.dropFirst("foryou=".count))
    }

    /// A long thread shows its newest replies and opens in full; back leads to the same card. So does
    /// back from a room's card, step by step, when a thread was opened in the room. That thread is
    /// read, the room under it is not.
    func testALongThreadOpensInFullAndComesBackToItsCard() throws {
        let rig = try RedDotsRig(self, room: "Lang")
        // The last of three cards: the newest news comes first.
        let short = try rig.anna.send("Kurzer Faden \(rig.stamp)", in: rig.room)
        _ = try rig.anna.send("Kurz eins \(rig.stamp)", in: rig.room, thread: short)
        let last = try rig.anna.send("Kurz zwei \(rig.stamp)", in: rig.room, thread: short)
        let root = try rig.anna.send("Langer Faden \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        for n in 1...20 { _ = try rig.anna.send("Antwort \(n) \(rig.stamp)", in: rig.room, thread: root) }
        _ = try rig.anna.send("Neu im Raum \(rig.stamp)", in: rig.room)
        let app = launchIntoStack(rig)
        XCTAssertTrue(waitForPosition("1 von 3", app), "not 1 von 3: \(position(app))")
        app.buttons["catchup.open"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS '2 Antworten'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the room did not open, or not with its threads")
        XCTAssertTrue(rig.isNew(last, root: short), "the room read its thread")
        row.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen("Kurz zwei \(rig.stamp)", app) }, "the thread is not on screen")
        attach(app, "catchup-thread-over-room")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(last, root: short) }, "the thread on screen is not read")
        let later = try rig.anna.send("Spaeter im Raum \(rig.stamp)", in: rig.room)
        sleep(5)
        XCTAssertTrue(rig.isNew(later), "the room under the thread read a post nobody saw")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(waitUntil(timeout: 10) { RedDotsRig.isOnScreen("Neu im Raum \(rig.stamp)", app) && !self.card(app).exists },
                      "back does not lead into the room")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(card(app).waitForExistence(timeout: 10), "back does not lead to the room's card")
        XCTAssertEqual(position(app), "1 von 3")

        app.buttons["catchup.leave"].tap()
        XCTAssertTrue(waitForPosition("2 von 3", app), "not 2 von 3: \(position(app))")
        XCTAssertTrue(app.staticTexts["catchup.more"].waitForExistence(timeout: 20), "the card does not say what is not on it")
        attach(app, "catchup-card-long")
        app.buttons["catchup.open"].tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(card(app).waitForExistence(timeout: 10), "back does not lead to the card")
        XCTAssertEqual(position(app), "2 von 3")
    }

    /// C56: "Gelesen" reads what the card showed, not a post that arrived while it was up.
    func testAPostArrivingWhileTheCardIsUpStaysNew() throws {
        let rig = try RedDotsRig(self, room: "Spaet")
        let first = try rig.anna.send("Vorher \(rig.stamp)", in: rig.room)
        let app = launchIntoStack(rig)
        XCTAssertTrue(waitForPosition("1 von 1", app))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Vorher \(rig.stamp)")).firstMatch
            .waitForExistence(timeout: 20), "the card did not load")
        let late = try rig.anna.send("Danach \(rig.stamp)", in: rig.room)
        sleep(5)
        app.buttons["catchup.read"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(first) }, "\"Gelesen\" did not reach the server")
        assertStays(for: 5, "\"Gelesen\" read a post the card never showed") { rig.isNew(late) }
        // The room has news again: it comes again at the end, with the late post.
        XCTAssertTrue(waitForPosition("2 von 2", app), "the late post does not come again: \(position(app))")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Danach \(rig.stamp)")).firstMatch
            .waitForExistence(timeout: 20), "the late post is not on the new card")
    }

    /// Someone blocked: not on a card, and their posts alone make no card (C9).
    func testABlockedPersonIsNotOnACard() throws {
        let rig = try RedDotsRig(self, room: "Block")
        let tester = try TestServer.signIn(1)
        addTeardownBlock { tester.signOut() }
        try rig.member.setAccountData("m.ignored_user_list", ["ignored_users": [rig.anna.userID: [String: Any]()]])
        let root = try tester.send("Faden ohne Sichtbares \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        _ = try rig.anna.send("Blockiert im Faden \(rig.stamp)", in: rig.room, thread: root)
        _ = try rig.anna.send("Blockiert \(rig.stamp)", in: rig.room)
        _ = try tester.send("Sichtbar \(rig.stamp)", in: rig.room)
        let app = launchIntoStack(rig)
        XCTAssertTrue(waitForPosition("1 von 1", app), "the blocked person's thread reply made a card: \(position(app))")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Sichtbar \(rig.stamp)")).firstMatch
            .waitForExistence(timeout: 20), "the card did not load")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Blockiert")).firstMatch.exists,
                       "a blocked person's post is on the card")
    }

    /// A card whose text does not load: a retry, both buttons work, and the failure reads nothing.
    func testACardThatDoesNotLoadOffersARetryAndReadsNothing() throws {
        let rig = try RedDotsRig(self, room: "Fehler")
        let root = try rig.anna.send("Faden \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        let reply = try rig.anna.send("Antwort \(rig.stamp)", in: rig.room, thread: root)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        proxy.refuse("/m.thread?dir=b&limit=40")
        let app = launchIntoStack(rig, through: proxy)
        XCTAssertTrue(app.descendants(matching: .any)["catchup.card.failed"].waitForExistence(timeout: 30), "no retry on a card that did not load")
        attach(app, "catchup-card-failed")
        assertStays(for: 4, "the failure read the thread") { rig.isNew(reply, root: root) }
        XCTAssertTrue(app.buttons["catchup.read"].isEnabled && app.buttons["catchup.leave"].isEnabled)
        proxy.restore()
        app.buttons["Erneut versuchen"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Antwort \(rig.stamp)")).firstMatch
            .waitForExistence(timeout: 20), "the retry did not load the card")
        app.buttons["catchup.leave"].tap()
        XCTAssertTrue(app.staticTexts["catchup.end"].waitForExistence(timeout: 10))
        XCTAssertTrue(rig.isNew(reply, root: root), "\"Ungelesen lassen\" read the thread")
    }

    // MARK: Comments under articles (hub#242)

    // MARK: A post as in its room (hub#250, hub#238)

    private static let pink = UIColor(red: 1, green: 0, blue: 0.5, alpha: 1)

    /// A thread whose new replies are `contents`, and an older thread, so a second card follows.
    private func seedPosts(_ title: String, _ contents: (RedDotsRig) throws -> [[String: Any]]) throws -> RedDotsRig {
        let rig = try RedDotsRig(self, room: title)
        let other = try rig.anna.send("Danach \(rig.stamp)", in: rig.room)
        let root = try rig.anna.send("Formate \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        _ = try rig.anna.send("Auch neu \(rig.stamp)", in: rig.room, thread: other)
        for var content in try contents(rig) {
            var relation = content["m.relates_to"] as? [String: Any] ?? ["is_falling_back": true, "m.in_reply_to": ["event_id": root]]
            relation["rel_type"] = "m.thread"
            relation["event_id"] = root
            content["m.relates_to"] = relation
            try rig.anna.sendContent(content, in: rig.room)
        }
        return rig
    }

    private func html(_ body: String, _ html: String) -> [String: Any] {
        ["msgtype": "m.text", "body": body, "format": "org.matrix.custom.html", "formatted_body": html]
    }

    private func picture(_ rig: RedDotsRig, _ color: UIColor = CatchUpUITests.pink, width: Int = 320, height: Int = 180) throws -> [String: Any] {
        ["msgtype": "m.image", "body": "bild.png", "filename": "bild.png",
         "url": try rig.anna.uploadPNG(colored: color, width: CGFloat(width), height: CGFloat(height)),
         "info": ["w": width, "h": height, "mimetype": "image/png"]]
    }

    private func line(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        card(app).descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// A tap on a link opens it and decides nothing about the card, and a swipe may start on one.
    func testALinkOpensAndTheCardStays() throws {
        let rig = try seedPosts("Link") { rig in
            [self.html("Hierentlang", "<a href=\"https://l\(rig.stamp).example.org/\">Hierentlang</a>")]
        }
        let app = launchIntoStack(rig)
        XCTAssertTrue(waitForPosition("1 von 2", app))
        let link = line(app, "Hierentlang")
        XCTAssertTrue(link.waitForExistence(timeout: 30), "the post is not on the card")
        attach(app, "catchup-link")
        // Its text stands right of the avatar, in the line's last third.
        let place = link.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 1)).withOffset(CGVector(dx: 70, dy: -10))
        place.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20), "the link opened nothing")
        let names = ["Fertig", "Schließen", "Done", "Close"]
        let close = app.buttons.matching(NSPredicate(format: "label IN %@", names)).allElementsBoundByIndex.last(where: \.isHittable)
        try XCTUnwrap(close, "no button closes the page").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil(timeout: 10) { !app.webViews.firstMatch.exists }, "the page did not close")
        XCTAssertTrue(waitForPosition("1 von 2", app), "the link moved the stack")

        place.press(forDuration: 0.05, thenDragTo: place.withOffset(CGVector(dx: -260, dy: 0)))
        XCTAssertTrue(waitForPosition("2 von 2", app), "no swipe from a link")
    }

    /// Every kind of post can be the one answered. The quote is a view of the timeline, and it
    /// stopped the app when the card did not hand it what a timeline does.
    func testAnswersToEveryKindOfPost() throws {
        let rig = try seedPosts("Zitate") { rig in
            let asked: [([String: Any], String)] = [
                (self.html("Hallo Punkte Test", "Hallo <a href=\"https://matrix.to/#/\(rig.member.userID)\">Punkte Test</a>, <strong>schau</strong> <a href=\"https://example.org/\">hier</a>"), "zur Erwähnung"),
                (try self.picture(rig), "zum Bild"),
                (["msgtype": "m.video", "body": "film.mp4", "filename": "film.mp4", "url": "mxc://x/film"], "zum Video"),
                (["msgtype": "m.file", "body": "Die Liste", "filename": "liste.pdf", "url": "mxc://x/liste"], "zur Datei"),
                (["msgtype": "m.notice", "body": "Ein Hinweis"], "zum Hinweis")
            ]
            // The answered posts are in the room, not in the thread: the card asks for each of them.
            let ids = try asked.map { try rig.anna.sendContent($0.0, in: rig.room) }
            // Read, so they have no card of their own.
            try rig.member.readReceipt(ids[ids.count - 1], in: rig.room, thread: "main")
            return zip(asked, ids).map { asked, id in
                ["msgtype": "m.text", "body": "Antwort \(asked.1)", "m.relates_to": ["is_falling_back": false, "m.in_reply_to": ["event_id": id]]]
            }
        }
        let suffix = RedDotsRig.isPad ? "ipad-" : "iphone-"
        for (name, style, arguments) in [("hell", "light", [String]()), ("dunkel", "dark", []),
                                         ("gross", "light", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])] {
            let app = rig.launch(extra: ["IPHONEBLOG_APPEARANCE": style, "IPHONEBLOG_START_CATCHUP": "1"], arguments: arguments)
            XCTAssertTrue(line(app, "Antwort zum Hinweis").waitForExistence(timeout: 120), "the card did not load")
            if name == "hell" {
                for (answer, quote) in [("Antwort zur Erwähnung", "@Punkte Test"), ("Antwort zum Bild", "Bild"), ("Antwort zum Video", "Video"),
                                        ("Antwort zur Datei", "Datei, Die Liste"), ("Antwort zum Hinweis", "Ein Hinweis")] {
                    let label = line(app, answer).label
                    XCTAssertTrue(label.contains("Antwort auf Anna K.: ") && label.contains(quote), "the quote: \(label)")
                }
            }
            sleep(3)
            attach(app, "catchup-quotes-" + suffix + name)
            for part in 2...(name == "gross" ? 4 : 2) {
                card(app).swipeUp(velocity: .slow)
                sleep(1)
                attach(app, "catchup-quotes-\(suffix)\(name)-\(part)")
            }
            XCTAssertEqual(app.state, .runningForeground)
            app.terminate()
        }
    }
}
