import XCTest

/// The tab a signed-in launch opens on (ios#541): #one on the iPhone, the Mediathek in the
/// iPad's wide layout, and from then on the tab the reader chose last. Every other UI test starts
/// where its start switch says and never on a kept tab; this one turns keeping on
/// (IPHONEBLOG_REMEMBER_TAB). Runs on both: `DEVICE=<iPad udid> scripts/build.sh ui
/// UI_ONLY=StartTabUITests` for the iPad.
final class StartTabUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
    }

    func testRelaunchOpensTheLastTab() throws {
        // A first launch: no tab kept yet ("fresh" forgets what an earlier run kept).
        var app = TestApp.launch(["IPHONEBLOG_REMEMBER_TAB": "fresh"], fresh: true)
        let first = isPad ? "Mediathek" : "one"
        XCTAssertTrue(tab("Für dich", in: app).waitForExistence(timeout: 120), "no member tabs")
        XCTAssertTrue(waitUntilSelected(first, in: app), "a first launch did not open \(first): \(selected(app))")
        attach(app, "start-first-launch")

        tab("Für dich", in: app).tap()
        XCTAssertTrue(waitUntilSelected("Für dich", in: app), "Für dich did not open")
        app.terminate()

        // The next launch opens Für dich again, not the default.
        app = TestApp.launch(["IPHONEBLOG_REMEMBER_TAB": "1"])
        XCTAssertTrue(tab("Für dich", in: app).waitForExistence(timeout: 120), "no member tabs after the relaunch")
        XCTAssertTrue(waitUntilSelected("Für dich", in: app), "the relaunch did not open the last tab: \(selected(app))")
        // It stays there once the session has settled (the sync, the iPad's layout).
        assertStays(for: 5, "the relaunch left the last tab: \(selected(app))") { self.tab("Für dich", in: app).isSelected }
        attach(app, "start-relaunch")
        // The next test starts without this one's kept tab and its switch.
        SharedApp.drop()
    }

    /// iPad: the room tapped in the Foyer's sidebar is the one a restart opens (ios#592). The room
    /// open at the start is not the one tapped, so an earlier last room cannot pass for it.
    func testRelaunchOpensTheRoomTappedInTheFoyer() throws {
        try XCTSkipUnless(isPad, "the Foyer is the iPad's")
        var app = TestApp.launch(["IPHONEBLOG_START_TAB": "foyer"], fresh: true)
        XCTAssertTrue(rooms(in: app).firstMatch.waitForExistence(timeout: 120), "no rooms in the Foyer")
        sleep(3) // the room list settles
        let other = try XCTUnwrap(rooms(in: app).allElementsBoundByIndex.first { !$0.isSelected }, "only one room in the Foyer")
        let name = other.identifier
        other.tap()
        XCTAssertTrue(waitUntilOpen(name, in: app), "\(name) did not open")
        app.terminate()

        app = TestApp.launch(["IPHONEBLOG_START_TAB": "foyer"])
        XCTAssertTrue(app.buttons[name].firstMatch.waitForExistence(timeout: 120), "no \(name) after the restart")
        let reopened = waitUntilOpen(name, in: app)
        attach(app, "foyer-relaunch")
        XCTAssertTrue(reopened, "the restart opened \(openRoom(in: app)), not \(name)")
        assertStays(for: 5, "the Foyer left \(name)") { app.buttons[name].firstMatch.isSelected }
    }

    /// iPad: the last room is not in the room list kept from the launch before; the Foyer opens it
    /// when the server's list brings it (ios#592).
    func testTheFoyerOpensALastRoomTheKeptListLacks() throws {
        try XCTSkipUnless(isPad, "the Foyer is the iPad's")
        var app = TestApp.launch(["IPHONEBLOG_START_TAB": "foyer"], fresh: true)
        XCTAssertTrue(rooms(in: app).firstMatch.waitForExistence(timeout: 120), "no rooms in the Foyer")
        sleep(5) // the list is kept for the next launch
        app.terminate()

        let me = try TestServer.signIn(1)
        addTeardownBlock { me.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom("Spätraum \(stamp)")
        // First in the list: a row below the visible part is no element for the test, and other
        // tests leave rooms at the end.
        try me.addChild(room, toSpace: space, order: "0\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }

        app = TestApp.launch(["IPHONEBLOG_START_TAB": "foyer", "IPHONEBLOG_START_ROOM": room])
        let name = "foyer.room.Spätraum \(stamp)"
        XCTAssertTrue(app.buttons[name].firstMatch.waitForExistence(timeout: 120), "the new room is not in the Foyer")
        let opened = waitUntilOpen(name, in: app)
        attach(app, "foyer-late-room")
        XCTAssertTrue(opened, "the Foyer stayed on \(openRoom(in: app))")
    }

    private func rooms(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'foyer.room.'"))
    }

    private func openRoom(in app: XCUIApplication) -> String {
        rooms(in: app).allElementsBoundByIndex.first(where: \.isSelected)?.identifier ?? "no room"
    }

    private func waitUntilOpen(_ room: String, in app: XCUIApplication, timeout: TimeInterval = 15) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if app.buttons[room].firstMatch.isSelected { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < end
        return false
    }

    /// The tab bar's tab whose label starts with `name`: at the bottom on the iPhone, at the top
    /// on the iPad, where the wide tabs carry a space for their badge (MainView.roomForBadge).
    private func tab(_ name: String, in app: XCUIApplication) -> XCUIElement {
        let matches = (isPad ? app.buttons : app.tabBars.buttons).matching(NSPredicate(format: "label BEGINSWITH %@", name))
        guard isPad else { return matches.firstMatch }
        return matches.allElementsBoundByIndex.first { $0.frame.minY < 100 && $0.isHittable } ?? matches.firstMatch
    }

    private func waitUntilSelected(_ name: String, in app: XCUIApplication, timeout: TimeInterval = 15) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if tab(name, in: app).isSelected { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < end
        return false
    }

    private func selected(_ app: XCUIApplication) -> String {
        let bar = isPad ? app.buttons.allElementsBoundByIndex.filter { $0.frame.minY < 100 } : app.tabBars.buttons.allElementsBoundByIndex
        return bar.filter(\.isSelected).map(\.label).joined(separator: ", ")
    }
}
