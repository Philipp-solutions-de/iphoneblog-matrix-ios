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

    func testPortraitShowsHeroAndShelves() throws {
        XCUIDevice.shared.orientation = .portrait
        for name in ["light", "dark"] {
            let app = try launch(["IPHONEBLOG_APPEARANCE": name])
            try checkMediathek(app)
            save(app, "mediathek-portrait-\(name)")
        }
    }

    /// The Videos shelf shows what the server says is played now, in its order (#341), and it
    /// never stands empty while that answer is still out.
    func testVideosShelfFollowsTheTrendingOrder() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        var app = try launch(["IPHONEBLOG_EPISODES_TRENDING": "reverse"])
        let any = app.descendants(matching: .any)
        XCTAssertTrue(any["mediathek.videos"].waitForExistence(timeout: 120), "no Videos shelf")
        let first = app.buttons.matching(identifier: "mediathek.videos.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), "no card on the Videos shelf")
        let deadline = Date().addingTimeInterval(15)
        while !first.label.contains("Live vom Apple-Event"), Date() < deadline { usleep(300_000) }
        XCTAssertTrue(first.label.contains("Live vom Apple-Event"), "the shelf does not start with the server's first: \(first.label)")
        save(app, "mediathek-videos-trending")

        app = try launch(["IPHONEBLOG_EPISODES_TRENDING": "hang"])
        let cards = app.buttons.matching(identifier: "mediathek.videos.episode")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 120), "the shelf stands empty while the trending answer is out")
        XCTAssertTrue(cards.firstMatch.label.contains("Fokus-Modi"), "not the newest video first: \(cards.firstMatch.label)")
    }

    /// A compact window (Split View's third, a narrow Stage Manager window) gets the iPhone hub
    /// with the cover flow, not squeezed shelves.
    func testCompactWindowKeepsTheIPhoneHub() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        // #one's hub: a compact window has "one", not the Mediathek tab.
        let app = try launch(["IPHONEBLOG_FORCE_COMPACT_WIDTH": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1"])
        XCTAssertTrue(app.descendants(matching: .any)["one.coverflow"].waitForExistence(timeout: 120), "no cover flow in a compact window")
        XCTAssertFalse(app.descendants(matching: .any)["one.mediathek"].exists, "the Mediathek in a compact window")
        save(app, "mediathek-compact")
    }

    /// A Foyer row's swipe to the left offers the room's other steps (ChatSteps); the row says when
    /// it is not on Normal, and "Rückgängig" takes muting back.
    func testTheFoyerRowsSwipeSetsTheRoomsStep() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = try launch(["IPHONEBLOG_APPEARANCE": env["IPHONEBLOG_APPEARANCE"] ?? ""])
        try openTab("Foyer", in: app)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'foyer.room.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 120), "no rooms in the Foyer")
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -160, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.2)
        let mute = app.buttons["Stumm"].firstMatch
        XCTAssertTrue(mute.waitForExistence(timeout: 5), "the swipe shows no Stumm")
        XCTAssertTrue(app.buttons["Folgen"].firstMatch.exists, "the swipe shows no Folgen")
        save(app, "foyer-swipe")
        mute.tap()
        let muted = NSPredicate(format: "label CONTAINS 'Stumm'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: muted, object: row)], timeout: 15), .completed, "the row does not say Stumm")
        save(app, "foyer-muted")
        let undo = app.buttons["step.notice.undo"]
        XCTAssertTrue(undo.exists, "no Rückgängig")
        undo.tap()
        let normal = NSPredicate(format: "NOT label CONTAINS 'Stumm'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: normal, object: row)], timeout: 15), .completed, "Rückgängig left the room muted")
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

    /// The video page's comments sheet stops under the video, in portrait and landscape
    /// (ios#454; the iPhone's in OneHubUITests).
    func testCommentsSheetLeavesTheVideoClear() throws {
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let app = try launch(["IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1"])
            // A video from the Videos shelf: the hero may be the podcast, whose page has no video.
            let video = app.buttons.matching(identifier: "mediathek.videos.episode").firstMatch
            XCTAssertTrue(video.waitForExistence(timeout: 120), "no Videos shelf")
            video.tap()
            XCTAssertTrue(app.descendants(matching: .any)["episode.title"].waitForExistence(timeout: 20), "the episode did not open")
            app.checkCommentsSheetClearsTheVideo(shot: "episode-comments-sheet-\(orientation == .portrait ? "portrait" : "landscape")")
            app.swipeDownTheVideo()
        }
    }

    /// A started Kalenderwoche in front: its square card's "Weiter ab" and "Zur Folge" stand side
    /// by side inside the card, in portrait and landscape, the label never broken inside its
    /// capsule (ios#448: an iPad mini's portrait card is about 310 pt wide).
    func testHeroButtonsFitAStartedKalenderwoche() throws {
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let app = try launch(["IPHONEBLOG_PLAYBACK_SEED": "\(started)=372/1532;podcast-91400=1872/2710"])
            XCTAssertTrue(app.descendants(matching: .any)["mediathek.hero"].firstMatch.waitForExistence(timeout: 120), "no hero")
            let play = heroPlay(app), open = heroOpen(app)
            XCTAssertEqual(play.label, "Weiter ab 31:12")
            XCTAssertTrue(open.exists && open.isHittable, "no Zur Folge beside it")
            XCTAssertEqual(open.label, "Zur Folge")
            let card = try XCTUnwrap(app.descendants(matching: .any).matching(identifier: "mediathek.hero").allElementsBoundByIndex
                .first { $0.frame.contains(CGPoint(x: play.frame.midX, y: play.frame.midY)) }, "the button is on no card").frame
            XCTAssertGreaterThanOrEqual(play.frame.minX, card.minX, "play: \(play.frame), card \(card)")
            XCTAssertLessThanOrEqual(open.frame.maxX, card.maxX, "Zur Folge leaves the card: \(open.frame), card \(card)")
            XCTAssertLessThan(abs(play.frame.midY - open.frame.midY), 2, "not on one row: \(play.frame), \(open.frame)")
            // One line is 44 pt high and as wide as its words (about 185 pt); the deliberate two
            // lines about 56 pt high. Broken inside its capsule, the label kept the 44 pt and the
            // capsule was squeezed to about 140 pt ("Weiter ab" over "31:12", ios#448).
            XCTAssertLessThanOrEqual(play.frame.height, 64, "play: \(play.frame)")
            if play.frame.height < 50 {
                XCTAssertGreaterThanOrEqual(play.frame.width, 170, "the label is broken inside its capsule: \(play.frame)")
            }
            save(app, "mediathek-hero-started-\(orientation == .portrait ? "portrait" : "landscape")")
        }
    }

    /// The list beside its item takes about 40 % of the row on an iPad mini in portrait, the
    /// reporter's 40 to 60; on a wider iPad its own width as before (ios#424). Threads and Foyer.
    func testSidebarShareInPortrait() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = try launch([:])
        for (tab, own) in [("Threads", 380.0), ("Foyer", 240.0)] {
            try openTab(tab, in: app)
            let list = app.descendants(matching: .any).matching(identifier: "wide.list").firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 60), "no list in \(tab)")
            sleep(1)
            let window = app.windows.firstMatch.frame.width
            let row = window - 3 * 16
            if window < 800 {
                XCTAssertEqual(list.frame.width / row, 0.4, accuracy: 0.02, "\(tab): list \(list.frame.width) of \(row)")
            } else {
                XCTAssertEqual(list.frame.width, own, accuracy: 1, "\(tab) moved on a \(window) pt window")
            }
            save(app, "sidebar-portrait-\(tab.lowercased())")
        }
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

    /// Threads: the switch between cards and two-line rows stands beside the list's title, since
    /// the wide layout's list has no navigation bar to hold it (#381).
    func testThreadsDensitySwitchIsReachable() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = try launch([:])
        try openTab("Threads", in: app)
        let density = app.buttons["threads.density"]
        XCTAssertTrue(density.waitForExistence(timeout: 10) && density.isHittable, "no density switch on the iPad's Threads")
        let before = density.label
        density.tap()
        let changed = NSPredicate(format: "label != %@", before)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: changed, evaluatedWith: density)], timeout: 10), .completed,
                       "the switch did not switch: \(density.label)")
        save(app, "threads-density")
        density.tap() // as it was, for the next run
    }

    /// A thread opened from the Threads list has a way to its room on its card (the card keeps no
    /// header, Thorsten 2026-12-10): a tap opens the room at the thread's start (#381).
    func testAThreadFromTheThreadsListLeadsToItsRoom() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let stamp = try makeThread()
        let app = try launch([:])
        try openTab("Threads", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Karte Wurzel \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not listed")
        row.tap()
        try checkRoomLinkOpensTheRoom(app, shot: "threads-thread-room")
    }

    /// An open thread on the iPad has its menu in the card (hub#165): "Mitteilungen für diesen
    /// Thread" goes on and off again there, not only by a long press in the list.
    func testTheOpenThreadsMenuSwitchesItsNotifications() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try me.send("Karte Menü \(stamp)", in: room)
        try me.send("Antwort \(stamp)", in: room, thread: root)
        let ruleID = "de.iphoneblog.thread.\(room).\(root)"
        let app = try launch(["IPHONEBLOG_APPEARANCE": env["IPHONEBLOG_APPEARANCE"] ?? ""])
        try openTab("Threads", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Karte Menü \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not listed")
        row.tap()
        let menu = app.buttons["thread.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 60), "no thread menu on the thread's card")
        // Its place is kept while the thread is checked (ThreadCardMenu): no menu to tap until then.
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true AND isHittable == true"), object: menu)],
                                      timeout: 60), .completed, "the thread menu cannot be tapped")
        XCTAssertEqual(menu.label, "Thread-Menü")
        checkMenuIsClearOfTheEdge(menu, in: app)
        save(app, "threads-thread-menu")
        for on in [true, false] {
            menu.tap()
            let choice = app.buttons[on ? "Folgen" : "Normal"].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 10), "no steps in the menu")
            XCTAssertFalse(choice.isSelected, "\(choice.label) is already chosen")
            save(app, "thread-menu-\(on ? "off" : "on")")
            choice.tap()
            // A failed request proves neither: it is asked again.
            let rule = NSPredicate { _, _ in (try? me.pushRules("underride")).map { ($0[ruleID] != nil) == on } ?? false }
            XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: rule, evaluatedWith: nil)], timeout: 20), .completed,
                           on ? "Folgen wrote no rule" : "Normal left the rule")
        }
    }

    /// 44 points to tap, and off the card's edge, where the round button once sat under the
    /// profile picture (Thorsten, 2026-12-10). The card ends 16 points before the window.
    private func checkMenuIsClearOfTheEdge(_ menu: XCUIElement, in app: XCUIApplication) {
        XCTAssertGreaterThanOrEqual(min(menu.frame.width, menu.frame.height), 43.5, "the menu's tap area is \(menu.frame)")
        XCTAssertLessThanOrEqual(menu.frame.maxX, app.windows.firstMatch.frame.maxX - 16 - 10, "the menu sits on the card's edge: \(menu.frame)")
    }

    /// The Threads list's long press shows a thread's step, follows a switch on another device, and
    /// changes it itself (hub#197, ChatSteps).
    func testTheLongPressShowsAThreadsNotifications() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let me = try TestServer.signIn(1)
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try me.send("Wohin im Urlaub? \(stamp)", in: room)
        try me.send("Ans Meer", in: room, thread: root)
        addTeardownBlock { try? me.followThread(root, in: room, false); me.signOut() }
        let app = try launch(["IPHONEBLOG_APPEARANCE": env["IPHONEBLOG_APPEARANCE"] ?? ""])
        try openTab("Threads", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Wohin im Urlaub? \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not listed")
        for on in [false, true, false] {
            try me.followThread(root, in: room, on)
            XCTAssertTrue(app.threadStep(followed: on) { row.press(forDuration: 1.0) }, "the long press does not show that another device switched \(on ? "on" : "off")")
            save(app, "threads-list-menu-\(on ? "on" : "off")")
            app.closeMenu()
        }
        for on in [true, false] {
            XCTAssertTrue(app.threadStep(followed: !on) { row.press(forDuration: 1.0) }, "the long press does not show the thread's state")
            app.buttons[on ? "Folgen" : "Normal"].tap()
            let rule = NSPredicate { _, _ in (try? me.pushRules("underride")).map { ($0["de.iphoneblog.thread.\(room).\(root)"] != nil) == on } ?? false }
            XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: rule, evaluatedWith: nil)], timeout: 20), .completed,
                           on ? "the long press wrote no rule" : "the long press left the rule")
        }
    }

    /// On the iPad the Threads list's menu names a thread too, with the same alert as the thread
    /// menu (#392).
    func testTheThreadsListMenuNamesAThreadInTheAlert() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try me.send("Liste benennen \(stamp)", in: room)
        try me.send("Antwort \(stamp)", in: room, thread: root)
        let app = try launch([:])
        try openTab("Threads", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Liste benennen \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not listed")
        sleep(2) // the right to rename is known by now
        row.press(forDuration: 1.0)
        let rename = app.buttons["Thread benennen"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "no Thread benennen in the long press menu")
        rename.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Thread benennen opened no alert")
        XCTAssertTrue(app.alerts["Thread benennen"].exists, "the alert is not titled Thread benennen")
        field.typeText("Listenname \(stamp)")
        save(app, "threads-list-rename-alert")
        app.alerts.buttons["Sichern"].firstMatch.tap()
        let named = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Listenname \(stamp)")).firstMatch
        XCTAssertTrue(named.waitForExistence(timeout: 20), "the list does not show the new name")
        XCTAssertEqual(try me.threadNameEvents(root, in: room).first?.content["name"] as? String, "Listenname \(stamp)")
    }

    /// The same from Für dich (#381).
    func testAThreadFromFuerDichLeadsToItsRoom() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let stamp = try makeThread()
        let app = try launch([:])
        try openTab("Für dich", in: app)
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@", "Karte Antwort \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not in Für dich")
        row.tap()
        try checkRoomLinkOpensTheRoom(app, shot: "foryou-thread-room")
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

    /// A long press on the Für dich tab asks, then reads everything, as on iPhone. The iPad's bar
    /// has other tabs, so the press on the Foyer must not ask (#381).
    func testLongPressOnFuerDichTabReadsEverything() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        _ = try makeThread()
        let app = try launch(["IPHONEBLOG_EXPOSE_BADGES": "1"])
        XCTAssertTrue(app.buttons.matching(Self.tabNamed("Für dich")).firstMatch.waitForExistence(timeout: 120), "no tab Für dich")
        XCTAssertTrue(waitUntil(timeout: 60) { (self.forYouBadge(app) ?? 0) > 0 }, "nothing unread in Für dich to start with")
        let confirm = app.buttons["Alle als gelesen markieren"].firstMatch
        try XCTUnwrap(tab("Foyer", in: app), "no tab Foyer").press(forDuration: 1.0)
        XCTAssertFalse(confirm.waitForExistence(timeout: 3), "a long press on the Foyer asks to read Für dich")
        try XCTUnwrap(tab("Für dich", in: app), "no tab Für dich").press(forDuration: 1.0)
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the long press on Für dich does not ask")
        sleep(1)
        save(app, "foryou-tab-long-press")
        confirm.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { self.forYouBadge(app) == 0 }, "the confirmed long press left \(forYouBadge(app) ?? -1) unread")
    }

    /// Für dich's badge as the debug overlay reads it (`IPHONEBLOG_EXPOSE_BADGES`).
    private func forYouBadge(_ app: XCUIApplication) -> Int? {
        let label = app.descendants(matching: .any)["debug.badges"].label
        guard let part = label.split(separator: " ").first(where: { $0.hasPrefix("foryou=") }) else { return nil }
        return Int(part.dropFirst("foryou=".count))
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

    /// "Zur Folge" on the card on screen.
    private func heroOpen(_ app: XCUIApplication) -> XCUIElement {
        let all = app.buttons.matching(identifier: "mediathek.hero.open")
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

    /// The open thread's card has the room's link, and a tap on it opens the room in the Foyer.
    private func checkRoomLinkOpensTheRoom(_ app: XCUIApplication, shot: String) throws {
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 60), "the thread did not open")
        let link = app.buttons["thread.room"]
        XCTAssertTrue(link.waitForExistence(timeout: 20), "no way to the room on the thread's card")
        let named = NSPredicate(format: "label CONTAINS[c] '#Allgemein'")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: named, evaluatedWith: link)], timeout: 20), .completed,
                       "the link reads \"\(link.label)\"")
        XCTAssertTrue(link.isHittable, "the link is covered: \(link.frame)")
        sleep(1)
        save(app, shot)
        link.tap()
        XCTAssertTrue(app.textViews["Nachricht an #Allgemein"].waitForExistence(timeout: 30), "the tap did not open the room")
        XCTAssertTrue(try XCTUnwrap(tab("Foyer", in: app)).isSelected, "the room did not open in the Foyer")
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
