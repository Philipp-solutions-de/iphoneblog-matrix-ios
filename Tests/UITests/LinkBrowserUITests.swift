import XCTest

/// "Links öffnen" on Ich (hub#190): a link to another site opens in the app, and in Safari once
/// the setting says so. The tests leave it on "In der App", the default.
final class LinkBrowserUITests: XCTestCase {
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")

    override func setUp() {
        continueAfterFailure = false
    }

    /// The card under a message with a link opens the page in the app, not the message's thread.
    /// (A tap on the link in the text never reaches it from XCUITest: ProfileUITests.)
    func testALinkCardInTheChatOpensInTheApp() throws {
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom("Karte \(stamp)")
        try me.addChild(room, toSpace: space, order: "z\(stamp)")
        let host = "l\(stamp).example.org"
        try me.send("Karte https://\(host)/", in: room)

        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "room did not open")
        let card = app.links.matching(NSPredicate(format: "label CONTAINS %@", host)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "no card under the message")
        sleep(3) // the preview tries to load, then the row keeps its height
        attach(app, "link-card")
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(page(app).waitForExistence(timeout: 20), "the card opened no page in the app")
        XCTAssertNotEqual(safari.state, .runningForeground, "the card left the app")
        attach(app, "link-card-page")
        closePage(app)
        XCTAssertTrue(app.buttons["room-send_button"].waitUntilHittable(timeout: 10), "not back in the room")
    }

    // MARK: - Helpers

    /// The page in Safari's view: neither Lizenzen nor a room has a web view of its own.
    private func page(_ app: XCUIApplication) -> XCUIElement {
        app.webViews.firstMatch
    }

    /// Safari's view closes with its own button, whose name depends on the system.
    private func closePage(_ app: XCUIApplication) {
        let names = ["Fertig", "Schließen", "Done", "Close"]
        let buttons = app.buttons.matching(NSPredicate(format: "label IN %@", names)).allElementsBoundByIndex
        if let button = buttons.last(where: \.isHittable) {
            // Its middle: `tap()` took the corner of the round button's frame and missed it.
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            XCTFail("no button closes the page: \(app.buttons.allElementsBoundByIndex.map(\.label))")
        }
    }
}
