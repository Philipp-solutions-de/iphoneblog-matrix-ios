import XCTest

/// The iPad's Mediathek (design B, Thorsten 2026-12-06): #one's start screen in a regular-width
/// window, in landscape and portrait, light and dark; the iPhone hub in a compact window; the mini
/// player as a card in the bottom trailing corner; and the wide layout's Threads and Für dich
/// beside it (#381, #385). Runs on an iPad simulator only
/// (`DEVICE=<iPad udid> scripts/build.sh ui UI_ONLY=MediathekUITests`); on an iPhone it skips.
/// Episodes from the bundled fixture with a Kalenderwoche in front.
final class MediathekUITests: XCTestCase {
    private let started = "gw-213-kurzbefehle"

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("the Mediathek is the iPad's") }
        TestServer.startWithAllRead()
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testLandscapeShowsHeroAndShelves() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        for name in ["light", "dark"] {
            let app = try launch(["IPHONEBLOG_APPEARANCE": name])
            try checkMediathek(app)
            save(app, "mediathek-landscape-\(name)")
        }
    }

    /// The Foyer lists the same #one rooms, in the same order, as the hub's tiles in a compact
    /// window: one rule for both (#390).
    func testTheFoyerListsTheHubsRooms() throws {
        XCUIDevice.shared.orientation = .portrait
        let compact = try launch(["IPHONEBLOG_FORCE_COMPACT_WIDTH": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1"])
        let tiles = compact.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'one.room.'"))
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 120), "no room tiles on the hub")
        sleep(2) // the room list settles (names, order from the space)
        let hub = tiles.allElementsBoundByIndex.map { String($0.identifier.dropFirst("one.room.".count)) }
        save(compact, "hub-rooms")

        let app = try launch([:])
        try openTab("Foyer", in: app)
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'foyer.room.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 120), "no rooms in the Foyer")
        sleep(2)
        // A row's button and its label can both carry the identifier: one name per room.
        var foyer: [String] = []
        for row in rows.allElementsBoundByIndex {
            let name = String(row.identifier.dropFirst("foyer.room.".count))
            if foyer.last != name { foyer.append(name) }
        }
        save(app, "foyer-rooms")
        XCTAssertFalse(hub.isEmpty)
        XCTAssertEqual(foyer, hub, "the Foyer lists other rooms than the hub")
    }

    /// "Abspielen" opens the episode and plays it; back on the Mediathek the mini player is a card
    /// in the bottom trailing corner, not a bar across the width.
    func testHeroPlaysAndMiniPlayerSitsInTheCorner() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = try launch(["IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1"])
        XCTAssertTrue(app.buttons["mediathek.hero.play"].firstMatch.waitForExistence(timeout: 120), "no hero")
        heroPlay(app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["episode.title"].waitForExistence(timeout: 20), "the episode did not open")
        closeEpisode(app)
        let mini = app.descendants(matching: .any)["miniplayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 20), "no mini player after leaving the episode")
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(mini.frame.width, 401, "the mini player spans the width: \(mini.frame)")
        XCTAssertGreaterThan(mini.frame.minX, window.midX, "the mini player is not on the trailing side: \(mini.frame)")
        XCTAssertGreaterThan(mini.frame.maxY, window.maxY - 120, "the mini player is not at the foot: \(mini.frame)")
        sleep(1) // the card slides in
        save(app, "mediathek-miniplayer")
    }

    /// The notifications card on a member's first visit (#439): at the top of the Mediathek, in
    /// its scrolling page above the carousel, a card's width in portrait and landscape; "Erlauben"
    /// asks iOS. Before, the wide layout had no hub and never asked for push permission.
    /// A run's simulator is a fresh clone (scripts/build.sh), so iOS has not been asked yet.
    func testNotificationsCardAsksForPushPermission() throws {
        XCUIDevice.shared.orientation = .portrait
        // "-pushPrimerShown NO" resets the card's flag for this launch; "0" lets iOS's question
        // through (the other tests keep it off with "1").
        let app = try launch(["IPHONEBLOG_NO_PUSH_PROMPT": "0"], arguments: ["-pushPrimerShown", "NO"], fresh: true)
        let any = app.descendants(matching: .any)
        let allow = app.buttons["pushPrimer.allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 120), "no notifications card on the iPad's Mediathek")
        XCTAssertTrue(any["one.mediathek"].exists, "the card is not on the Mediathek")
        XCTAssertTrue(app.scrollViews["one.mediathek"].buttons["pushPrimer.allow"].exists,
                      "the card is not in the Mediathek's scrolling page")
        XCTAssertTrue(any["mediathek.carousel"].waitForExistence(timeout: 30), "no carousel under the card")
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            sleep(1) // the rotation settles
            let card = any["pushPrimer"].frame, carousel = any["mediathek.carousel"].frame
            let window = app.windows.firstMatch.frame
            XCTAssertTrue(allow.isHittable, "\"Erlauben\" is covered in \(orientation.rawValue)")
            XCTAssertLessThanOrEqual(card.maxY, carousel.minY + 1, "the card is not above the carousel: card \(card), carousel \(carousel)")
            // PushPrimerCard.wideWidth, 600 pt with its margins: a card, not a band across the iPad.
            XCTAssertLessThanOrEqual(card.width, 600, "the card is a band across the iPad: \(card) in \(window)")
            XCTAssertLessThan(card.width, window.width - 200, "the card is a band across the iPad: \(card) in \(window)")
            save(app, orientation == .portrait ? "push-card-portrait" : "push-card-landscape")
        }
        allow.tap()
        // iOS's own question, from SpringBoard.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deny = springboard.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Nicht erlauben", "Don’t Allow", "Don't Allow"])).firstMatch
        XCTAssertTrue(deny.waitForExistence(timeout: 15), "\"Erlauben\" did not ask iOS for push permission")
        save(springboard, "push-card-ios-question")
        deny.tap()
        XCTAssertTrue(allow.waitForNonExistence(timeout: 5), "the card is still there after \"Erlauben\"")
    }

    /// 44 points to tap, and off the card's edge, where the round button once sat under the
    /// profile picture (Thorsten, 2026-12-10). The card ends 16 points before the window.
    private func checkMenuIsClearOfTheEdge(_ menu: XCUIElement, in app: XCUIApplication) {
        XCTAssertGreaterThanOrEqual(min(menu.frame.width, menu.frame.height), 43.5, "the menu's tap area is \(menu.frame)")
        XCTAssertLessThanOrEqual(menu.frame.maxX, app.windows.firstMatch.frame.maxX - 16 - 10, "the menu sits on the card's edge: \(menu.frame)")
    }

    /// A thread opened from the Foyer's room keeps its bar inside the card, in portrait (pushed,
    /// with a back button) and in landscape (a column with a close button): neither is cut off
    /// at the card's top edge (#423).
    func testAThreadInTheFoyerKeepsItsBarInTheCard() throws {
        _ = try makeThread()
        for (name, orientation) in [("portrait", UIDeviceOrientation.portrait), ("landscape", .landscapeLeft)] {
            XCUIDevice.shared.orientation = orientation
            let app = try launch([:])
            try openTab("Foyer", in: app)
            // Any element: with a mention's "@" in the row, its button does not carry the identifier.
            let room = app.descendants(matching: .any).matching(identifier: "foyer.room.Allgemein").firstMatch
            XCTAssertTrue(room.waitForExistence(timeout: 120), "no room in the Foyer")
            room.tap()
            let summaries = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2 Antworten"))
            XCTAssertTrue(summaries.firstMatch.waitForExistence(timeout: 60), "no thread summary")
            try XCTUnwrap(summaries.allElementsBoundByIndex.last { $0.isHittable }, "no thread summary on screen").tap()
            let back = app.buttons["thread.back"], close = app.buttons["Thread schließen"]
            XCTAssertTrue(back.waitForExistence(timeout: 30) || close.exists, "the thread did not open")
            sleep(1)
            save(app, "foyer-thread-\(name)")
            let button = close.exists ? close : back
            // The list's title stands 22 points below its card's top, which the detail's shares.
            // Read now, with the button: iPadOS moves the cards while the app settles.
            let cardTop = app.staticTexts["Foyer"].firstMatch.frame.minY - 22
            XCTAssertGreaterThanOrEqual(button.frame.minY, cardTop + 4,
                                        "\(name): the bar's button is cut off: \(button.frame), card top \(cardTop)")
            // The thread menu in the same line, right of the title and clear of the card's edge (hub#165).
            let menu = app.buttons["thread.menu"], title = app.descendants(matching: .any)["thread.header"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 20) && menu.isHittable, "\(name): no thread menu in the card")
            XCTAssertEqual(menu.frame.midY, button.frame.midY, accuracy: 2, "\(name): the menu is not in the header's line")
            XCTAssertLessThanOrEqual(title.frame.maxX, menu.frame.minX, "\(name): the title runs under the menu")
            checkMenuIsClearOfTheEdge(menu, in: app)
            app.terminate()
        }
    }

    /// Für dich's "Alle gelesen" stands beside the list's title in both orientations, since the
    /// wide layout's list has no navigation bar to hold it (#381); a tap reads everything.
    func testFuerDichAlleGelesenIsReachable() throws {
        let stamp = try makeThread()
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            let app = try launch([:])
            try openTab("Für dich", in: app)
            let row = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@", "Karte Antwort \(stamp)")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 60), "the new thread is not in Für dich")
            let button = app.buttons["foryou.markAllRead"]
            XCTAssertTrue(button.waitForExistence(timeout: 20), "no Alle gelesen on the iPad's Für dich (\(orientation.rawValue))")
            XCTAssertTrue(button.isHittable, "Alle gelesen is covered: \(button.frame)")
            // Beside the list's title, not over the detail on the right.
            XCTAssertLessThan(button.frame.maxX, app.windows.firstMatch.frame.midX, "Alle gelesen is not beside the list: \(button.frame)")
            sleep(1)
            save(app, "foryou-alle-gelesen-\(orientation == .portrait ? "portrait" : "landscape")")
        }
        let app = XCUIApplication(), button = app.buttons["foryou.markAllRead"]
        // After the turn to portrait the list settles first.
        XCTAssertTrue(button.waitUntilHittable(timeout: 10), "Alle gelesen cannot take a tap: \(button.frame)")
        button.tap()
        // The list reads "Alles gelesen". Not the button's going: it also counts the #one room
        // whose newest line is the thread's root, which the list does not show and whose receipt
        // now and then lags (a read-state matter, not the iPad's).
        XCTAssertTrue(app.staticTexts["Alles gelesen"].firstMatch.waitForExistence(timeout: 30), "Alle gelesen left something unread in the list")
        save(app, "foryou-alle-gelesen-done")
    }

    /// The mini player's corner card takes room only from what stands under it (#385): the
    /// Foyer's composer ends just above the card, and the room list beside it keeps its height.
    func testMiniPlayerTakesRoomOnlyWhereItStands() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try launch(["IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1"])
        try openTab("Foyer", in: app)
        let send = app.buttons["room-send_button"]
        XCTAssertTrue(send.waitForExistence(timeout: 120), "no room in the Foyer")
        let rooms = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'foyer.room.'"))
        XCTAssertTrue(rooms.firstMatch.waitForExistence(timeout: 30), "no rooms in the Foyer")
        let composerBefore = send.frame
        save(app, "foyer-without-miniplayer")

        try openTab("Mediathek", in: app)
        XCTAssertTrue(app.buttons["mediathek.hero.play"].firstMatch.waitForExistence(timeout: 120), "no hero")
        heroPlay(app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["episode.title"].waitForExistence(timeout: 20), "the episode did not open")
        closeEpisode(app)
        let mini = app.descendants(matching: .any)["miniplayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 20), "no mini player after leaving the episode")
        try openTab("Foyer", in: app)
        XCTAssertTrue(send.waitForExistence(timeout: 30), "no room in the Foyer")
        sleep(1) // the card slides in
        save(app, "foyer-with-miniplayer")
        let card = mini.frame, composer = send.frame
        XCTAssertLessThanOrEqual(composer.maxY, card.minY, "the card covers the composer: card \(card), send button \(composer)")
        // The send button sits inside the composer's padding: 60 pt still catches a room taken twice.
        XCTAssertGreaterThan(composer.maxY, card.minY - 60, "the composer is lifted further than the card needs: card \(card), send button \(composer)")
        XCTAssertLessThan(composer.maxY, composerBefore.maxY, "the composer did not move for the card")
        // The room list beside the card keeps its foot: no room across the whole width (#385).
        let list = try XCTUnwrap(column(holding: rooms.firstMatch, in: app), "no scrolling list around the rooms")
        XCTAssertGreaterThan(list.frame.maxY, card.minY, "the list beside the card ends above it: list \(list.frame), card \(card)")
    }

    /// The scrolling list a cell is in: the column's own length, not the cell's.
    private func column(holding cell: XCUIElement, in app: XCUIApplication) -> XCUIElement? {
        let point = CGPoint(x: cell.frame.midX, y: cell.frame.midY)
        let kinds: [XCUIElement.ElementType] = [.collectionView, .table, .scrollView]
        return kinds.lazy.flatMap { app.descendants(matching: $0).allElementsBoundByIndex }
            .filter { $0.frame.contains(point) }
            .min { $0.frame.width < $1.frame.width }
    }

    private func checkMediathek(_ app: XCUIApplication) throws {
        let any = app.descendants(matching: .any)
        XCTAssertTrue(any["one.mediathek"].waitForExistence(timeout: 120), "no Mediathek on a full-screen iPad")
        XCTAssertFalse(any["one.coverflow"].exists, "the iPhone cover flow on a full-screen iPad")
        XCTAssertTrue(any["mediathek.hero"].waitForExistence(timeout: 30), "no hero")
        XCTAssertTrue(heroPlay(app).label.contains("Abspielen"), heroPlay(app).label)
        XCTAssertTrue(app.staticTexts["NEU · KALENDERWOCHEN"].exists, "the hero is not the newest episode, a Kalenderwoche")
        XCTAssertTrue(any["mediathek.continue"].exists, "no Weiterschauen with a started episode")
        XCTAssertTrue(app.buttons.matching(identifier: "mediathek.continue.episode").firstMatch.label.contains("Weiter ab 6:12"),
                      app.buttons.matching(identifier: "mediathek.continue.episode").firstMatch.label)
        XCTAssertTrue(any["mediathek.videos"].exists, "no Videos shelf")
        XCTAssertTrue(any["mediathek.weeks"].exists, "no Kalenderwochen shelf")
    }

    /// The iPad's episode page doesn't follow a swipe down from the video: its chevron closes it.
    private func closeEpisode(_ app: XCUIApplication) {
        app.buttons["episode.close"].firstMatch.tap()
        _ = app.descendants(matching: .any)["episode.title"].waitForNonExistence(timeout: 10)
    }

    /// The hero is a carousel with a play button on every page: the one on screen.
    private func heroPlay(_ app: XCUIApplication) -> XCUIElement {
        let all = app.buttons.matching(identifier: "mediathek.hero.play")
        return all.allElementsBoundByIndex.first { $0.isHittable } ?? all.firstMatch
    }

    /// The wide layout's tab, in the floating bar at the top. iPadOS 26 shows it as plain buttons,
    /// not a TabBar, and a tab with room for a badge has a space after its name ("Foyer ").
    private func openTab(_ name: String, in app: XCUIApplication) throws {
        XCTAssertTrue(app.buttons.matching(Self.tabNamed(name)).firstMatch.waitForExistence(timeout: 120), "no tab \(name)")
        try XCTUnwrap(tab(name, in: app), "no tab \(name) in the bar").tap()
    }

    private func tab(_ name: String, in app: XCUIApplication) -> XCUIElement? {
        app.buttons.matching(Self.tabNamed(name)).allElementsBoundByIndex.first { $0.frame.minY < 100 && $0.isHittable }
    }

    private static func tabNamed(_ name: String) -> NSPredicate { NSPredicate(format: "label BEGINSWITH %@", name) }

    /// A thread of another member's with a reply of hers and one of the tester's, so it is in
    /// Threads and, with her last reply, new in Für dich. Returns the stamp in its texts.
    private func makeThread() throws -> Int {
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let anna = try TestServer.signIn(2), me = try TestServer.signIn(1)
        defer { anna.signOut(); me.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try anna.send("Karte Wurzel \(stamp)", in: room)
        try me.send("Karte dabei \(stamp)", in: room, thread: root)
        // The reply names the tester: Für dich lists notifications only (ios#413).
        try anna.send("Karte Antwort \(stamp)", in: room, mention: me.userID, thread: root)
        return stamp
    }

    /// Every test but the card's own launches with the card already seen (`-pushPrimerShown YES`),
    /// so the hero stands at the top as in the screenshots before #439.
    private func launch(_ extra: [String: String], arguments: [String] = ["-pushPrimerShown", "YES"],
                        fresh: Bool = false) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], !server.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let app = TestApp.launch([
            // No start tab: a member's wide window opens on the Mediathek by itself (Router.wide).
            "IPHONEBLOG_EPISODES_FIXTURE": "1", "IPHONEBLOG_EPISODES_PODCAST": "1",
            "IPHONEBLOG_PLAYBACK_RESET": "1", "IPHONEBLOG_PLAYBACK_SEED": "\(started)=372/1532",
        ].merging(extra) { _, new in new }, arguments: TestApp.german + arguments, fresh: fresh)
        return app
    }

    private func save(_ app: XCUIApplication, _ name: String) {
        // The screen, not the app: a landscape app.screenshot() comes out cropped.
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
