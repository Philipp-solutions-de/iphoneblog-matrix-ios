import XCTest

/// "Nur dieser Raum" (hub#53): the search opened from a room offers to search that room only. It
/// sends `room=<id>` to the search API (scripts/blog-fixture-server.py records it), against the
/// test homeserver's member and its #Allgemein.
final class SearchUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(room: String) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_ROOM": room,
            "IPHONEBLOG_SEARCH_URL": "\(fixture)/_iphoneblog/v1/search",
            "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1",
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    func testFromARoomTheSwitchNarrowsTheSearchToIt() throws {
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"], "no channel room")
        let app = try launch(room: room)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")

        // From the room: the switch is there, off, and the search covers every room.
        search(app, "akku")
        let only = app.switches["site-search.only-room"]
        XCTAssertTrue(only.waitForExistence(timeout: 10), "no switch in the search opened from a room")
        XCTAssertEqual(only.value as? String, "0", "the switch starts on")
        XCTAssertTrue(waitFor(15) { self.lastSearch()?["q"] as? String == "akku" }, "no search for akku")
        XCTAssertEqual(lastSearch()?["rooms"] as? [String], [], "room= without the switch")
        attach(app, "room-search-off")

        // On: room= carries the room, and only its messages come back.
        // The switch itself, at the row's end: a tap on the row's text does not flip it.
        only.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(waitFor(15) { (self.lastSearch()?["rooms"] as? [String]) == [room] },
                      "the switch did not send room=: \(String(describing: lastSearch()))")
        let hit = hits(app).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 15), "no hits in the room")
        attach(app, "room-search-on")

        // From another tab the switch is gone and the search covers every room again.
        // The open search folds the bar into the field (iOS 26): close it, then the tabs are back.
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Schließen', 'Close'}")).firstMatch
        if close.exists { close.tap() }
        let blog = app.tabBars.buttons.matching(NSPredicate(format: "label == 'Blog'")).firstMatch
        XCTAssertTrue(blog.waitForExistence(timeout: 10), "no Blog tab after closing the search")
        blog.tap()
        let searches = (try? calls()["search"] as? [[String: Any]])?.count ?? 0
        search(app, "akkus")
        XCTAssertTrue(waitFor(15) { ((try? self.calls()["search"] as? [[String: Any]])?.count ?? 0) > searches }, "no new search")
        XCTAssertTrue(waitFor(15) { self.lastSearch()?["q"] as? String == "akkus" }, "no search for akkus")
        XCTAssertEqual(lastSearch()?["rooms"] as? [String], [], "room= after opening from the Blog tab")
        XCTAssertFalse(app.switches["site-search.only-room"].exists, "the switch outside a room")
        attach(app, "room-search-from-blog")
    }

    // MARK: Helpers

    private func searchTab(_ app: XCUIApplication) -> XCUIElement {
        app.tabBars.buttons.matching(NSPredicate(format: "label IN {'Suchen', 'Suche', 'Search'}")).firstMatch
    }

    private func search(_ app: XCUIApplication, _ text: String) {
        let tab = searchTab(app)
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no search tab: \(app.tabBars.buttons.allElementsBoundByIndex.map(\.label))")
        tab.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no search field")
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        if let old = field.value as? String, !old.isEmpty, old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }

    private func hits(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'site-search-hit'"))
    }

    private func calls() throws -> [String: Any] {
        let data = try Data(contentsOf: try XCTUnwrap(URL(string: "\(fixture)/calls")))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func lastSearch() -> [String: Any]? {
        (try? calls()["search"] as? [[String: Any]])?.last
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
