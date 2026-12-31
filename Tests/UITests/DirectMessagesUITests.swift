import XCTest

/// Direct messages (hub#234), on iPhone and iPad, against `DirectMessagesStub`: asking, each answer,
/// what "Direkt", the tabs, the icon and the rows show, and nothing at all while the server says off. On a
/// member of its own (RedDotsRig), so no other test's news is in the numbers.
final class DirectMessagesUITests: DirectMessagesTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // A build without them (DIRECT_MESSAGES in brand/) has one thing to show: nothing.
        try XCTSkipUnless(Brand.directMessages || name.contains("testOffShowsNothing"), "built without direct messages")
    }

    private let text = "Magst du mir von deinem Garten erzählen?"

    private struct Stage {
        let rig: RedDotsRig
        let stub: DirectMessagesStub
        let proxy: CuttableProxy
        let name: String
    }

    private func stage(enabled: Bool = true) throws -> Stage {
        let rig = try RedDotsRig(self, room: "Direkt")
        try rig.member.readToNewest(in: rig.room)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        let stub = DirectMessagesStub(rig, enabled: enabled)
        stub.attach(to: proxy)
        return Stage(rig: rig, stub: stub, proxy: proxy, name: try XCTUnwrap(rig.anna.displayName()))
    }

    private func launch(_ stage: Stage, _ extra: [String: String] = [:], arguments: [String] = TestApp.german) -> XCUIApplication {
        var place = ["IPHONEBLOG_EXPOSE_BADGES": "1"]
        place["IPHONEBLOG_APPEARANCE"] = env["IPHONEBLOG_SHOTS_STYLE"] // pictures only: "dark" or "light"
        return stage.rig.launch(through: stage.proxy, extra: place.merging(extra) { $1 }, arguments: arguments)
    }

    private func launchOnProfile(_ stage: Stage) -> XCUIApplication {
        launch(stage, ["IPHONEBLOG_START_PROFILE": stage.rig.anna.userID])
    }

    // MARK: Asking

    func testAskWaitAndWithdraw() throws {
        let stage = try stage()
        let app = launchOnProfile(stage)
        write(text, in: app)
        attach(app, "dm-request-sheet")
        app.buttons["request.send"].tap()
        XCTAssertTrue(waitUntil(timeout: 20) { !self.find(app, "request.field").exists }, "the sheet stays open")
        XCTAssertEqual(stage.stub.texts, [text])

        openConversations(app)
        let row = find(app, "conversations.waiting")
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the waiting request has no row")
        XCTAssertTrue(row.label.contains(stage.name), row.label)
        row.tap()
        XCTAssertTrue(find(app, "sent.text").waitForExistence(timeout: 10), "the request does not open")
        XCTAssertTrue(find(app, "sent.text").label.contains(text))
        attach(app, "dm-waiting")
        app.buttons["sent.withdraw"].tap()
        XCTAssertTrue(waitUntil(timeout: 20) { !self.find(app, "conversations.waiting").exists && !self.find(app, "sent.text").exists },
                      "the withdrawn request is still there")
        expectBadges(app, "foryou=0 icon=0", "after withdrawing")
    }

    /// Their yes is a message: it rings, and counts one, as one row in "Für dich".
    func testTheirYesOpensAConversation() throws {
        let stage = try stage()
        let app = launchOnProfile(stage)
        write(text, in: app)
        app.buttons["request.send"].tap()
        XCTAssertTrue(waitUntil(timeout: 20) { !self.find(app, "request.field").exists }, "the sheet stays open")
        let room = try stage.stub.otherAccepts()
        expectBadges(app, "foryou=1 icon=1 direct=1", "their yes")
        openConversations(app)
        let row = find(app, "conversations.row")
        XCTAssertTrue(row.waitForExistence(timeout: 20), "no conversation")
        XCTAssertTrue(waitUntil(timeout: 10) { row.label.contains("1 ungelesene Nachricht") }, row.label)
        XCTAssertFalse(find(app, "conversations.waiting").exists, "the request still waits")
        row.tap()
        XCTAssertTrue(find(app, "conversation.accepted").waitForExistence(timeout: 30), "the yes is not a line")
        expectBadges(app, "foryou=0 icon=0", "after reading")
        // Only the first one is the yes; the same again is somebody's own text.
        try stage.rig.anna.sendContent(["msgtype": "m.emote", "body": "noch einmal", "de.iphoneblog.dm_accepted": true], in: room)
        let again = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "noch einmal")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 90), "a later one counts as the yes")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "conversation.accepted").count, 1)
    }

    // MARK: Answering

    func testSeeAndAccept() throws {
        let stage = try stage()
        try stage.stub.ask(text)
        let app = launch(stage)
        expectBadges(app, "foryou=0 icon=0", dot: true, "a request: small dots, no number", timeout: 120)
        showDirekt(app)
        XCTAssertEqual(direkt(app).label, "Direkt, neu")
        attach(app, "dm-direkt")
        openConversations(app)
        let requests = find(app, "conversations.requests")
        XCTAssertTrue(requests.waitForExistence(timeout: 20), "no row \"Anfragen\"")
        XCTAssertEqual(requests.label, "Anfragen, neu")
        attach(app, "dm-conversations-request")
        requests.tap()
        XCTAssertTrue(app.staticTexts["request.text"].waitForExistence(timeout: 10), "the request does not open")
        XCTAssertEqual(app.staticTexts["request.text"].label, text)
        attach(app, "dm-request")
        // Seen: the dot goes, the request stays, and the other devices learn it.
        expectBadges(app, "foryou=0 icon=0", "seen")
        XCTAssertTrue(waitUntil(timeout: 20) { !stage.stub.marks("seen").isEmpty }, "not written as seen")

        app.buttons["request.accept"].tap()
        XCTAssertTrue(find(app, "conversation.title").waitForExistence(timeout: 60), "the conversation does not open")
        XCTAssertTrue(find(app, "conversation.title").label.contains(stage.name))
        XCTAssertTrue(find(app, "conversation.accepted").waitForExistence(timeout: 30), "the yes is not a line")
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitForExistence(timeout: 20), "no composer")
        // The sentence, from the invitation, is the first message; who came in has no line.
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 20), "the sentence is not in the conversation")
        attach(app, "dm-conversation")
        expectBadges(app, "foryou=0 icon=0", "one's own yes")
        if isWide(app) {
            XCTAssertTrue(direkt(app).isSelected, "the sidebar does not say where this is")
            XCTAssertGreaterThan(find(app, "conversation.title").frame.minX, direkt(app).frame.maxX, "the conversation covers the sidebar")
        }
        backToList(app)
        XCTAssertTrue(find(app, "conversations.row").waitForExistence(timeout: 20))
        XCTAssertFalse(find(app, "conversations.requests").exists, "the request is still listed")
    }

    func testEachWayToDecline() throws {
        let stage = try stage()
        func isBlocked() -> Bool {
            ((try? stage.rig.member.accountData("m.ignored_user_list"))?["ignored_users"] as? [String: Any])?[stage.rig.anna.userID] != nil
        }
        var room = try stage.stub.ask(text)
        let app = launch(stage)
        openConversations(app)
        for (index, way) in ["decline.only", "decline.report", "decline.block"].enumerated() {
            if index > 0 { room = try stage.stub.ask("\(text) \(index)") }
            let requests = find(app, "conversations.requests")
            XCTAssertTrue(requests.waitForExistence(timeout: 30), "no request for \(way)")
            requests.tap()
            let decline = app.buttons["request.decline"]
            XCTAssertTrue(decline.waitForExistence(timeout: 10))
            decline.tap()
            let choice = app.buttons[way]
            XCTAssertTrue(choice.waitForExistence(timeout: 10), "no \(way)")
            if index == 0 { attach(app, "dm-decline") }
            choice.tap()
            XCTAssertTrue(waitUntil(timeout: 20) { stage.stub.marks("hidden").contains(room) }, "\(way) was not written")
            if index == 0 { XCTAssertFalse(isBlocked(), "blocked by \"Nur ablehnen\"") }
            XCTAssertTrue(waitUntil(timeout: 20) { !requests.exists && !decline.exists }, "the request is still there after \(way)")
            expectBadges(app, "foryou=0 icon=0", way)
            XCTAssertEqual(try stage.rig.anna.membership(of: stage.rig.member.userID, in: room), "invite", "the one who asked can see the no")
        }
        XCTAssertTrue(waitUntil(timeout: 20) { isBlocked() }, "not blocked on the server")
        let admin = try TestServer.signIn(0)
        defer { admin.signOut() }
        XCTAssertTrue(waitUntil(timeout: 20) { (try? admin.reportReasons())?.users.contains { $0.contains("\(self.text) 1") } == true },
                      "the report does not carry the sentence")
        XCTAssertFalse(find(app, "conversations.row").exists, "a conversation after a no")
    }

    // MARK: The conversation

    /// A core path (#643): in an accepted conversation the member writes, and the other one has
    /// the message on the server.
    func testAMessageInAnAcceptedConversationReachesTheOther() throws {
        let stage = try stage()
        let room = try stage.stub.haveConversation(text)
        let app = launch(stage)
        showDirekt(app)
        openConversations(app)
        let row = find(app, "conversations.row")
        XCTAssertTrue(row.waitForExistence(timeout: 20), "no conversation")
        row.tap()
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 30), "the conversation has no composer")
        composer.tap()
        let message = "Direkt gesendet \(stage.rig.stamp)"
        composer.typeText(message)
        app.buttons["room-send_button"].tap()
        let shown = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", message)).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 10), "the message does not show in the conversation")
        XCTAssertNotNil(try stage.rig.anna.message(in: room, containing: message), "the other one does not have the message")
        attach(app, "dm-message-sent")
    }

    /// One row in "Für dich", the same number everywhere, and all of it goes together.
    func testAConversationCountsOnce() throws {
        let stage = try stage()
        let room = try stage.stub.haveConversation(text)
        let app = launch(stage)
        showDirekt(app)
        try stage.rig.anna.send("Eins \(stage.rig.stamp)", in: room)
        try stage.rig.anna.send("Zwei \(stage.rig.stamp)", in: room, mention: stage.rig.member.userID)
        expectBadges(app, "foryou=2 icon=2 direct=2", "two messages")
        XCTAssertEqual(direkt(app).label, "Direkt, 2 ungelesene Nachrichten")
        attach(app, "dm-direkt-unread")
        openForYou(app)
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'foryou.' AND label CONTAINS %@", "Zwei \(stage.rig.stamp)"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20), "no row in \"Für dich\"")
        XCTAssertTrue(rows.firstMatch.label.contains("2 ungelesene Nachrichten"), rows.firstMatch.label)
        attach(app, "dm-news")
        backToDirekt(app)
        openConversations(app)
        let row = find(app, "conversations.row")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(row.label.contains("2 ungelesene Nachrichten"), row.label)
        attach(app, "dm-conversations-unread")
        row.tap()
        expectBadges(app, "foryou=0 icon=0", "after reading")

        // Nobody can write any more: the composer goes, the messages stay.
        try stage.stub.close(room)
        XCTAssertTrue(find(app, "conversation.closed").waitForExistence(timeout: 30), "the composer stays")
        XCTAssertFalse(app.textViews["room-message_composer"].firstMatch.exists)
    }

    /// Read under "Direkt", it stays in "Für dich" as read, also when the server has dropped its
    /// notification (ios#686). On Stumm it goes.
    func testAReadConversationStaysInForYou() throws {
        let stage = try stage(), member = stage.rig.member
        let room = try stage.stub.haveConversation(text)
        let app = launch(stage)
        openConversations(app)
        let line = "Bleibt \(stage.rig.stamp)"
        let event = try stage.rig.anna.send(line, in: room)
        expectBadges(app, "foryou=1 icon=1 direct=1", "a message")
        XCTAssertTrue(try member.notifiedEvents().contains(event), "the server does not list it")
        find(app, "conversations.row").tap()
        expectBadges(app, "foryou=0 icon=0", "after reading")
        XCTAssertTrue(waitUntil(timeout: 90) { (try? member.notifiedEvents().contains(event)) == false }, "the server still lists it")

        openForYou(app)
        let rows = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.room' AND label CONTAINS %@", line))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the read conversation is not in \"Für dich\"")
        XCTAssertEqual(rows.count, 1, "it is there twice")
        XCTAssertFalse(rows.firstMatch.label.contains("ungelesen"), rows.firstMatch.label)
        XCTAssertFalse(app.buttons["foryou.markAllRead"].firstMatch.exists, "\"Alle gelesen\" with nothing unread")
        XCTAssertEqual(badges(app), "foryou=0 icon=0", "it counts")
        attach(app, "dm-read-stays")

        // A new message makes the same row unread.
        try stage.rig.anna.send("Neu \(line)", in: room)
        expectBadges(app, "foryou=1 icon=1 direct=1", "a new message")
        XCTAssertTrue(waitUntil(timeout: 20) { rows.count == 1 && rows.firstMatch.label.contains("1 ungelesene Nachricht") }, "not one unread row: \(rows.count)")

        backToDirekt(app)
        let row = find(app, "conversations.row")
        if !row.waitForExistence(timeout: 5) { backToList(app) }
        XCTAssertTrue(row.waitForExistence(timeout: 20), "no list under \"Direkt\"")
        row.press(forDuration: 1)
        let mute = app.buttons["Stumm"].firstMatch
        XCTAssertTrue(mute.waitForExistence(timeout: 10), "no Stumm")
        mute.tap()
        expectBadges(app, "foryou=0 icon=0", "muting reads it")
        openForYou(app)
        XCTAssertTrue(waitUntil(timeout: 30) { rows.count == 0 }, "a muted conversation is in \"Für dich\"")
    }

    /// Blocked on another device while the app was closed, with a message unread. After the restart there
    /// is no number at any moment, whatever a slow connection brings first (ios#625).
    func testSomeoneBlockedHasNoNumberWhenTheCountsComeFirst() throws {
        let first = "/v3/sync?timeout=0", late = "/v3/notifications"
        let stage = try stage(), member = stage.rig.member
        let room = try stage.stub.haveConversation(text)
        var app = launch(stage)
        showDirekt(app)
        try stage.rig.anna.send("Vorher \(stage.rig.stamp)", in: room)
        expectBadges(app, "foryou=1 icon=1 direct=1", "before")
        app.terminate()
        try member.setAccountData("m.ignored_user_list", ["ignored_users": [stage.rig.anna.userID: [String: Any]()]])

        // The device learns of the block with the sync, which is late too.
        for part in ["simplified_msc3575/sync", late] { stage.proxy.delay(part, by: 8) }
        for part in [first, late] { stage.proxy.count(part) }
        app = launch(stage)
        var seen: Set<String> = []
        let end = Date.now + 35
        while Date.now < end { seen.insert(badges(app)) }
        stage.proxy.restore()
        XCTAssertTrue(seen.contains("foryou=0 icon=0"), "no numbers to look at: \(seen.sorted())")
        XCTAssertTrue(seen.isSubset(of: ["", "foryou=0 icon=0"]), "a number from someone blocked: \(seen.sorted())")
        for part in [first, late] { XCTAssertGreaterThan(stage.proxy.counts(of: part), 0, "\(part) was never asked") }
    }

    /// Stumm reads what there is, then nothing: no number, no dot, also when a message names the member.
    func testAMutedConversationSaysNothing() throws {
        let stage = try stage()
        let room = try stage.stub.haveConversation(text)
        let app = launch(stage)
        openConversations(app)
        try stage.rig.anna.send("Vorher \(stage.rig.stamp)", in: room)
        expectBadges(app, "foryou=1 icon=1 direct=1", "before")
        let row = find(app, "conversations.row")
        row.press(forDuration: 1)
        let mute = app.buttons["Stumm"].firstMatch
        XCTAssertTrue(mute.waitForExistence(timeout: 10), "no Stumm")
        XCTAssertFalse(app.buttons["Normal"].exists, "a conversation has two steps")
        attach(app, "dm-steps")
        mute.tap()
        expectBadges(app, "foryou=0 icon=0", "muting reads it")
        XCTAssertTrue(waitUntil(timeout: 20) { (try? stage.rig.member.pushRules("override"))?[room] != nil }, "no rule on the server")
        try stage.rig.anna.send("Danach \(stage.rig.stamp)", in: room, mention: stage.rig.member.userID)
        XCTAssertTrue(waitUntil(timeout: 30) { row.label.contains("Danach \(stage.rig.stamp)") }, "the message did not arrive: \(row.label)")
        sleep(5) // the server's counts a moment after the message
        XCTAssertEqual(badges(app), "foryou=0 icon=0", "a muted conversation counts")
        XCTAssertFalse(row.label.contains("ungelesen"), row.label)
    }

    /// Every way of reading, on the server: the member's receipt moves, and the other one sees none.
    func testTheOtherOneNeverSeesWhenItWasRead() throws {
        let stage = try stage(), anna = stage.rig.anna, member = stage.rig.member
        let room = try stage.stub.haveConversation(text)
        let app = launch(stage)
        openConversations(app)
        let row = find(app, "conversations.row")
        XCTAssertTrue(row.waitForExistence(timeout: 20))

        func menu(_ title: String) {
            row.press(forDuration: 1)
            let item = app.buttons[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), "no \(title)")
            item.tap()
        }
        func check(_ way: String, _ read: () throws -> Void) throws {
            let event = try anna.send("\(way) \(stage.rig.stamp)", in: room)
            XCTAssertTrue(waitUntil(timeout: 30) { row.label.contains(way) }, "the message did not arrive: \(row.label)")
            try read()
            XCTAssertTrue(waitUntil(timeout: 30) { (try? member.receiptsCover(event, in: room, thread: nil)) == true }, "\(way): not read on the server")
            XCTAssertEqual(try anna.receipts(of: member.userID, in: room), [], "\(way): the other one sees it")
        }

        try check("Menü") {
            // The menu offers it once the count is there.
            XCTAssertTrue(waitUntil(timeout: 30) { row.label.contains("ungelesene Nachricht") }, row.label)
            menu("Als gelesen markieren")
        }
        try check("Alle") {
            openForYou(app)
            let all = app.buttons["foryou.markAllRead"].firstMatch
            XCTAssertTrue(all.waitForExistence(timeout: 20), "no \"Alle gelesen\"")
            all.tap()
            expectBadges(app, "foryou=0 icon=0", "\"Alle gelesen\"")
            backToDirekt(app)
            XCTAssertTrue(row.waitForExistence(timeout: 20), "\"Direkt\" is not as it was left")
        }
        try check("Stumm") { menu("Stumm") }
        try check("Folgen") { menu("Folgen") }
        try check("Gesehen") { row.tap() }
        // An empty answer proves something only if this account sees public ones.
        try member.readToNewest(in: room)
        XCTAssertFalse(try anna.receipts(of: member.userID, in: room).isEmpty, "a public receipt is not seen either: the test proves nothing")
    }

    // MARK: Only what was on the screen is read

    private func line(_ n: Int, _ stage: Stage) -> String { String(format: "Zeile %03d %d", n, stage.rig.stamp) }

    /// Whoever reads further up keeps their place (ios#555, ios#604): a link's preview below gets its picture,
    /// and two messages come. A failure that begins with "void:" says that the set-up was not met.
    func testAReaderFurtherUpKeepsTheirPlace() throws {
        let stage = try stage(), stamp = stage.rig.stamp, page = try PreviewPage()
        addTeardownBlock { page.stop() }
        let room = try stage.stub.haveConversation(text)
        for n in 1...30 { try stage.rig.anna.send("Zeile \(n) \(stamp)", in: room) }
        try stage.rig.anna.send("Link \(stamp) \(page.url)", in: room)
        for n in 1...30 { try stage.rig.anna.send("Danach \(n) \(stamp)", in: room) }
        try stage.rig.member.readToNewest(in: room, isPrivate: true)
        // From the other one's profile, wherever "Direkt" is. The button is there once the app is signed in and
        // knows the conversation. (A link by `XCUIApplication.open` starts the app anew on a device.)
        let app = launchOnProfile(stage), enter = app.buttons["profile.dm.open"]
        XCTAssertTrue(enter.waitForExistence(timeout: 120), "void: no way into the conversation on the profile")
        XCTAssertEqual(enter.label, "Direktnachricht senden…")
        enter.tap()
        XCTAssertTrue(find(app, "conversation.title").waitForExistence(timeout: 60), "void: the conversation does not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen("Danach 30 \(stamp)", app) }, "void: it does not open at the end")

        // Up by hand, until the link stands in the lower half and the preview waits for its page.
        let height = app.frame.height, link = "Link \(stamp)"
        for _ in 0..<14 {
            let way = try cell(link, app).map { height * 0.6 - $0.midY } ?? height * 0.35
            if abs(way) < height * 0.1 { break }
            let points = min(max(way, -height * 0.35), height * 0.35)
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: RedDotsRig.isPad ? 0.7 : 0.5, dy: points > 0 ? 0.35 : 0.7))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: points)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        let bar = try XCTUnwrap(cell(link, app), "void: the link is not on screen")
        XCTAssertEqual(bar.midY, height * 0.6, accuracy: height * 0.15, "void: the link is not in the lower half")
        var place = try rows(app, stamp), rests = false
        for _ in 0..<5 where !rests {
            let now = try rows(app, stamp)
            (rests, place) = (now.isSame(as: place), now)
        }
        XCTAssertTrue(rests, "void: the list does not come to rest")
        let reader = try XCTUnwrap(place.reader, "void: no message at the top of the screen")
        XCTAssertLessThan(reader.top, bar.minY - 100, "void: the reader's message is not above the link")
        XCTAssertTrue(page.isAskedFor, "void: nothing asked for the page, so no preview waits")
        attach(app, "dm-place-before")

        page.answer()
        XCTAssertTrue(waitUntil(timeout: 40) { ((try? self.cell(link, app)?.height) ?? 0) > bar.height + 60 }, "the preview did not grow")
        try expectInPlace(reader, app, stamp, "as the preview grew")
        for n in 1...2 { try stage.rig.anna.send("Neu \(n) \(stamp)", in: room) }
        XCTAssertTrue(waitUntil(timeout: 30) { (try? self.cell("Neu 2 \(stamp)", app)) != nil }, "the two messages did not come")
        try expectInPlace(reader, app, stamp, "as two messages came")
        attach(app, "dm-place-after")
    }

    private func rows(_ app: XCUIApplication, _ stamp: Int) throws -> RowsOnScreen { RowsOnScreen(try app.snapshot(), "Zeile", stamp) }

    /// Four looks, a second apart.
    private func expectInPlace(_ reader: RowsOnScreen.Row, _ app: XCUIApplication, _ stamp: Int, _ why: String) throws {
        for look in 1...4 {
            if look > 1 { sleep(1) }
            let move = try rows(app, stamp).move(of: reader)
            if move != nil { attach(app, "dm-place-moved") }
            XCTAssertNil(move, "\(why): the reader's message, Zeile \(reader.number), moved; look \(look)")
        }
    }

    /// The row of the message whose text begins so, from one look at the screen.
    private func cell(_ text: String, _ app: XCUIApplication) throws -> CGRect? {
        func find(_ node: XCUIElementSnapshot, _ cell: CGRect?) -> CGRect? {
            let cell = node.elementType == .cell ? node.frame : cell
            if let cell, cell.height > 0, [node.label, node.value as? String ?? ""].contains(where: { $0.contains(text) }) { return cell }
            // Not `lazy.compactMap(…).first`: that looks twice for what it finds, on every level again.
            for child in node.children { if let found = find(child, cell) { return found } }
            return nil
        }
        return find(try app.snapshot(), nil)
    }

    /// "Anfragen" is seen while it is in front, not while a card it opened lies on top.
    func testARequestBehindAnOpenCardIsNotSeen() throws {
        let stage = try stage()
        let first = try stage.stub.ask("Eins"), second = try stage.stub.ask("Zwei")
        let app = launch(stage)
        openConversations(app)
        let requests = find(app, "conversations.requests")
        XCTAssertTrue(requests.waitForExistence(timeout: 60), "no row \"Anfragen\"")
        requests.tap()
        let card = app.buttons["requests.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "no cards")
        XCTAssertTrue(waitUntil(timeout: 20) { Set(stage.stub.marks("seen")) == [first, second] }, "the two are on the screen and not seen")
        expectBadges(app, "foryou=0 icon=0", "both seen")

        card.tap()
        XCTAssertTrue(app.staticTexts["request.text"].waitForExistence(timeout: 20), "the card does not open")
        let third = try stage.stub.ask("Drei")
        expectBadges(app, "foryou=0 icon=0", dot: true, "a third one, behind the open card")
        assertStays(for: 6, "a request behind another screen is seen") { !stage.stub.marks("seen").contains(third) }
        backToList(app)
        XCTAssertTrue(waitUntil(timeout: 20) { stage.stub.marks("seen").contains(third) }, "back on the cards it is not seen")
        expectBadges(app, "foryou=0 icon=0", "all seen")
    }

    /// Nor while another tab is in front.
    func testARequestBehindAnotherTabIsNotSeen() throws {
        let stage = try stage()
        let first = try stage.stub.ask("Eins")
        let app = launch(stage)
        openConversations(app)
        let requests = find(app, "conversations.requests")
        XCTAssertTrue(requests.waitForExistence(timeout: 60), "no row \"Anfragen\"")
        requests.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { stage.stub.marks("seen") == [first] }, "the first is on the screen and not seen")
        openForYou(app)
        let second = try stage.stub.ask("Zwei")
        expectBadges(app, "foryou=0 icon=0", dot: true, "a second one, behind another tab")
        assertStays(for: 6, "a request behind another tab is seen") { !stage.stub.marks("seen").contains(second) }
        backToDirekt(app)
        XCTAssertTrue(waitUntil(timeout: 20) { stage.stub.marks("seen").contains(second) }, "back on the tab it is not seen")
    }

    /// Nor under the asking person's profile, a sheet over it.
    func testARequestUnderAProfileIsNotSeen() throws {
        let stage = try stage()
        let first = try stage.stub.ask("Eins")
        let app = launch(stage)
        openConversations(app)
        let requests = find(app, "conversations.requests")
        XCTAssertTrue(requests.waitForExistence(timeout: 60), "no row \"Anfragen\"")
        requests.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { stage.stub.marks("seen") == [first] }, "the first is on the screen and not seen")
        app.buttons["request.person"].tap()
        let done = app.buttons["Fertig"]
        XCTAssertTrue(done.waitForExistence(timeout: 60), "the profile did not open")
        let second = try stage.stub.ask("Zwei")
        assertStays(for: 12, "a request under a profile is seen") { !stage.stub.marks("seen").contains(second) }
        done.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { stage.stub.marks("seen").contains(second) }, "with the profile closed it is not seen")
    }

    // MARK: The iPad

    /// "Direkt" among the rooms: a room before it, the row in the list and in the rail of icons, a room
    /// after it.
    func testDirektAmongTheRoomsOfTheFoyer() throws {
        try XCTSkipUnless(RedDotsRig.isPad, "the iPhone has the tile")
        let stage = try stage()
        let room = try stage.stub.haveConversation(text)
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch(stage)
        let rooms = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'foyer.room.'"))
        showDirekt(app)
        XCTAssertTrue(rooms.firstMatch.waitForExistence(timeout: 60), "no rooms")
        // The space between them belongs to the row of "Direkt".
        XCTAssertLessThanOrEqual(direkt(app).frame.maxY, rooms.firstMatch.frame.minY, "not above the rooms")
        rooms.firstMatch.tap()
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 60), "the room does not open")
        XCTAssertFalse(direkt(app).isSelected)

        openConversations(app)
        XCTAssertTrue(waitUntil(timeout: 20) { self.direkt(app).isSelected && !rooms.firstMatch.isSelected }, "two rows are chosen")
        let row = find(app, "conversations.row")
        XCTAssertTrue(row.waitForExistence(timeout: 60), "no conversation")
        row.tap()
        XCTAssertTrue(find(app, "conversation.title").waitForExistence(timeout: 60), "the conversation does not open")
        direkt(app).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 20), "a tap on the row does not lead back to the list")
        rooms.firstMatch.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { !row.exists && composer.exists }, "the room does not open after \"Direkt\"")

        try stage.rig.anna.send("Neu \(stage.rig.stamp)", in: room)
        expectBadges(app, "foryou=1 icon=1 direct=1", "one message")
        XCTAssertEqual(direkt(app).label, "Direkt, 1 ungelesene Nachricht")
        turned(app, "dm-ipad-row")
        app.buttons["Räume einklappen"].tap()
        // The rail is kept across starts.
        addTeardownBlock { @MainActor in
            let unfold = app.buttons["Räume ausklappen"]
            if app.state == .runningForeground, unfold.exists { unfold.tap() }
        }
        XCTAssertTrue(waitUntil(timeout: 10) { self.direkt(app).isHittable && self.direkt(app).frame.maxX < 120 }, "not in the rail")
        XCTAssertEqual(direkt(app).label, "Direkt, 1 ungelesene Nachricht")
        turned(app, "dm-ipad-rail")
        direkt(app).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the rail's icon does not open the list")
    }

    /// The picture is only whole once the turn has ended, and the app's own came out cropped.
    private func turned(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 3)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: Off

    func testReceivingRequestsCanBeTurnedOff() throws {
        let stage = try stage()
        let app = launch(stage, ["IPHONEBLOG_START_TAB": "me"])
        let page = app.buttons["me.page.privacy"]
        XCTAssertTrue(page.waitForExistence(timeout: 120), "no Privatsphäre row on Ich")
        page.tap()
        let toggle = app.switches["me.receiveRequests"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20), "no \"Anfragen empfangen\"")
        XCTAssertEqual(toggle.value as? String, "1")
        attach(app, "dm-privacy")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil(timeout: 20) { (try? stage.stub.receives) == false }, "the server did not get the choice")
        XCTAssertTrue(waitUntil(timeout: 10) { toggle.isEnabled && toggle.value as? String == "0" }, "the switch did not stay off")
    }

    /// A block from "Direkt" (her request's "Ablehnen und blockieren") and one from her profile
    /// show at once in all three places: her post's mark in the room list, Für dich's number and
    /// Direkt's request, through the app's one list of blocked people (ios#609).
    func testABlockFromDirektShowsAtOnceEverywhere() throws { try blockShowsAtOnce(fromProfile: false) }

    private func blockShowsAtOnce(fromProfile: Bool) throws {
        let stage = try stage()
        _ = try stage.rig.anna.send("Erwähnung \(text)", in: stage.rig.room, mention: stage.rig.member.userID)
        try stage.stub.ask(text)
        let app = launch(stage)
        let entry = stage.rig.roomEntry(app)
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isMarked(entry) }, "no mark for her post: the test proves nothing")
        XCTAssertTrue(waitUntil(timeout: 60) { self.badges(app).hasPrefix("foryou=1 ") && self.badges(app).contains("direct=") },
                      "before the block: \(badges(app))")
        openConversations(app)
        let requests = find(app, "conversations.requests")
        XCTAssertTrue(requests.waitForExistence(timeout: 30), "no request")
        requests.tap()
        if fromProfile {
            app.buttons["request.person"].tap()
            let block = app.buttons["profile.block"]
            XCTAssertTrue(block.waitForExistence(timeout: 60), "the profile did not open")
            block.tap()
            XCTAssertTrue(app.alerts.buttons["Blockieren"].waitForExistence(timeout: 10), "no question before blocking")
            app.alerts.buttons["Blockieren"].tap()
            XCTAssertTrue(waitUntil(timeout: 20) { (try? stage.rig.member.accountData("m.ignored_user_list"))
                .flatMap { $0["ignored_users"] as? [String: Any] }?[stage.rig.anna.userID] != nil }, "not blocked on the server")
            app.buttons["Fertig"].firstMatch.tap()
        } else {
            let decline = app.buttons["request.decline"]
            XCTAssertTrue(decline.waitForExistence(timeout: 10), "no Ablehnen")
            decline.tap()
            let block = app.buttons["decline.block"]
            XCTAssertTrue(block.waitForExistence(timeout: 10), "no Ablehnen und blockieren")
            block.tap()
        }
        let way = fromProfile ? "profile" : "Direkt"
        // At once: no reload, no new start, no waiting for the next sync to bring the list.
        XCTAssertTrue(waitUntil(timeout: 10) { self.badges(app).hasPrefix("foryou=0 icon=0") && !self.badges(app).contains("direct=") },
                      "\(way): Für dich or Direkt still count her: \(badges(app))")
        if fromProfile { XCTAssertTrue(waitUntil(timeout: 10) { !requests.exists || !self.find(app, "request.person").exists }, "profile: the request stays") }
        attach(app, "dm-block-\(way)-direkt")
        if isWide(app) { tab("Foyer", app).tap() } else { tab("one", app).tap(); tab("one", app).tap() }
        XCTAssertTrue(entry.waitForExistence(timeout: 20), "\(way): the room list did not come back")
        XCTAssertTrue(waitUntil(timeout: 10) { RedDotsRig.isClear(entry) }, "\(way): her post still marks the room: \(entry.label)")
        attach(app, "dm-block-\(way)-rooms")
    }
}
