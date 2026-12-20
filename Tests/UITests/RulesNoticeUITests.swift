import XCTest

/// The rules for #one on the first visit (ios#292, ios#491): the card that says what a first post
/// agrees to and links the rules page, until "Verstanden". On the iPhone it stands on the #one
/// tab; on the iPad (wide, portrait and landscape) above the Foyer's room. Runs on both:
/// `DEVICE_TYPE="iPad Pro 11-inch (M5)" scripts/build.sh ui UI_ONLY=RulesNoticeUITests`.
final class RulesNoticeUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testTheRulesCardShowsOnTheFirstVisitUntilVerstanden() throws {
        let orientations: [UIDeviceOrientation] = isPad ? [.portrait, .landscapeLeft] : [.portrait]
        for orientation in orientations {
            let name = orientation == .portrait ? "portrait" : "landscape"
            XCUIDevice.shared.orientation = orientation
            let app = launch(reset: true)
            // The card and its parts share the identifier "rulesNotice": the first of them.
            let card = app.descendants(matching: .any)["rulesNotice"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 120), "no rules card on the first visit (\(name))")
            XCTAssertTrue(app.staticTexts["Regeln für #one"].firstMatch.exists, "the card has no title (\(name))")
            // By label: the card's identifier ("rulesNotice") reaches its buttons too.
            let read = app.buttons["Regeln lesen"].firstMatch, ok = app.buttons["Verstanden"].firstMatch
            XCTAssertTrue(read.isHittable, "Regeln lesen cannot be tapped (\(name))")
            XCTAssertTrue(ok.isHittable, "Verstanden cannot be tapped (\(name))")
            let window = app.windows.firstMatch.frame
            for part in [app.staticTexts["Regeln für #one"].firstMatch, read, ok] {
                XCTAssertTrue(window.contains(part.frame), "the card is not all on screen: \(part.label) (\(name))")
            }
            attach(app, "rules-card-\(isPad ? "ipad" : "iphone")-\(name)")
            if orientation == orientations.last {
                ok.tap()
                XCTAssertTrue(card.waitForNonExistence(timeout: 10), "Verstanden did not close the card")
            }
            SharedApp.drop()
        }
        // Read once, it stays away.
        let app = launch(reset: false)
        let ready = isPad ? app.buttons["profile.button"] : app.tabBars.firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 120), "the app did not start")
        sleep(3)
        XCTAssertFalse(app.descendants(matching: .any)["rulesNotice"].firstMatch.exists, "the card came back after Verstanden")
        SharedApp.drop()
    }

    private func launch(reset: Bool) -> XCUIApplication {
        var environment = [
            // The iPad's #one is the Foyer; the iPhone's the #one tab's hub.
            "IPHONEBLOG_START_TAB": isPad ? "foyer" : "chat", "IPHONEBLOG_START_HUB": "1",
            "IPHONEBLOG_RULES_NOTICE": "1",
        ]
        if reset { environment["IPHONEBLOG_RULES_RESET"] = "1" }
        return TestApp.launch(environment, fresh: true)
    }
}
