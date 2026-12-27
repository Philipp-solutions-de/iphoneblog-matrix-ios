import XCTest

/// "Schwache Verbindung" in a room, a thread and an article's discussion (ios#610): the banner has a place
/// of its own between the messages and the input field. It covers neither, the newest message stays in
/// sight as it comes and goes, the text of a reader further up does not move, and what is written can be sent.
final class ConnectionPlaceUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private enum Place { case room, thread, discussion }
    private struct Scene { let app: XCUIApplication, rig: RedDotsRig, room: String, root: String? }

    func testInARoom() throws { try atTheNewest(.room) }
    func testInAThread() throws { try atTheNewest(.thread) }
    func testInADiscussion() throws { try atTheNewest(.discussion) }
    func testInARoomInTheDark() throws { try atTheNewest(.room, extra: ["IPHONEBLOG_APPEARANCE": "dark"]) }
    func testInAThreadInTheDark() throws { try atTheNewest(.thread, extra: ["IPHONEBLOG_APPEARANCE": "dark"]) }
    func testInARoomWithLargerText() throws { try atTheNewest(.room, extra: ["IPHONEBLOG_APPEARANCE": "light"], textSize: "AccessibilityL") }
    func testInAThreadWithLargerText() throws { try atTheNewest(.thread, extra: ["IPHONEBLOG_APPEARANCE": "light"], textSize: "AccessibilityL") }

    func testFurtherUpInARoom() throws { try furtherUp(.room) }
    func testFurtherUpInAThread() throws { try furtherUp(.thread) }

    func testFramesInARoom() throws { try framesAreTrue(.room) }
    func testFramesInAThread() throws { try framesAreTrue(.thread) }
    func testFramesInADiscussion() throws { try framesAreTrue(.discussion) }

    func testSendInARoom() throws { try sends(.room) }
    func testSendInAThread() throws { try sends(.thread) }
    func testSendInADiscussion() throws { try sends(.discussion) }
    func testQuickSendInARoom() throws { try sendsWhileItMoves(.room) }
    func testQuickSendInAThread() throws { try sendsWhileItMoves(.thread) }

    // MARK: - Steps

    /// Every test here stands on `frame`, and what the system reports for a message need not be where it is
    /// drawn. So the newest messages are held against the screen: from the field upwards they are its lines of text.
    private func framesAreTrue(_ place: Place) throws {
        let scene = try open(place, extra: ["IPHONEBLOG_APPEARANCE": "light"]), app = scene.app
        try areDrawn((0..<4).map { "Zeile \(30 - $0) \(scene.rig.stamp)" }, place, app)
        let mine = "Eigene \(scene.rig.stamp)"
        write(mine, place, app)
        try XCTUnwrap(sendButton(beside: composer(place, app), app)).tap()
        XCTAssertTrue(waitUntil(timeout: 20) { self.frame(mine, app) != nil }, "\(place): my own message is not on screen")
        sleep(3)
        try areDrawn([mine], place, app)
    }

    private func areDrawn(_ newestFirst: [String], _ place: Place, _ app: XCUIApplication) throws {
        let frames = try newestFirst.map { try XCTUnwrap(frame($0, app), "\(place): \($0) is not on screen") }
        attach(app, "\(place)-frames")
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.lifetime = .keepAlways
        add(tree)
        let column = (frames[0].minX + 62)..<(frames[0].minX + 162) // beside the picture
        let lines = try linesDrawn(on: image, scale: CGFloat(image.width) / app.frame.width, in: column,
                                   from: app.frame.height * 0.4, to: composer(place, app).frame.minY - 4)
        XCTAssertGreaterThanOrEqual(lines.count, frames.count, "\(place): only these lines are drawn: \(lines)")
        for (text, (frame, line)) in zip(newestFirst, zip(frames, lines.reversed())) {
            XCTAssertTrue(line.lowerBound >= frame.minY && line.upperBound <= frame.maxY,
                          "\(place): \(text) is drawn at \(line), its frame says \(frame.minY)...\(frame.maxY)")
        }
    }

    /// Where dark text is drawn in this column of the screen, line by line from the top, in points.
    private func linesDrawn(on image: CGImage, scale: CGFloat, in column: Range<CGFloat>, from top: CGFloat, to bottom: CGFloat) throws -> [ClosedRange<CGFloat>] {
        let part = try XCTUnwrap(image.cropping(to: CGRect(x: column.lowerBound * scale, y: top * scale,
                                                           width: (column.upperBound - column.lowerBound) * scale, height: (bottom - top) * scale).integral))
        let width = part.width, height = part.height
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        let grey = UnsafeBufferPointer(start: try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self), count: width * height)
        var lines: [ClosedRange<CGFloat>] = []
        for row in 0..<height where grey[row * width..<(row + 1) * width].contains(where: { $0 < 110 }) {
            let y = top + CGFloat(row) / scale
            if let last = lines.last, y - last.upperBound < 3 { lines[lines.count - 1] = last.lowerBound...y } else { lines.append(y...y) }
        }
        return lines
    }

    /// The tap on send falls into the moment in which the banner comes, or goes: a little later in each
    /// round, over the whole time it used to slide. "Nochmal" passed over the button then and took the tap.
    private func sendsWhileItMoves(_ place: Place) throws {
        let scene = try open(place), app = scene.app, field = composer(place, app)
        var wanted: [String] = [], missed: [String] = []
        for round in 0..<8 {
            for state in ["weak", "good"] {
                let text = "Schnell \(round) \(state) \(scene.rig.stamp)"
                wanted.append(text)
                write(text, place, app)
                let send = try XCTUnwrap(sendButton(beside: field, app)), button = send.frame
                let spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: button.midX, dy: button.midY))
                DispatchQueue.global().asyncAfter(deadline: .now() + Double(round) * 0.1) { self.say(state) }
                spot.tap()
                if !waitUntil(timeout: 5, { !self.holds(field, text) }) { missed.append("\(state) after \(round * 100) ms") }
                XCTAssertTrue(state == "weak" ? banner(app).waitForExistence(timeout: 10) : banner(app).waitForNonExistence(timeout: 10),
                              "\(place): the banner does not follow \(state)")
                sleep(1)
                XCTAssertEqual(send.frame, button, "\(place): the send button has moved with the banner")
                if holds(field, text) { send.tap() } // so the next round has an empty field
            }
        }
        XCTAssertEqual(missed, [], "\(place): a tap on send as the banner moved sent nothing")
        XCTAssertTrue(waitUntil(timeout: 30) { ((try? scene.rig.anna.bodies(in: scene.room, from: scene.rig.member.userID)) ?? []) == wanted },
                      "\(place): not all messages went out, once and in order")
    }

    /// The keyboard is closed and the text is written as the connection turns weak: the banner lay over the
    /// send button, and took the tap meant for it.
    private func sends(_ place: Place) throws {
        let scene = try open(place), app = scene.app, field = composer(place, app)
        let text = "Abgeschickt \(scene.rig.stamp)"
        write(text, place, app)
        say("weak")
        let banner = banner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "\(place): no banner")
        sleep(1)
        attach(app, "\(place)-send")
        let send = try XCTUnwrap(sendButton(beside: field, app), "\(place): no send button")
        let button = send.frame, pill = banner.frame
        XCTAssertFalse(pill.intersects(button), "\(place): the banner \(pill) covers the send button \(button)")
        XCTAssertTrue(send.isHittable, "\(place): the send button cannot be tapped")
        send.tap()
        let sent = try XCTUnwrap(scene.rig.anna.message(in: scene.room, containing: text), "\(place): the message did not go out")
        XCTAssertEqual((sent["m.relates_to"] as? [String: Any])?["event_id"] as? String, scene.root, "\(place): sent to another place")
        XCTAssertTrue(banner.exists, "\(place): the banner is gone, so this proves nothing")
        XCTAssertTrue(waitUntil(timeout: 10) { self.frame(text, app).map { $0.maxY <= banner.frame.minY + 1 } ?? false },
                      "\(place): the message just sent is not in sight above the banner")
        attach(app, "\(place)-sent")
    }

    /// At the newest message, first without the keyboard, then with it.
    private func atTheNewest(_ place: Place, extra: [String: String] = [:], textSize: String? = nil) throws {
        let scene = try open(place, extra: extra, textSize: textSize), app = scene.app, rig = scene.rig
        let last = "Zeile 30 \(rig.stamp)"
        for keyboard in [false, true] {
            let what = "\(place)\(keyboard ? ", keyboard" : "")"
            if keyboard {
                composer(place, app).tap()
                XCTAssertTrue(waitUntil(timeout: 10) { self.isKeyboardUp(app) }, "\(what): no keyboard")
                sleep(1)
            }
            let before = try XCTUnwrap(frame(last, app), "\(what): the newest message is not on screen")
            XCTAssertLessThanOrEqual(before.maxY, composer(place, app).frame.minY, "\(what): the field covers the newest message without a banner")
            say("weak")
            let banner = banner(app)
            XCTAssertTrue(banner.waitForExistence(timeout: 10), "\(what): no banner")
            sleep(1)
            attach(app, "\(place)-\(keyboard ? "keyboard" : "plain")")
            XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "connection.banner").count, 1, "\(what): the banner is there twice")
            let field = composer(place, app).frame, pill = banner.frame
            XCTAssertLessThanOrEqual(pill.maxY, field.minY, "\(what): the banner \(pill) covers the field \(field)")
            let message = try XCTUnwrap(frame(last, app), "\(what): the newest message is gone")
            XCTAssertLessThanOrEqual(message.maxY, pill.minY + 1, "\(what): the banner \(pill) covers the newest message \(message)")
            XCTAssertTrue(app.buttons["connection.retry"].isHittable, "\(what): Nochmal cannot be tapped")
            say("good")
            XCTAssertTrue(banner.waitForNonExistence(timeout: 10), "\(what): the banner stays")
            sleep(1)
            let after = try XCTUnwrap(frame(last, app), "\(what): the newest message is gone after the banner")
            XCTAssertEqual(after.minY, before.minY, accuracy: 2, "\(what): the newest message is not back in its place")
        }
    }

    /// Scrolled back: the message being read stays where it is.
    private func furtherUp(_ place: Place) throws {
        let scene = try open(place), app = scene.app, rig = scene.rig
        // In the field's own column: on a wide iPad the thread stands beside its room.
        let middle = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: composer(place, app).frame.midX, dy: app.frame.height * 0.35))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.4)), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(2)
        let number = try XCTUnwrap((1...26).last { n in
            frame("Zeile \(n) \(rig.stamp)", app).map { $0.minY > app.frame.height * 0.25 && $0.maxY < app.frame.height * 0.6 } ?? false
        }, "no message in the middle of the screen")
        let text = "Zeile \(number) \(rig.stamp)"
        XCTAssertNil(frame("Zeile 30 \(rig.stamp)", app), "still at the newest message, so this proves nothing")
        let before = try XCTUnwrap(frame(text, app))
        say("weak")
        XCTAssertTrue(banner(app).waitForExistence(timeout: 10), "no banner")
        sleep(1)
        attach(app, "\(place)-further-up")
        XCTAssertEqual(try XCTUnwrap(frame(text, app), "gone with the banner").minY, before.minY, accuracy: 2, "the text moved as the banner came")
        say("good")
        XCTAssertTrue(banner(app).waitForNonExistence(timeout: 10), "the banner stays")
        sleep(1)
        XCTAssertEqual(try XCTUnwrap(frame(text, app), "gone after the banner").minY, before.minY, accuracy: 2, "the text moved as the banner went")
    }

    // MARK: - Helpers

    /// Writes into the field and closes the keyboard, as before a tap on send without one.
    private func write(_ text: String, _ place: Place, _ app: XCUIApplication) {
        let field = composer(place, app)
        field.tap()
        field.typeText(text)
        // A finger on the list closes the keyboard; pulled past the end, the list goes back there.
        let list = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: field.frame.midX, dy: app.frame.height * 0.4))
        list.press(forDuration: 0.05, thenDragTo: list.withOffset(CGVector(dx: 0, dy: -80)), withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(waitUntil(timeout: 10) { !self.isKeyboardUp(app) }, "\(place): the keyboard stays")
        sleep(1)
    }

    private func holds(_ field: XCUIElement, _ text: String) -> Bool { (field.value as? String ?? "").contains(text) }

    private func open(_ place: Place, extra: [String: String] = [:], textSize: String? = nil) throws -> Scene {
        let rig = try RedDotsRig(self, room: "Verbindung")
        // Else "Bevor du schreibst" stands before the member's first message, and holds it back.
        try rig.member.setAccountData("de.iphoneblog.posting_notice", ["acknowledged": true])
        var start = ["IPHONEBLOG_CONNECTION": "switch"].merging(extra) { $1 }
        // A discussion is a thread of the blog's room, which everyone may join.
        let room = place == .discussion ? try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"]) : rig.room
        if place == .discussion { try rig.anna.join(room) }
        var root: String?
        if place != .room {
            let first = try rig.anna.send("Anfang \(rig.stamp)", in: room)
            root = first
            if place == .thread {
                start["IPHONEBLOG_START_THREAD"] = "\(room)|\(first)"
            } else {
                start["IPHONEBLOG_START_TAB"] = "blog"
                start["IPHONEBLOG_START_DISCUSSION"] = first
            }
        }
        for n in 1...30 { try rig.anna.send("Zeile \(n) \(rig.stamp)", in: room, thread: root) }
        let app = rig.launch(inRoom: place == .room, extra: start,
                             arguments: textSize.map { ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\($0)"] } ?? [])
        if RedDotsRig.isPad, place == .thread {
            // The wide window starts in the thread's room; its card there opens the thread.
            let card = app.buttons.matching(identifier: "thread-row").firstMatch
            XCTAssertTrue(card.waitUntilHittable(timeout: 120), "no card of the thread in the room")
            card.tap()
        }
        if RedDotsRig.isPad, place == .discussion {
            // Signed in after its start, the wide window goes to the Mediathek once (Router.wide); the
            // discussion stays open in the Blog tab.
            let mediathek = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mediathek'")).firstMatch
            XCTAssertTrue(mediathek.waitForExistence(timeout: 120), "no wide window")
            sleep(2)
            app.buttons["Blog"].firstMatch.tap()
        }
        XCTAssertTrue(composer(place, app).waitUntilHittable(timeout: 120), "\(place) did not open")
        try goToTheEnd(place, app, newest: "Zeile 30 \(rig.stamp)")
        return Scene(app: app, rig: rig, room: room, root: root)
    }

    /// With new messages it opens at the first of them; from there to the end as a reader goes. The iPad's
    /// comments, opened before the sign-in was through, are at the end already.
    private func goToTheEnd(_ place: Place, _ app: XCUIApplication, newest: String) throws {
        let jump = app.buttons["room.jumpToEnd"].firstMatch
        let isAtTheEnd = { (self.frame(newest, app)?.maxY ?? .infinity) <= self.composer(place, app).frame.minY }
        XCTAssertTrue(waitUntil(timeout: 30) { jump.exists || isAtTheEnd() }, "\(place): neither at the first new message nor at the end")
        // Opened before the server had named the first new message, it stands at the end under "Zum ersten Neuen" and
        // goes there by itself once the answer is here (ios#587). Until then the end is not where it rests.
        let late = app.buttons.matching(identifier: "room.firstNew")
        _ = waitUntil(timeout: 30) { late.count == 0 }
        sleep(4) // the light on the first new message has faded, the list stands still
        if jump.exists { jump.tap() }
        XCTAssertTrue(waitUntil(timeout: 30, isAtTheEnd),
                      "\(place): the newest message is not on screen: \(String(describing: frame(newest, app))), field \(composer(place, app).frame)")
        XCTAssertTrue(jump.waitForNonExistence(timeout: 10), "\(place): not at the end")
        sleep(2)
    }

    private func composer(_ place: Place, _ app: XCUIApplication) -> XCUIElement {
        app.textViews[place == .thread ? "Antworten…" : "room-message_composer"].firstMatch
    }

    /// The field's own: on a wide iPad a room and its thread have one each.
    private func sendButton(beside field: XCUIElement, _ app: XCUIApplication) -> XCUIElement? {
        let end = field.frame.maxX
        return app.buttons.matching(identifier: "room-send_button").allElementsBoundByIndex.min { abs($0.frame.midX - end) < abs($1.frame.midX - end) }
    }

    /// On screen: a simulator with a hardware keyboard lists one below it.
    private func isKeyboardUp(_ app: XCUIApplication) -> Bool {
        let keyboard = app.keyboards.firstMatch
        return keyboard.exists && keyboard.frame.minY < app.frame.maxY - 100
    }

    private func banner(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "connection.banner").firstMatch
    }

    /// The message's row, whole and on screen, from one snapshot; the banner may lie over it. The row and not
    /// the text: what the system reports for the text inside lies 28 points too low (framesAreTrue).
    private func frame(_ text: String, _ app: XCUIApplication) -> CGRect? {
        guard let root = try? app.snapshot() else { return nil }
        let window = root.frame
        var found: CGRect?
        func holds(_ node: XCUIElementSnapshot) -> Bool { node.label.contains(text) || node.children.contains(where: holds) }
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType != .cell { return node.children.forEach(walk) }
            if node.frame.minY >= window.minY, node.frame.maxY <= window.maxY, !node.frame.isEmpty, holds(node) { found = node.frame }
        }
        walk(root)
        return found
    }

    /// The app's connection turns "weak" or "good" (ConnectionStatus, IPHONEBLOG_CONNECTION=switch).
    private func say(_ state: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("de.iphoneblog.ui-test.connection.\(state)" as CFString), nil, nil, true)
    }
}
