import XCTest

/// Full screen turns a landscape video to landscape, as the YouTube app does (Thorsten,
/// 2026-12-23, hub#184): also with the orientation lock on, which the simulator stands in for by
/// a device that stays upright. A portrait video stays upright; the iPad does not turn.
/// iPhone and iPad (`DEVICE_TYPE="iPad Pro 11-inch (M5)" scripts/build.sh ui`).
final class FullScreenTurnUITests: XCTestCase {
    private var onPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// The double arrow, the phone held upright: the video turns to landscape. Leaving full
    /// screen brings the page back upright, with the video still where it was.
    func testALandscapeVideoTurnsToLandscapeAndBack() throws {
        try XCTSkipIf(onPad, "the iPad does not turn")
        let app = try launch()
        try openVideo(app)
        pause(app)
        save("landscape-0-page")
        enterFullScreen(app)
        XCTAssertTrue(waitUntil(timeout: 5) { self.isWide(app) }, "full screen stayed upright: \(app.windows.firstMatch.frame)")
        sleep(1)
        save("landscape-1-full")
        leaveFullScreen(app)
        XCTAssertTrue(waitUntil(timeout: 5) { !self.isWide(app) }, "the page stayed in landscape")
        XCTAssertTrue(app.staticTexts["episode.title"].waitUntilHittable(timeout: 5), "the page is not back")
        sleep(1)
        save("landscape-2-back")
    }

    /// An upright video fills the upright screen; it does not lie on its side.
    func testAPortraitVideoStaysUpright() throws {
        try XCTSkipIf(onPad, "the iPad does not turn")
        let app = try launch(["IPHONEBLOG_EPISODES_LOCAL_VIDEO": "portrait"])
        try openVideo(app)
        pause(app)
        enterFullScreen(app)
        sleep(2) // a turn would be done by now
        save("portrait-1-full")
        XCTAssertFalse(isWide(app), "the upright video turned to landscape")
        leaveFullScreen(app)
        XCTAssertTrue(app.staticTexts["episode.title"].waitUntilHittable(timeout: 5), "the page is not back")
        save("portrait-2-back")
    }

    /// The iPad turns with the device only.
    func testTheIPadDoesNotTurnByItself() throws {
        try XCTSkipUnless(onPad, "iPad only")
        let app = try launch()
        try openVideo(app)
        pause(app)
        enterFullScreen(app)
        sleep(2)
        save("ipad-1-full")
        XCTAssertFalse(isWide(app), "the iPad turned to landscape by itself")
        leaveFullScreen(app)
        save("ipad-2-back")
    }

    // MARK: Helpers

    private func isWide(_ app: XCUIApplication) -> Bool {
        let frame = app.windows.firstMatch.frame
        return frame.width > frame.height
    }

    private func enterFullScreen(_ app: XCUIApplication) {
        let enter = app.buttons.matching(NSPredicate(format: "identifier == 'player.fullscreen' AND label == 'Vollbild'")).firstMatch
        XCTAssertTrue(enter.waitUntilHittable(timeout: 10), "no double arrow")
        enter.tap()
        let leave = app.buttons.matching(NSPredicate(format: "identifier == 'player.fullscreen' AND label == 'Vollbild verlassen'")).firstMatch
        XCTAssertTrue(leave.waitForExistence(timeout: 5), "full screen did not open")
    }

    private func leaveFullScreen(_ app: XCUIApplication) {
        let leave = app.buttons.matching(NSPredicate(format: "identifier == 'player.fullscreen' AND label == 'Vollbild verlassen'")).firstMatch
        XCTAssertTrue(leave.waitUntilHittable(timeout: 5), "no way out of full screen")
        leave.tap()
        XCTAssertTrue(leave.waitForNonExistence(timeout: 5), "full screen stays")
    }

    private func launch(_ extra: [String: String] = [:]) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], !server.isEmpty else { throw XCTSkip("no test homeserver configured") }
        var own = ["IPHONEBLOG_EPISODES_FIXTURE": "1", "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1", "IPHONEBLOG_PLAYBACK_RESET": "1",
                   "IPHONEBLOG_KEEP_VIDEO_CONTROLS": "1", "IPHONEBLOG_APPEARANCE": env["IPHONEBLOG_APPEARANCE"] ?? ""]
        if !onPad { own.merge(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1"]) { $1 } }
        return TestApp.launch(own.merging(extra) { $1 }, arguments: TestApp.german + ["-pushPrimerShown", "YES"])
    }

    private func openVideo(_ app: XCUIApplication) throws {
        let video = app.buttons.matching(identifier: onPad ? "mediathek.videos.episode" : "one.episode").firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 120), "no video")
        video.tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 20), "no episode page")
    }

    private func pause(_ app: XCUIApplication) {
        let buttons = app.buttons.matching(identifier: "player.playPause")
        let playing = buttons.matching(NSPredicate(format: "label == 'Pause'")).firstMatch
        let paused = buttons.matching(NSPredicate(format: "label == 'Abspielen'")).firstMatch
        XCTAssertTrue(playing.waitUntilHittable(timeout: 20), "the video does not play")
        var top = playing.frame.minY
        _ = waitUntil(timeout: 10) {
            let before = top
            top = playing.frame.minY
            return top == before
        }
        playing.tap()
        XCTAssertTrue(paused.waitForExistence(timeout: 5), "the video does not pause")
    }

    private func save(_ name: String) {
        // The screen, not the app: a landscape app.screenshot() comes out cropped.
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "\(onPad ? "ipad" : "iphone")-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
