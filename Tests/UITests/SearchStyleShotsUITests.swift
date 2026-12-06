import XCTest

/// Design round 2026-12-06: the site search in three iOS styles (IPHONEBLOG_SEARCH_STYLE, see
/// SiteSearchStyles.swift), each with few hits and many, as screenshots to compare. Signed out,
/// against the search stand-in in scripts/blog-fixture-server.py ("zwei": two hits).
final class SearchStyleShotsUITests: XCTestCase {
    private var fixture: String { ProcessInfo.processInfo.environment["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(style: String, appearance: String = "light") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_SEARCH_STYLE": style,
            "IPHONEBLOG_APPEARANCE": appearance,
            "IPHONEBLOG_SIGNED_OUT": "1",
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1",
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_SEARCH_URL": "\(fixture)/_iphoneblog/v1/search",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app, fresh: true)
        return app
    }

    private var hit: NSPredicate { NSPredicate(format: "identifier == 'site-search-hit'") }

    /// Types `first`, shoots, then `second` (many hits), shoots.
    private func shoot(_ app: XCUIApplication, _ name: String, field: XCUIElement) {
        field.typeText("zwei")
        XCTAssertTrue(waitFor(15) { app.descendants(matching: .any).matching(self.hit).count == 2 }, "not two hits")
        sleep(1)
        attach(app, "\(name)-two")
        for _ in 0..<4 { field.typeText(XCUIKeyboardKey.delete.rawValue) }
        field.typeText("akku")
        XCTAssertTrue(waitFor(15) { app.descendants(matching: .any).matching(self.hit).count > 2 }, "not many hits")
        sleep(1)
        attach(app, "\(name)-many")
    }

    func testGlass() throws {
        for appearance in ["light", "dark"] {
            let app = launch(style: "glass", appearance: appearance)
            XCTAssertTrue(app.buttons["blog.search"].waitForExistence(timeout: 60))
            app.buttons["blog.search"].tap()
            let field = app.textFields["site-search.field"]
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            sleep(1)
            shoot(app, "style1-glass-\(appearance)", field: field)
        }
    }

    func testNavigationBar() throws {
        let app = launch(style: "nav")
        XCTAssertTrue(app.buttons["blog.search"].waitForExistence(timeout: 60))
        attach(app, "style2-nav-closed")
        app.buttons["blog.search"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        shoot(app, "style2-nav-light", field: field)
    }

    func testSearchTab() throws {
        let app = launch(style: "tab")
        let tab = app.tabBars.buttons.matching(NSPredicate(format: "label IN {'Suchen', 'Suche', 'Search'}")).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 60), "no search tab: \(app.tabBars.buttons.allElementsBoundByIndex.map(\.label))")
        attach(app, "style3-tab-closed")
        tab.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        sleep(1)
        attach(app, "style3-tab-empty")
        shoot(app, "style3-tab-light", field: field)
    }

    private func waitFor(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
