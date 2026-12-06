import XCTest

/// The iPad's Mediathek (design B, Thorsten 2026-12-06): #one's start screen in a regular-width
/// window, in landscape and portrait, light and dark; the iPhone hub in a compact window; the mini
/// player as a card in the bottom trailing corner. Runs on an iPad simulator only
/// (`DEVICE=<iPad udid> scripts/build.sh ui UI_ONLY=MediathekUITests`); on an iPhone it skips.
/// Episodes from the bundled fixture with a Kalenderwoche in front.
final class MediathekUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private let started = "gw-213-kurzbefehle"

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("the Mediathek is the iPad's") }
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testLandscapeShowsHeroShelvesAndRooms() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        for name in ["light", "dark"] {
            let app = try launch(["IPHONEBLOG_APPEARANCE": name])
            try checkMediathek(app)
            save(app, "mediathek-landscape-\(name)")
        }
    }

    func testPortraitShowsHeroShelvesAndRooms() throws {
        XCUIDevice.shared.orientation = .portrait
        for name in ["light", "dark"] {
            let app = try launch(["IPHONEBLOG_APPEARANCE": name])
            try checkMediathek(app)
            save(app, "mediathek-portrait-\(name)")
        }
    }

    /// A compact window (Split View's third, a narrow Stage Manager window) gets the iPhone hub
    /// with the cover flow, not squeezed shelves.
    func testCompactWindowKeepsTheIPhoneHub() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = try launch(["IPHONEBLOG_FORCE_COMPACT_WIDTH": "1"])
        XCTAssertTrue(app.descendants(matching: .any)["one.coverflow"].waitForExistence(timeout: 120), "no cover flow in a compact window")
        XCTAssertFalse(app.descendants(matching: .any)["one.mediathek"].exists, "the Mediathek in a compact window")
        save(app, "mediathek-compact")
    }

    /// "Abspielen" opens the episode and plays it; back on the Mediathek the mini player is a card
    /// in the bottom trailing corner, not a bar across the width.
    func testHeroPlaysAndMiniPlayerSitsInTheCorner() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = try launch(["IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1"])
        let play = app.buttons["mediathek.hero.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 120), "no hero")
        play.tap()
        XCTAssertTrue(app.descendants(matching: .any)["episode.title"].waitForExistence(timeout: 20), "the episode did not open")
        app.navigationBars.buttons.firstMatch.tap()
        let mini = app.descendants(matching: .any)["miniplayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 20), "no mini player after leaving the episode")
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(mini.frame.width, 401, "the mini player spans the width: \(mini.frame)")
        XCTAssertGreaterThan(mini.frame.minX, window.midX, "the mini player is not on the trailing side: \(mini.frame)")
        XCTAssertGreaterThan(mini.frame.maxY, window.maxY - 120, "the mini player is not at the foot: \(mini.frame)")
        sleep(1) // the card slides in
        save(app, "mediathek-miniplayer")
    }

    private func checkMediathek(_ app: XCUIApplication) throws {
        let any = app.descendants(matching: .any)
        XCTAssertTrue(any["one.mediathek"].waitForExistence(timeout: 120), "no Mediathek on a full-screen iPad")
        XCTAssertFalse(any["one.coverflow"].exists, "the iPhone cover flow on a full-screen iPad")
        XCTAssertTrue(any["mediathek.hero"].waitForExistence(timeout: 30), "no hero")
        XCTAssertTrue(app.buttons["mediathek.hero.play"].label.contains("Abspielen"), app.buttons["mediathek.hero.play"].label)
        XCTAssertTrue(app.staticTexts["NEU · KALENDERWOCHEN"].exists, "the hero is not the newest episode, a Kalenderwoche")
        XCTAssertTrue(any["mediathek.continue"].exists, "no Weiterschauen with a started episode")
        XCTAssertTrue(app.buttons.matching(identifier: "mediathek.continue.episode").firstMatch.label.contains("Weiter ab 6:12"),
                      app.buttons.matching(identifier: "mediathek.continue.episode").firstMatch.label)
        XCTAssertTrue(any["mediathek.videos"].exists, "no Videos shelf")
        XCTAssertTrue(any["mediathek.weeks"].exists, "no Kalenderwochen shelf")
        let room = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "one.room.")).firstMatch
        // Below the shelves: in landscape two or three swipes down the page, on the hero's left
        // edge so no shelf takes the swipe.
        for _ in 0..<5 where !room.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.8)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.2)))
        }
        XCTAssertTrue(room.waitForExistence(timeout: 30) && room.isHittable, "no room tiles")
    }

    private func launch(_ extra: [String: String]) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], !server.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1",
            "IPHONEBLOG_EPISODES_FIXTURE": "1", "IPHONEBLOG_EPISODES_PODCAST": "1",
            "IPHONEBLOG_PLAYBACK_RESET": "1", "IPHONEBLOG_PLAYBACK_SEED": "\(started)=372/1532",
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ].merging(extra) { _, new in new }
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        return app
    }

    private func save(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
