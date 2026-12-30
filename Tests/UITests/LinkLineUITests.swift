import XCTest

/// A post that is only a link shows one line, picture, title and site (hub#252). The pages are this Mac's own.
final class LinkLineUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private let title = "Heizung smart nachrüsten: fünf Thermostate im Vergleich"

    /// The address first, then the title in its place; the line is as tall as before and nothing moves. A long
    /// press shows the address in full.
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

    // MARK: Helpers

    private func page(title: String) throws -> PreviewPage {
        let page = try PreviewPage(title: title, colour: .systemOrange)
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
