import XCTest

/// A message's menu is German on an English iPhone, has no "Translate", and "Text auswählen"
/// shows the text in a sheet where part of it can be selected.
final class MessageMenuUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testMenuIsGermanAndSelectsText() throws {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"], let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        // English on purpose: Alex's iPhone is English, and the menu must still be German.
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
        ], arguments: TestApp.english)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitUntilHittable(timeout: 30), "the composer takes no tap")

        // A text message of its own, so the menu belongs to text, then a long press on it.
        let body = "Menütest \(Int(Date().timeIntervalSince1970))"
        let composer = app.textViews["room-message_composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 30), "no composer")
        composer.tap()
        composer.typeText(body)
        app.buttons["room-send_button"].tap()
        let sent = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", body)).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 60), "the test message did not appear")
        sleep(2)
        // Message text reports no frame to XCUITest; the newest message sits just above the
        // composer, so the long press goes there.
        let above = composer.frame.minY - 48
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width * 0.4, dy: above))
            .press(forDuration: 1.2)

        let select = app.buttons["Text auswählen"]
        XCTAssertTrue(select.waitForExistence(timeout: 20), "no \"Text auswählen\" in the menu")
        for label in ["Im Thread antworten", "Mit Zitat antworten", "Link kopieren", "Link teilen", "Text kopieren"] {
            XCTAssertTrue(app.buttons[label].exists, "menu lacks \"\(label)\"")
        }
        for label in ["Translate", "Übersetzen", "Reply", "Copy text", "Copy link"] {
            XCTAssertFalse(app.buttons[label].exists, "menu still shows \"\(label)\"")
        }
        let menu = XCTAttachment(screenshot: app.screenshot())
        menu.name = "message-menu"
        menu.lifetime = .keepAlways
        add(menu)
        save(app, "message-menu")

        select.tap()
        let text = app.textViews["text-selection.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 10), "the selection sheet did not open")
        XCTAssertFalse((text.value as? String ?? "").isEmpty, "the selection sheet shows no text")
        let sheet = XCTAttachment(screenshot: app.screenshot())
        sheet.name = "text-selection"
        sheet.lifetime = .keepAlways
        add(sheet)
        save(app, "text-selection")

        app.buttons["text-selection.done"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 10), "\"Fertig\" did not close the sheet")
    }

    /// Behind 👍 👀 🙌 the menu shows the emoji this person reacts with most, as many as fit, then
    /// the button for all emoji, on screen and none under 44 pt (hub#154). Another text size:
    /// TEST_RUNNER_IPHONEBLOG_TEXT_SIZE=AccessibilityXXXL.
    func testTheMenuOffersTheMostUsedReactions() throws {
        let size = env["IPHONEBLOG_TEXT_SIZE"] ?? "L"
        let me = try TestServer.signIn(1)
        addTeardownBlock { me.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let room = try me.createRoom("Emojis \(stamp)")
        // The app opens rooms of the #one space only.
        try me.addChild(room, toSpace: try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost"), order: "z\(stamp)")
        let body = "Welches Emoji passt? \(stamp)"
        _ = try me.react("🔥", to: try me.send(body, in: room), in: room)
        // What the app has counted, handed over as its stored setting (data as a property list).
        let used = ["👍🏽", "👍", "😂", "🔥", "🎉", "🚀", "😍", "🤔", "👏", "💯", "😮", "🥳", "✅", "🍎", "☕️", "🌈"]
        let counts = used.enumerated().map { ["count": used.count - $0.offset, "key": $0.element] as [String: Any] }
        let hex = try JSONSerialization.data(withJSONObject: counts).map { String(format: "%02x", $0) }.joined()

        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room],
                                 arguments: TestApp.german + ["-chatkit.frequentlyUsedSystemEmojis", "<\(hex)>",
                                                              "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"],
                                 fresh: true)
        try openMenu(app, room: "Emojis \(stamp)", message: body)
        XCTAssertTrue(app.buttons["add-reaction"].firstMatch.waitUntilHittable(timeout: 15), "no button for all emoji")

        // The whole row from one snapshot: a query per button took longer than the rest.
        var row: [XCUIElementSnapshot] = []
        func collect(_ element: XCUIElementSnapshot) {
            if ["quick-reaction", "most-used-reaction", "add-reaction"].contains(element.identifier) { row.append(element) }
            element.children.forEach(collect)
        }
        collect(try app.snapshot())
        row.sort { $0.frame.minX < $1.frame.minX }
        attach(app, "most-used-\(size)")

        let more = row.filter { $0.identifier == "most-used-reaction" }
        let frames = row.map(\.frame)
        XCTAssertEqual(row.prefix(3).map(\.label), ["Mit 👍 reagieren", "Mit 👀 reagieren", "Mit 🙌 reagieren"])
        XCTAssertEqual(row.last?.identifier, "add-reaction", "the button for all emoji is not the last one")
        XCTAssertEqual(row.count, more.count + 4)
        XCTAssertTrue(frames.allSatisfy { $0.width >= 44 && $0.height >= 44 }, "a target under 44 pt: \(frames)")
        for (left, right) in zip(frames, frames.dropFirst()) {
            XCTAssertLessThanOrEqual(left.maxX, right.minX + 0.5, "two reactions overlap: \(frames)")
        }
        XCTAssertLessThanOrEqual(frames.last?.maxX ?? .infinity, app.windows.firstMatch.frame.maxX, "the button for all emoji is off the screen")
        guard size == "L" else { return }
        XCTAssertGreaterThanOrEqual(more.count, 3, "free space left in the row")
        XCTAssertEqual(more.prefix(2).map(\.label), ["Mit 😂 reagieren", "Reaktion mit 🔥 entfernen"])
        XCTAssertEqual(more.map(\.isSelected), more.indices.map { $0 == 1 }, "not only the given reaction is selected")
    }

    /// Every row of the menu starts on the same line and takes a tap over its whole width
    /// (hub#247: "Link teilen" stood out of line). Light, dark and in the largest text;
    /// "Link teilen" still opens the share sheet.
    func testTheRowsOfTheMenuLineUp() throws {
        let me = try TestServer.signIn(1)
        addTeardownBlock { me.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let room = try me.createRoom("Menü \(stamp)")
        try me.addChild(room, toSpace: try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost"), order: "z\(stamp)")
        let body = "Eine Testnachricht \(stamp)"
        _ = try me.send(body, in: room)

        var crooked: [String] = []
        for (name, appearance, size) in [("gross", "light", "AccessibilityXXXL"), ("dunkel", "dark", "L"), ("hell", "light", "L")] {
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room, "IPHONEBLOG_APPEARANCE": appearance],
                                     arguments: TestApp.german + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"],
                                     fresh: true)
            try openMenu(app, room: "Menü \(stamp)", message: body)
            let share = app.buttons["Link teilen"]
            XCTAssertTrue(share.waitForExistence(timeout: 15), "no \"Link teilen\" in the menu")
            sleep(1)
            if size != "L" { app.swipeUp() }
            attach(app, "menu-rows-\(name)")

            let labels = ["Im Thread antworten", "Mit Zitat antworten", "Link kopieren", "Link teilen", "Text kopieren",
                          "Text auswählen", "Bearbeiten", "Nachricht entfernen"]
            var rows: [XCUIElementSnapshot] = []
            func collect(_ element: XCUIElementSnapshot) {
                if element.elementType == .button, labels.contains(element.label) { rows.append(element) }
                element.children.forEach(collect)
            }
            collect(try app.snapshot())
            XCTAssertEqual(Set(rows.map(\.label)), Set(labels), "\(name): not every row is there")
            let width = rows.map(\.frame.width).max() ?? 0
            XCTAssertTrue(rows.allSatisfy { $0.frame.height >= 44 && $0.frame.width >= width - 1 }, "\(name): a row does not take a tap over its width")
            // The icons only: iOS reports the words of a button without their own place. They stand one
            // icon and a gap further in, and MessageMenuTests checks that every icon takes the same space.
            let edges = rows.compactMap { row in Self.icon(in: row).map { (row.label, $0.frame.minX) } }
            XCTAssertEqual(edges.count, rows.count, "\(name): a row without its icon")
            let least = edges.map(\.1).min() ?? 0, most = edges.map(\.1).max() ?? 0
            if most - least > 0.5 {
                crooked.append("\(name): " + edges.map { "\($0.0) \($0.1)" }.joined(separator: ", "))
            }
        }
        XCTAssertEqual(crooked, [], "the rows do not start on one line")

        let app = XCUIApplication()
        app.buttons["Link teilen"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 20), "\"Link teilen\" opened no share sheet")
        attach(app, "menu-rows-share")
    }

    private static func icon(in element: XCUIElementSnapshot) -> XCUIElementSnapshot? {
        for child in element.children {
            if child.elementType == .image { return child }
            if let found = icon(in: child) { return found }
        }
        return nil
    }

    /// Opens the menu of `message`, the only one in the room the app was started in.
    private func openMenu(_ app: XCUIApplication, room: String, message: String) throws {
        if app.windows.firstMatch.frame.width > 700 {
            // The iPad's Foyer shows its first room while the new one is not in the list yet.
            let entry = app.descendants(matching: .any)["foyer.room.\(room)"].firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 60), "the new room is not in the Foyer")
            entry.tap()
        }
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", message)).firstMatch.waitForExistence(timeout: 60), "no message")
        let header = app.buttons["row-react"].firstMatch
        XCTAssertTrue(header.waitUntilHittable(timeout: 15), "no message header")
        // Message text reports no frame: the long press goes on the line below its header.
        let composer = app.textViews["room-message_composer"].firstMatch.frame
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: composer.minX + 60, dy: header.frame.maxY + 16)).press(forDuration: 1.2)
    }

    /// "Link kopieren" copies a readable link on the brand's chat host, not matrix.to; opened (as iOS
    /// hands over a universal link), a room message's link opens the room, a thread reply's link
    /// its thread.
    func testCopiedLinksAreReadableAndOpenInTheApp() throws {
        traceStep("testCopiedLinksA 1: let app = try launch()")
        let app = try launch()
        traceStep("testCopiedLinksA 2: let composer = app.textViews['room-message_composer'].firstMatch")
        let composer = app.textViews["room-message_composer"].firstMatch
        traceStep("testCopiedLinksA 3: _ = try sendAndLongPress(app, composer: composer, body: 'Linktest '(In")
        _ = try sendAndLongPress(app, composer: composer, body: "Linktest \(Int(Date().timeIntervalSince1970))")
        traceStep("testCopiedLinksA 4: let roomLink = try copyLink(app, into: composer)")
        let roomLink = try copyLink(app, into: composer)
        traceStep("testCopiedLinksA 5: save(app, 'copied-link')")
        save(app, "copied-link")

        // Answer in the message's thread (a tap on it opens the thread), then copy that reply's link.
        traceStep("testCopiedLinksA 6: composer.clearText()")
        composer.clearText()
        traceStep("testCopiedLinksA 7: app.coordinate(withNormalizedOffset: .zero)")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 48)).tap()
        traceStep("testCopiedLinksA 8: XCTAssertTrue(app.descendants(matching: .any)['thread.header'].waitFor")
        XCTAssertTrue(app.descendants(matching: .any)["thread.header"].waitForExistence(timeout: 20), "the message's thread did not open")
        traceStep("testCopiedLinksA 9: let reply = app.textViews['room-message_composer'].firstMatch")
        let reply = app.textViews["room-message_composer"].firstMatch
        traceStep("testCopiedLinksA 10: _ = try sendAndLongPress(app, composer: reply, body: 'Antwort '(Int(Da")
        _ = try sendAndLongPress(app, composer: reply, body: "Antwort \(Int(Date().timeIntervalSince1970))")
        traceStep("testCopiedLinksA 11: let replyLink = try copyLink(app, into: reply)")
        let replyLink = try copyLink(app, into: reply)
        traceStep("testCopiedLinksA 12: XCTAssertFalse(replyLink.contains('/t/'), 'a thread reply's link names")
        XCTAssertFalse(replyLink.contains("/t/"), "a thread reply's link names its thread: \(replyLink)")

        // The room message's link, from outside: the room, not a thread, not Safari.
        traceStep("testCopiedLinksA 13: app.terminate()")
        app.terminate()
        traceStep("testCopiedLinksA 14: let room = try launch(openURL: roomLink, startInRoom: false)")
        let room = try launch(openURL: roomLink, startInRoom: false)
        traceStep("testCopiedLinksA 15: XCTAssertTrue(room.buttons['room-send_button'].waitForExistence(timeou")
        XCTAssertTrue(room.buttons["room-send_button"].waitForExistence(timeout: 60), "the room did not open")
        traceStep("testCopiedLinksA 16: sleep(2)")
        sleep(2)
        traceStep("testCopiedLinksA 17: XCTAssertFalse(room.descendants(matching: .any)['thread.header'].exist")
        XCTAssertFalse(room.descendants(matching: .any)["thread.header"].exists, "a room message's link opened a thread")
        traceStep("testCopiedLinksA 18: XCTAssertTrue(room.buttons['room-send_button'].isHittable, 'something ")
        XCTAssertTrue(room.buttons["room-send_button"].isHittable, "something covers the room")
        traceStep("testCopiedLinksA 19: save(room, 'link-opened-room')")
        save(room, "link-opened-room")

        // The reply's link: its thread, found from the event itself.
        traceStep("testCopiedLinksA 20: room.terminate()")
        room.terminate()
        traceStep("testCopiedLinksA 21: let thread = try launch(openURL: replyLink, startInRoom: false)")
        let thread = try launch(openURL: replyLink, startInRoom: false)
        traceStep("testCopiedLinksA 22: XCTAssertTrue(thread.descendants(matching: .any)['thread.header'].wait")
        XCTAssertTrue(thread.descendants(matching: .any)["thread.header"].waitForExistence(timeout: 60), "a thread reply's link did not open its thread")
        traceStep("testCopiedLinksA 23: save(thread, 'link-opened-thread')")
        save(thread, "link-opened-thread")
    }

    /// Copies the message menu's link and pastes it into the composer through the edit menu (the
    /// test runner may not read the app's pasteboard without a prompt); returns it.
    private func copyLink(_ app: XCUIApplication, into composer: XCUIElement) throws -> String {
        traceStep("private copyLink 1: let copy = app.buttons['Link kopieren']")
        let copy = app.buttons["Link kopieren"]
        traceStep("private copyLink 2: XCTAssertTrue(copy.waitForExistence(timeout: 20), 'no ''Link kopieren'")
        XCTAssertTrue(copy.waitForExistence(timeout: 20), "no \"Link kopieren\" in the menu")
        traceStep("private copyLink 3: copy.tap()")
        copy.tap()
        traceStep("private copyLink 4: XCTAssertTrue(copy.waitForNonExistence(timeout: 5), 'the menu did not ")
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5), "the menu did not close")
        traceStep("private copyLink 5: composer.press(forDuration: 1.2)")
        composer.press(forDuration: 1.2)
        traceStep("private copyLink 6: let paste = app.menuItems.matching(NSPredicate(format: 'label IN %@', ")
        let paste = app.menuItems.matching(NSPredicate(format: "label IN %@", ["Einsetzen", "Paste"])).firstMatch
        traceStep("private copyLink 7: XCTAssertTrue(paste.waitForExistence(timeout: 10), 'no paste in the co")
        XCTAssertTrue(paste.waitForExistence(timeout: 10), "no paste in the composer's menu")
        traceStep("private copyLink 8: paste.tap()")
        paste.tap()
        let link = composer.value as? String ?? ""
        // The brand's chat host: the beta app's is the test chat's (chat.beta.iphoneblog.de, #246).
        // The path form both apps write (#287, web #111).
        traceStep("private copyLink 9: XCTAssertTrue(link.hasPrefix(Brand.chatLinkURL.trimmingCharacters(in: ")
        XCTAssertTrue(link.hasPrefix(Brand.chatLinkURL.trimmingCharacters(in: ["/"]) + "/r/"), "copied link is \(link)")
        traceStep("private copyLink 10: XCTAssertTrue(link.contains('/$'), 'copied link names no message: '(li")
        XCTAssertTrue(link.contains("/$"), "copied link names no message: \(link)")
        traceStep("private copyLink 11: XCTAssertFalse(link.contains('matrix.to'), 'copied link is still matri")
        XCTAssertFalse(link.contains("matrix.to"), "copied link is still matrix.to: \(link)")
        return link
    }

    private func launch(openURL: String? = nil, startInRoom: Bool = true) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"], let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.app([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
        ], arguments: TestApp.english)
        if !startInRoom { app.launchEnvironment["IPHONEBLOG_START_ROOM"] = nil; app.launchEnvironment["IPHONEBLOG_START_TAB"] = "blog" }
        if let openURL { app.launchEnvironment["IPHONEBLOG_OPEN_URL"] = openURL }
        SharedApp.launch(app)
        guard startInRoom else { return app }
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitUntilHittable(timeout: 30), "the composer takes no tap")
        return app
    }

    /// Sends a text message of its own and long-presses it. Message text reports no frame to
    /// XCUITest; the newest message sits just above the composer, so the press goes there.
    private func sendAndLongPress(_ app: XCUIApplication, composer: XCUIElement, body: String) throws -> XCUIElement {
        traceStep("private sendAndL 1: XCTAssertTrue(composer.waitForExistence(timeout: 30), 'no composer')")
        XCTAssertTrue(composer.waitForExistence(timeout: 30), "no composer")
        traceStep("private sendAndL 2: composer.tap()")
        composer.tap()
        traceStep("private sendAndL 3: composer.typeText(body)")
        composer.typeText(body)
        traceStep("private sendAndL 4: app.buttons['room-send_button'].tap()")
        app.buttons["room-send_button"].tap()
        traceStep("private sendAndL 5: let sent = app.textViews.matching(NSPredicate(format: 'value CONTAINS ")
        let sent = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", body)).firstMatch
        traceStep("private sendAndL 6: XCTAssertTrue(sent.waitForExistence(timeout: 60), 'the test message di")
        XCTAssertTrue(sent.waitForExistence(timeout: 60), "the test message did not appear")
        traceStep("private sendAndL 7: sleep(2)")
        sleep(2)
        traceStep("private sendAndL 8: app.coordinate(withNormalizedOffset: .zero)")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.width * 0.4, dy: composer.frame.minY - 48))
            .press(forDuration: 1.2)
        return sent
    }

    /// A passing run drops its attachments; with IPHONEBLOG_SHOTS set (as TEST_RUNNER_…), the
    /// screenshots also land in the runner's temporary folder, under iphoneblog-shots/, where
    /// the simulator's data folder on the Mac holds them.
    private func save(_ app: XCUIApplication, _ name: String) {
        guard env["IPHONEBLOG_SHOTS"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iphoneblog-shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
    }
}

private extension XCUIElement {
    /// Empties a text view through its edit menu: "Alles auswählen", then delete.
    func clearText() {
        guard let text = value as? String, !text.isEmpty else { return }
        press(forDuration: 1.2)
        let app = XCUIApplication()
        let all = app.menuItems.matching(NSPredicate(format: "label IN %@", ["Alles auswählen", "Select All"])).firstMatch
        if all.waitForExistence(timeout: 5) {
            all.tap()
            typeText(XCUIKeyboardKey.delete.rawValue)
        } else {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
        }
    }
}
