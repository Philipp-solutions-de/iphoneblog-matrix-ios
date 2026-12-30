import XCTest

/// A post that is only a link shows one line, picture, title and site (hub#252). The pages are this Mac's own.
final class LinkLineUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private let title = "Heizung smart nachrüsten: fünf Thermostate im Vergleich"

    /// The address first, then the title in its place; the line is as tall as before and nothing moves. A link
    /// with a sentence keeps its large preview. A long press shows the address in full.
    func testTheTitleTakesTheAddressesPlaceAndNothingMoves() throws {
        let page = try page(title: title), rig = try RedDotsRig(self, room: "Links")
        for n in 1...3 { try rig.anna.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.anna.send(page.url, in: rig.room)
        try rig.anna.send("Danach \(rig.stamp)", in: rig.room)
        let app = rig.launch(inRoom: true)
        XCTAssertTrue(waitUntil(120) { RedDotsRig.isOnScreen("Danach \(rig.stamp)", app) }, "the room did not open")
        XCTAssertTrue(waitUntil(30) { page.isAskedFor }, "nothing asked for the page")
        sleep(2)
        let before = try XCTUnwrap(cell(page.url, app), "the address is not shown while the preview loads")
        let above = try XCTUnwrap(cell("Zeile 3 \(rig.stamp)", app)), below = try XCTUnwrap(cell("Danach \(rig.stamp)", app))
        attach(app, "linkline-loading")

        page.answer()
        XCTAssertTrue(waitUntil(40) { self.cell(self.title, app) != nil }, "the title does not come")
        sleep(2)
        attach(app, "linkline-loaded")
        XCTAssertEqual(try XCTUnwrap(cell(title, app)), before, "the line moved or has another height")
        XCTAssertEqual(cell("Zeile 3 \(rig.stamp)", app), above)
        XCTAssertEqual(cell("Danach \(rig.stamp)", app), below)
        XCTAssertNil(cell(page.url, app), "the address is still there")
        XCTAssertNotNil(cell("\(title), 127.0.0.1", app), "the site is missing")
        XCTAssertLessThan(before.height, 110)

        // The menu of a long press names the address in full.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: before.midX, dy: before.maxY - 30)).press(forDuration: 1.2)
        let menu = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", page.url)).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "the long press does not name the address")
        attach(app, "linkline-menu")
    }

    func testALinkWithASentenceKeepsItsPreviewAndAPageWithoutATitleItsAddress() throws {
        let page = try page(title: title), silent = try self.page(title: "- Ohne")
        [page, silent].forEach { $0.answer() }
        let rig = try RedDotsRig(self, room: "Links")
        try rig.anna.send("Lesenswert \(rig.stamp): \(page.url)", in: rig.room)
        try rig.anna.send(silent.url, in: rig.room)
        let app = rig.launch(inRoom: true)
        XCTAssertTrue(waitUntil(120) { (self.cell("Lesenswert \(rig.stamp)", app)?.height ?? 0) > 200 }, "the large preview is gone")
        sleep(3)
        attach(app, "linkline-sentence")
        XCTAssertNotNil(cell(silent.url, app), "a title that is none stands in the address's place")
        XCTAssertNil(cell("- Ohne", app))
    }

    /// The tap opens the player where the line stood: the post stays where it is, and no thread opens.
    func testATapOpensAVideoInItsPlace() throws {
        let page = try page(title: "Werkstatt im Winter: ein Regal aus Resten")
        page.answer()
        let rig = try RedDotsRig(self, room: "Links")
        for n in 1...30 { try rig.anna.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.anna.send(page.url, in: rig.room)
        for n in 1...3 { try rig.anna.send("Danach \(n) \(rig.stamp)", in: rig.room) }
        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_VIDEO_PAGE": "seite"])
        // The room opens at the first new message; the video stands near its end.
        let toEnd = app.buttons["room.jumpToEnd"]
        XCTAssertTrue(waitUntil(120) { toEnd.exists || self.cell("Danach 3 \(rig.stamp)", app) != nil }, "the room did not open")
        if toEnd.exists { toEnd.tap() }
        XCTAssertTrue(waitUntil(60) { RedDotsRig.isOnScreen("Danach 3 \(rig.stamp)", app) && self.cell("Werkstatt im Winter", app) != nil }, "no line for the video")
        sleep(3)
        attach(app, "linkline-video")
        let line = try XCTUnwrap(cell("Werkstatt im Winter", app)), below = try XCTUnwrap(cell("Danach 1 \(rig.stamp)", app))
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: line.midX, dy: line.maxY - 30)).tap()
        XCTAssertTrue(player(app).waitForExistence(timeout: 10), "the player did not open")
        XCTAssertGreaterThan(player(app).frame.height, line.height + 60)
        sleep(2)
        attach(app, "linkline-video-open")
        // At the room's end the newest messages stay where they are, and the player opens upwards.
        XCTAssertEqual(try XCTUnwrap(cell("Danach 1 \(rig.stamp)", app)).minY, below.minY, accuracy: 1, "the list jumped")
        XCTAssertEqual(threads(app), 0, "the tap opened the thread")
    }

    /// Further up the message above stays, and the player opens downwards. Where the composer would cover it the
    /// list moves up as far as it takes, and no further.
    func testAVideoFurtherUpOpensDownwards() throws { try openFurtherUp(isLow: false) }
    func testAVideoAboveTheComposerOpensInFullView() throws { try openFurtherUp(isLow: true) }

    private func openFurtherUp(isLow: Bool) throws {
        let page = try page(title: "Werkstatt im Winter: ein Regal aus Resten")
        page.answer()
        let rig = try RedDotsRig(self, room: "Links")
        for n in 1...40 { try rig.anna.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.anna.send(page.url, in: rig.room)
        for n in 1...40 { try rig.anna.send("Danach \(n) \(rig.stamp)", in: rig.room) }
        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_VIDEO_PAGE": "seite"])
        let toEnd = app.buttons["room.jumpToEnd"]
        XCTAssertTrue(toEnd.waitForExistence(timeout: 120), "the room did not open at its first new message")
        sleep(3)
        let composer = app.buttons["room-send_button"].frame.minY - 14
        // The table keeps rows off the screen as well, some where they stood before the room had opened.
        func seen(_ text: String) -> CGRect? { cell(text, app).flatMap { $0.maxY > 60 && $0.minY < composer ? $0 : nil } }
        // By hand to the video: in the middle, or right above the composer.
        let goal = isLow ? composer - 12 : composer * 0.55
        for _ in 0..<20 {
            let now = seen("Werkstatt im Winter")?.maxY ?? (goal + (seen("Danach ") == nil ? 260 : -260))
            if abs(now - goal) < 12 { break }
            let way = max(-260, min(260, goal - now)), start = app.coordinate(withNormalizedOffset: CGVector(dx: RedDotsRig.isPad ? 0.7 : 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: way + (way > 0 ? 10 : -10))), withVelocity: .slow, thenHoldForDuration: 0.2)
            sleep(1)
        }
        sleep(1)
        let line = try XCTUnwrap(seen("Werkstatt im Winter"), "no line for the video"), above = try XCTUnwrap(cell("Zeile 40 \(rig.stamp)", app))
        XCTAssertEqual(line.maxY, goal, accuracy: 24, "the video does not stand where the test wants it")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: line.midX, dy: line.maxY - 30)).tap()
        XCTAssertTrue(player(app).waitForExistence(timeout: 10), "the player did not open")
        sleep(2)
        attach(app, isLow ? "linkline-video-low" : "linkline-video-middle")
        let player = try XCTUnwrap(cell("Werkstatt im Winter", app)), after = try XCTUnwrap(cell("Zeile 40 \(rig.stamp)", app))
        XCTAssertLessThanOrEqual(player.maxY, composer + 14, "the composer covers the player")
        if isLow {
            XCTAssertGreaterThan(player.maxY, composer - 40, "the list moved further than it had to")
        } else {
            XCTAssertEqual(after.minY, above.minY, accuracy: 1, "the list jumped")
        }
    }

    /// Full screen turns the iPhone, and the iPad follows its reader's turn; afterwards the list stands where it stood.
    func testFullScreenTurnsAndTheListStays() throws {
        let page = try PreviewPage(title: "Werkstatt im Winter: ein Regal aus Resten", colour: .systemBrown, content: """
        <meta name="viewport" content="width=device-width"><button style="position:fixed;inset:0;width:100%;height:100%;font-size:30px"
        onclick="document.webkitFullscreenElement ? document.webkitExitFullscreen() : document.documentElement.webkitRequestFullscreen()">Ganzer Schirm</button>
        """)
        addTeardownBlock { page.stop(); XCUIDevice.shared.orientation = .portrait }
        page.answer()
        let rig = try RedDotsRig(self, room: "Links")
        for n in 1...30 { try rig.anna.send("Zeile \(n) \(rig.stamp)", in: rig.room) }
        try rig.anna.send(page.url, in: rig.room)
        for n in 1...3 { try rig.anna.send("Danach \(n) \(rig.stamp)", in: rig.room) }
        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_VIDEO_PAGE": "seite"])
        let toEnd = app.buttons["room.jumpToEnd"]
        XCTAssertTrue(waitUntil(120) { toEnd.exists || self.cell("Danach 3 \(rig.stamp)", app) != nil }, "the room did not open")
        if toEnd.exists { toEnd.tap() }
        XCTAssertTrue(waitUntil(60) { RedDotsRig.isOnScreen("Danach 3 \(rig.stamp)", app) && self.cell("Werkstatt im Winter", app) != nil }, "no line for the video")
        sleep(3)
        let line = try XCTUnwrap(cell("Werkstatt im Winter", app))
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: line.midX, dy: line.maxY - 30)).tap()
        let button = app.webViews.buttons["Ganzer Schirm"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), "the player did not open")
        sleep(2)
        let small = button.frame, before = try places(rig, app)
        button.tap()
        if RedDotsRig.isPad { sleep(2); XCUIDevice.shared.orientation = .landscapeLeft }
        XCTAssertTrue(waitUntil(15) { button.exists && button.frame.width > small.width * 1.5 && button.frame.width > button.frame.height }, "no full screen, sideways")
        sleep(2)
        attach(app, "linkline-full")
        if RedDotsRig.isPad { XCUIDevice.shared.orientation = .portrait; sleep(3) }
        button.tap()
        XCTAssertTrue(waitUntil(15) { button.exists && abs(button.frame.width - small.width) < 2 }, "full screen stays")
        sleep(3)
        attach(app, "linkline-full-back")
        XCTAssertEqual(try places(rig, app), before, "the list moved")
        XCTAssertEqual(threads(app), 0, "a tap in the player opened the thread")
    }

    /// Where the messages around the player stand.
    private func places(_ rig: RedDotsRig, _ app: XCUIApplication) throws -> [Int] {
        try ["Zeile 30 ", "Danach 1 ", "Danach 3 "].map { Int(try XCTUnwrap(cell("\($0)\(rig.stamp)", app), $0).minY.rounded()) }
    }

    /// The player says so when it cannot load, with two ways on, and is as tall as one that plays.
    func testAVideoThatDoesNotLoadSaysSo() throws {
        let page = try page(title: "Werkstatt im Winter: ein Regal aus Resten")
        page.answer()
        let rig = try RedDotsRig(self, room: "Links")
        try rig.anna.send("Davor \(rig.stamp)", in: rig.room)
        try rig.anna.send(page.url, in: rig.room)
        try rig.anna.send("Danach \(rig.stamp)", in: rig.room)
        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_VIDEO_PAGE": "seite"])
        XCTAssertTrue(waitUntil(120) { self.cell("Werkstatt im Winter", app) != nil }, "no line for the video")
        sleep(3)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Video abspielen: Werkstatt im Winter'")).firstMatch.exists, "VoiceOver has no button to play the video")
        let line = try XCTUnwrap(cell("Werkstatt im Winter", app))
        page.stop()
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: line.midX, dy: line.maxY - 30)).tap()
        let again = app.buttons["row-link-player-again"], youTube = app.buttons["row-link-player-page"]
        XCTAssertTrue(again.waitForExistence(timeout: 30), "no word on the video that does not load")
        XCTAssertTrue(youTube.isHittable)
        XCTAssertTrue(app.staticTexts["Das Video lässt sich gerade nicht laden."].exists)
        attach(app, "linkline-video-fails")
        let height = try XCTUnwrap(cell("Werkstatt im Winter", app)).height
        XCTAssertGreaterThan(height, line.height + 60)
        // Beside the buttons, then on one.
        app.staticTexts["Das Video lässt sich gerade nicht laden."].tap()
        sleep(2)
        XCTAssertEqual(threads(app), 0, "a tap on the notice opened the thread")
        again.tap()
        sleep(2)
        XCTAssertEqual(threads(app), 0, "a tap on the button opened the thread")
        XCTAssertTrue(waitUntil(30) { again.exists && again.isHittable }, "the second try says nothing")
        XCTAssertEqual(try XCTUnwrap(cell("Werkstatt im Winter", app)).height, height, accuracy: 1)
    }

    /// Pictures to look at: with a title, without one, a video closed and open, light and dark.
    func testPicturesInLightAndDark() throws {
        let page = try page(title: title), silent = try self.page(title: "- Ohne", colour: .systemIndigo)
        let film = try self.page(title: "Werkstatt im Winter: ein Regal aus Resten", colour: .systemBrown)
        [page, silent, film].forEach { $0.answer() }
        let rig = try RedDotsRig(self, room: "Technik", isStamped: false)
        try rig.anna.send("Moin zusammen, hat jemand Erfahrung mit smarten Thermostaten?", in: rig.room)
        try rig.anna.send(page.url, in: rig.room)
        try rig.anna.send(silent.url, in: rig.room)
        try rig.anna.send(film.url + "?film", in: rig.room)
        try rig.anna.send("Das Regal baue ich nach.", in: rig.room)
        for look in ["light", "dark"] {
            let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_VIDEO_PAGE": "film", "IPHONEBLOG_APPEARANCE": look])
            XCTAssertTrue(waitUntil(120) { self.cell("Werkstatt im Winter", app) != nil && self.cell(self.title, app) != nil && self.cell(silent.url, app) != nil }, "the lines are missing")
            sleep(4)
            attach(app, "linkline-\(look)")
            let line = try XCTUnwrap(cell("Werkstatt im Winter", app))
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: line.midX, dy: line.maxY - 30)).tap()
            sleep(4)
            attach(app, "linkline-\(look)-open")
            app.terminate()
        }
    }

    /// Pictures of every place and size: a room with posts, a thread, the largest text.
    func testInAThreadAndAtTheLargestTextSize() throws {
        let page = try page(title: title), second = try self.page(title: "Das erste NAS: so gelingt der Umzug", colour: .systemIndigo)
        [page, second].forEach { $0.answer() }
        let rig = try RedDotsRig(self, room: "Links")
        let root = try rig.anna.send(page.url, in: rig.room)
        try rig.anna.send("Ich habe zwei im Bad. Das Einrichten ging schnell, nur das Anlernen hat gedauert.", in: rig.room)
        try rig.anna.send(second.url, in: rig.room)
        try rig.anna.send(second.url, in: rig.room, thread: root)
        var app = rig.launch(inRoom: true)
        XCTAssertTrue(waitUntil(120) { self.cell("Das erste NAS", app) != nil && self.cell(self.title, app) != nil }, "the lines are missing")
        sleep(3)
        attach(app, "linkline-room")
        let card = app.buttons["thread-row"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "no thread card")
        card.tap()
        XCTAssertTrue(waitUntil(30) { app.buttons["thread-row"].firstMatch.isHittable == false || RedDotsRig.isPad }, "the thread did not open")
        sleep(4)
        attach(app, "linkline-thread")
        XCTAssertNotNil(cell("Das erste NAS", app), "no line in the thread")
        app.terminate()

        app = rig.launch(inRoom: true, arguments: Self.largest)
        XCTAssertTrue(waitUntil(120) { self.cell("Das erste NAS", app) != nil }, "no line at the largest size")
        sleep(3)
        attach(app, "linkline-largest")
        XCTAssertNotNil(cell("Das erste NAS: so gelingt der Umzug, 127.0.0.1", app))
    }

    // MARK: Helpers

    private func page(title: String, colour: UIColor = .systemOrange) throws -> PreviewPage {
        let page = try PreviewPage(title: title, colour: colour)
        addTeardownBlock { page.stop() }
        return page
    }

    private func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if condition() { return true }; usleep(400_000) }
        return condition()
    }

    /// The row whose text contains `text`, from one look at the screen.
    private func cell(_ text: String, _ app: XCUIApplication) -> CGRect? { cells(app).first { $0.text.contains(text) }?.frame }

    /// A thread's header.
    private func threads(_ app: XCUIApplication) -> Int {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Thread von'")).count
    }

    private func player(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["row-link-player"].firstMatch }

    private func cells(_ app: XCUIApplication) -> [(frame: CGRect, text: String)] {
        guard let root = try? app.snapshot() else { return [] }
        var found: [(frame: CGRect, text: String)] = []
        func text(_ node: XCUIElementSnapshot) -> String {
            ([node.label, node.value as? String ?? ""] + node.children.map(text)).filter { !$0.isEmpty }.joined(separator: "\n")
        }
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType == .cell, node.frame.height > 0 { found.append((node.frame, text(node))) } else { node.children.forEach(walk) }
        }
        walk(root)
        return found
    }
}
