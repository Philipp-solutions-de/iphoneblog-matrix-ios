import XCTest

/// A long thread, all read, opens at its end: the newest reply stands above the input field, however
/// often it is opened (ios#580). And only an opening goes there: whoever read further up finds their
/// place again after a picture or another tab.
final class ThreadEndUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    func testEveryOpeningShowsTheNewestReply() throws {
        let (app, row, label, root) = try longThread()
        for n in 1...8 {
            open(app, row)
            sleep(3)
            assertNewestIsFree(app, "Antwort 40 \(label)", "opening \(n)")
            close(app)
        }
        // One that arrives while the thread is open shows as well, and in the next openings.
        open(app, row)
        sleep(3)
        _ = try TestServer.signedIn(2) { try $0.send("Danach \(label)", in: self.room, thread: root) }
        XCTAssertTrue(waitFor(20) { self.frame(app, "Danach \(label)") != nil }, "the new reply did not come")
        sleep(2)
        assertNewestIsFree(app, "Danach \(label)", "a reply that just came")
        close(app)
        open(app, row)
        sleep(3)
        assertNewestIsFree(app, "Danach \(label)", "opening after the new reply")
    }

    func testTheKeyboardKeepsTheNewestReplyAboveTheField() throws {
        let (app, row, label, _) = try longThread()
        open(app, row)
        close(app)
        open(app, row)
        sleep(3)
        assertNewestIsFree(app, "Antwort 40 \(label)", "before typing")
        field(app).tap()
        sleep(3)
        assertNewestIsFree(app, "Antwort 40 \(label)", "typing")
        // Pulled a little, the list puts the keyboard away. Then back to its end, further than there is to go.
        drag(app, by: 30)
        XCTAssertTrue(waitFor(5) { self.field(app).frame.minY > app.frame.maxY - 200 }, "the keyboard stayed")
        for _ in 1...3 { drag(app, by: -300) }
        sleep(3)
        assertNewestIsFree(app, "Antwort 40 \(label)", "after typing")
    }

    /// Scrolled up, the picture on screen: the place stays after the picture and after another tab.
    func testComingBackKeepsThePlace() throws {
        // Far enough up that it is out of sight at the thread's end.
        let place = Self.isPad ? 8 : 22
        let (app, row, label, _) = try longThread(pictureAfter: place)
        open(app, row)
        sleep(3)
        XCTAssertNil(picture(app), "the picture shows without scrolling")
        for _ in 1...6 where picture(app) == nil { drag(app, by: 300); sleep(1) }
        sleep(2)
        let near = "Antwort \(place) \(label)"
        let before = try XCTUnwrap(textTop(app, near), "not scrolled to the picture")
        XCTAssertNil(newestOnScreen(app, "Antwort 40 \(label)"), "not scrolled up")

        try XCTUnwrap(picture(app), "no picture").tap()
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Fertig', 'Schließen', 'Done', 'Close'}")).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 20), "the picture did not open")
        attach(app, "picture")
        close.tap()
        XCTAssertTrue(waitFor(10) { self.field(app).isHittable }, "the picture did not close")
        sleep(2)
        XCTAssertEqual(try XCTUnwrap(textTop(app, near), "gone after the picture"), before, accuracy: 1, "after the picture")

        tab(app, "Blog").tap()
        sleep(3)
        tab(app, "Für dich").tap()
        XCTAssertTrue(field(app).waitForExistence(timeout: 10), "the thread is not there any more")
        sleep(3)
        XCTAssertEqual(try XCTUnwrap(textTop(app, near), "gone after the other tab"), before, accuracy: 1, "after another tab")
        attach(app, "back again")
    }

    // MARK: The thread

    private var room: String { env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "" }
    private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    /// On the iPad the thread stands beside the list, whose cards show reply text too.
    private var threadMinX: CGFloat { Self.isPad ? 380 : 0 }

    /// 40 replies, all read, in "Für dich" because one of them names the reader.
    private func longThread(pictureAfter: Int? = nil) throws -> (XCUIApplication, XCUIElement, String, String) {
        guard !room.isEmpty else { throw XCTSkip("no test homeserver configured") }
        // The thread is read and stands below everything unread, and the list builds only the rows
        // near the screen: what earlier tests left unread would push it out of reach.
        TestServer.startWithAllRead()
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        defer { me.signOut(); anna.signOut() }
        let label = "Ende \(Int.random(in: 10000...99999))"
        if Self.isPad {
            let other = try me.send("Daneben \(label)", in: room)
            _ = try anna.send("Andere Antwort", in: room, mention: me.userID, thread: other)
        }
        let root = try me.send(label, in: room)
        _ = try anna.send("Erste Antwort", in: room, mention: me.userID, thread: root)
        var newest = ""
        for n in 1...40 {
            newest = try anna.send("Antwort \(n) \(label)", in: room, thread: root)
            guard n == pictureAfter else { continue }
            _ = try anna.sendContent(["msgtype": "m.image", "body": "bild.png", "filename": "bild.png",
                                      "url": try anna.uploadPNG(colored: .systemIndigo, width: 160, height: 90),
                                      "info": ["w": 160, "h": 90, "mimetype": "image/png"],
                                      "m.relates_to": ["rel_type": "m.thread", "event_id": root]], in: room)
        }
        try me.readReceipt(newest, in: room, thread: root)
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou", "IPHONEBLOG_READ_START": "1"], fresh: true)
        XCTAssertTrue(tab(app, "Für dich").waitForExistence(timeout: 120), "not signed in")
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@ AND NOT label CONTAINS 'Daneben'", label)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not in Für dich")
        return (app, row, label, root)
    }

    private func open(_ app: XCUIApplication, _ row: XCUIElement) {
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the thread left Für dich")
        row.tap()
        XCTAssertTrue(field(app).waitForExistence(timeout: 30), "the thread did not open")
    }

    /// The iPhone goes back to the list; on the iPad another thread takes its place.
    private func close(_ app: XCUIApplication) {
        guard Self.isPad else {
            app.tapBack()
            return XCTAssertTrue(field(app).waitForNonExistence(timeout: 10), "the thread did not close")
        }
        app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS 'Daneben '")).firstMatch.tap()
        XCTAssertTrue(waitFor(20) { self.frame(app, "Andere Antwort") != nil }, "the other thread did not open")
    }

    private func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        Self.isPad ? app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch : app.tabBars.buttons[name]
    }

    private func field(_ app: XCUIApplication) -> XCUIElement { app.textViews["Antworten…"].firstMatch }

    /// The picture, with all of it between the bars.
    private func picture(_ app: XCUIApplication) -> XCUIElement? {
        let picture = app.descendants(matching: .any).matching(identifier: "timeline-image.loaded").firstMatch
        guard picture.exists, picture.frame.minY > app.frame.minY + 160, picture.frame.maxY < field(app).frame.minY - 60 else { return nil }
        return picture
    }

    private func drag(_ app: XCUIApplication, by points: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: Self.isPad ? 0.7 : 0.5, dy: points > 0 ? 0.35 : 0.6))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: points)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    // MARK: Where a reply stands

    /// From one snapshot: the smallest element of the thread that has the text.
    private func frame(_ app: XCUIApplication, _ text: String) -> CGRect? {
        guard let root = try? app.snapshot() else { return nil }
        var found: CGRect?
        func walk(_ node: XCUIElementSnapshot) {
            if node.frame.minX >= threadMinX, node.frame.height > 0, node.frame.height < 160,
               (node.label + " " + (node.value as? String ?? "")).contains(text),
               node.frame.height < found?.height ?? .infinity { found = node.frame }
            node.children.forEach(walk)
        }
        walk(root)
        return found
    }

    /// Where the reply's text starts, to be compared with another look: the text itself, not the stand-in
    /// that begins with the sender's name and can be as tall (`RowsOnScreen`).
    private func textTop(_ app: XCUIApplication, _ text: String) -> CGFloat? {
        guard let root = try? app.snapshot() else { return nil }
        var found: CGFloat?
        func walk(_ node: XCUIElementSnapshot) {
            if node.frame.minX >= threadMinX, node.frame.height > 0,
               [node.label, node.value as? String ?? ""].contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == text }) { found = node.frame.minY }
            node.children.forEach(walk)
        }
        walk(root)
        return found
    }

    /// The reply when it stands above the input field.
    private func newestOnScreen(_ app: XCUIApplication, _ text: String) -> CGRect? {
        frame(app, text).flatMap { $0.midY < field(app).frame.minY ? $0 : nil }
    }

    private func assertNewestIsFree(_ app: XCUIApplication, _ text: String, _ what: String, line: UInt = #line) {
        let reply = frame(app, text), top = field(app).frame.minY
        XCTContext.runActivity(named: "end: \(what): \(reply.map { "\(Int($0.minY))–\(Int($0.maxY))" } ?? "not there"), field from \(Int(top))") { _ in }
        guard let reply else { return XCTFail("\(what): the newest reply is not there", line: line) }
        // Close above it, not somewhere up the screen: the list stands at its end.
        XCTAssertTrue((top - 80...top).contains(reply.midY), "\(what): the newest reply stands at \(Int(reply.midY)), the field begins at \(Int(top))", line: line)
        if reply.midY >= top { attach(app, "covered, \(what)") }
    }

    private func waitFor(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if condition() { return true }; usleep(300_000) }
        return condition()
    }
}

private extension TestServer {
    static func signedIn<T>(_ number: Int, _ body: (TestServer) throws -> T) throws -> T {
        let server = try signIn(number)
        defer { server.signOut() }
        return try body(server)
    }
}
