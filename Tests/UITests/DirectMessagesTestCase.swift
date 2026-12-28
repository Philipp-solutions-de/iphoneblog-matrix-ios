import XCTest

/// The ways through the screens of direct messages (hub#234), for the tests against the stub and
/// those against a real server.
class DirectMessagesTestCase: XCTestCase {
    func find(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func badges(_ app: XCUIApplication) -> String {
        let label = app.staticTexts["debug.badges"]
        return label.exists ? label.label : ""
    }

    /// The numbers, and with `dot` a waiting request's dots: on "Direkt", and on "one" above it, the
    /// iPad's Foyer (one setting in the app).
    func expectBadges(_ app: XCUIApplication, _ numbers: String, dot: Bool = false, _ why: String, timeout: TimeInterval = 60) {
        let expected = numbers + (dot ? " direct=dot one=dot" : "")
        XCTAssertTrue(waitUntil(timeout: timeout) { self.badges(app) == expected }, "\(why): \(badges(app)), not \(expected)")
    }

    func tab(_ name: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    /// The iPad's tabs at the top; a window too narrow for them has the iPhone's. A bar turned on by its
    /// ">" shows its last entries only.
    func isWide(_ app: XCUIApplication) -> Bool {
        RedDotsRig.isPad && (tab("Foyer", app).exists || { $0.exists && $0.frame.maxY < 100 }(tab("Für dich", app)))
    }

    /// The row in the Foyer's sidebar, in the iPhone's layout the tile on the hub.
    func direkt(_ app: XCUIApplication) -> XCUIElement { find(app, isWide(app) ? "foyer.direct" : "one.direct") }

    /// Back from another tab to where "Direkt" is, as it was left.
    func backToDirekt(_ app: XCUIApplication) { tab(isWide(app) ? "Foyer" : "one", app).tap() }

    /// On the iPhone the tile lies under the cover flow.
    func showDirekt(_ app: XCUIApplication, timeout: TimeInterval = 120) {
        XCTAssertTrue(waitUntil(timeout: timeout) { !self.badges(app).isEmpty }, "the app did not start")
        for _ in 0..<8 where !(direkt(app).waitForExistence(timeout: 10) && direkt(app).isHittable) {
            if isWide(app) { backToDirekt(app) } else { app.swipeUp() }
        }
        XCTAssertTrue(direkt(app).isHittable, "no way in to \"Direkt\"")
    }

    func openConversations(_ app: XCUIApplication) {
        showDirekt(app)
        direkt(app).tap()
        if !isWide(app) { XCTAssertTrue(app.navigationBars.staticTexts["Direkt"].waitForExistence(timeout: 10), "the list has no title") }
    }

    /// Out of what a row opened, back to the list; the iPad's card has no bar.
    func backToList(_ app: XCUIApplication) {
        (isWide(app) ? app.buttons["direct.back"] : app.navigationBars.buttons.firstMatch).tap()
    }

    /// "Für dich", for its row of a conversation.
    func openForYou(_ app: XCUIApplication) {
        let tab = tab("Für dich", app)
        XCTAssertTrue(tab.waitForExistence(timeout: 20), "no tab \"Für dich\"")
        tab.tap()
    }

    /// Taps "Kontaktanfrage senden…" where the server says no; the words under it.
    func tapAsk(_ app: XCUIApplication) -> XCUIElement {
        let ask = app.buttons["profile.dm.ask"], note = app.staticTexts["profile.dm.note"]
        XCTAssertTrue(ask.waitForExistence(timeout: 120), "no \"Kontaktanfrage senden…\" on the profile")
        XCTAssertFalse(note.exists)
        ask.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 20), "no word on why not")
        XCTAssertFalse(find(app, "request.field").exists, "the sheet opens all the same")
        XCTAssertFalse(ask.isEnabled, "the button looks as if one could ask")
        return note
    }

    func write(_ request: String, in app: XCUIApplication) {
        let ask = app.buttons["profile.dm.ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 120), "no \"Kontaktanfrage senden…\" on the profile")
        XCTAssertEqual(ask.label, "Kontaktanfrage senden…")
        attach(app, "dm-profile")
        ask.tap()
        let field = find(app, "request.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no text field")
        XCTAssertFalse(app.buttons["request.send"].isEnabled, "an empty request can be sent")
        XCTAssertFalse(app.navigationBars.buttons["Senden"].exists, "the same button twice")
        field.tap()
        field.typeText(request)
    }
}
