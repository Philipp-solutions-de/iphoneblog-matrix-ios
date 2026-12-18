import XCTest

/// The server decides who sees #one, and the app follows (#264): an account without access to
/// the videos sees none of them, only why; an account whose chat access the server ends lands in
/// a clean state: first "Kein Zugang zu #one", then signed out with the sign-in on offer.
final class AccessUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    /// The episode route refuses the account (403): the hub keeps its rooms but shows no cover
    /// flow, no "Alle Videos" tile and no retry, only the notice; the Videos list is not
    /// reachable.
    func testWithoutAccessTheHubShowsNoEpisode() throws {
        let app = try launch(["IPHONEBLOG_EPISODES_FIXTURE": "0", "IPHONEBLOG_EPISODES_FAIL": "403"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "one.room.")).firstMatch.waitForExistence(timeout: 120),
                      "the hub has no rooms")
        let notice = app.descendants(matching: .any)["one.videos.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "no notice where the cover flow would be")
        XCTAssertTrue(app.staticTexts["Die Videos gibt es für #one-Mitglieder. Dein Konto wird dafür gerade nicht erkannt."].exists,
                      "the notice does not say why")
        XCTAssertFalse(app.buttons["Nochmal versuchen"].exists, "a retry for a refusal")
        XCTAssertFalse(app.buttons.matching(identifier: "one.episode").firstMatch.exists, "an episode card shows")
        XCTAssertFalse(app.descendants(matching: .any)["one.coverflow"].exists, "the cover flow shows")
        XCTAssertFalse(app.descendants(matching: .any)["one.videos.all"].exists, "the Alle Videos tile shows")
        XCTAssertFalse(app.descendants(matching: .any)["miniplayer"].exists, "a mini player shows")
        save(app, "access-no-videos")
    }

    /// The server ends #one access while an episode plays and the app is away: back in front, the
    /// episode's page is gone, nothing plays, and the hub shows only why.
    func testAccessEndingWhileAnEpisodePlaysClosesIt() throws {
        let app = try launch(["IPHONEBLOG_EPISODES_REFUSE_AFTER_BACKGROUND": "1", "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1",
                              "IPHONEBLOG_PLAYBACK_RESET": "1"])
        let first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120), "no episode before the refusal")
        first.tap()
        let title = app.staticTexts["episode.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no episode page")
        // The page plays as it opens; paused, the player keeps its controls and play/pause reads
        // "Abspielen" (OneHubUITests).
        sleep(4)
        let playPause = app.buttons["player.playPause"]
        XCTAssertFalse(playPause.exists && playPause.label == "Abspielen", "the episode does not play before the refusal")
        save(app, "access-playing")

        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()

        XCTAssertTrue(title.waitForNonExistence(timeout: 20), "the episode page stayed open after the refusal")
        let notice = app.descendants(matching: .any)["one.videos.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "the hub does not say why")
        XCTAssertFalse(app.descendants(matching: .any)["miniplayer"].exists, "the mini player stayed")
        XCTAssertFalse(app.buttons.matching(identifier: "one.episode").firstMatch.exists, "an episode card stayed")
        save(app, "access-ended-while-playing")
        // The episode list is refused for the rest of this launch.
        SharedApp.drop()
    }

    /// The server ends an account's chat access as its nightly sweep does: out of every room,
    /// then every session ended. The app first shows "Kein Zugang zu #one", then signs out with
    /// its notice, and #one offers the sign-in. A fresh account, so the other tests keep theirs.
    func testChatAccessEndingSignsOutCleanly() throws {
        let tester = try TestServer.signIn(1)
        let admin = try TestServer.signIn(0)
        let name = "lapse\(Int.random(in: 100_000..<999_999))"
        let password = UUID().uuidString
        try admin.createUser(name, password: password, displayName: "Lapse Test")
        let member = try TestServer.signIn(user: name, password: password)
        let space = try tester.resolve(try XCTUnwrap(env["IPHONEBLOG_ONE_ALIAS"]))
        let channel = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        for room in [space, channel] {
            try tester.invite(member.userID, to: room)
            try member.join(room)
        }

        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1",
            "IPHONEBLOG_EPISODES_FIXTURE": "1",
            "IPHONEBLOG_HOMESERVER": try XCTUnwrap(env["IPHONEBLOG_TEST_HOMESERVER"]),
            "IPHONEBLOG_DEV_USER": name, "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "one.room.")).firstMatch.waitForExistence(timeout: 120),
                      "the new member's hub has no rooms")
        save(app, "access-member")

        // Out of every room the tester runs (the #one space, its rooms), as the sweep removes them.
        for room in Set(try member.joinedRooms() + [space, channel]) {
            try tester.kick(member.userID, from: room)
        }
        let membersOnly = app.buttons["one.signOut"]
        XCTAssertTrue(membersOnly.waitForExistence(timeout: 60), "the app still shows #one after the rooms were taken")
        XCTAssertTrue(app.staticTexts["Kein Zugang zu #one"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "one.room.")).firstMatch.exists,
                       "a #one room stayed in reach")
        save(app, "access-rooms-ended")

        // Then every session ends: the app signs out on its own and says so.
        member.signOutEverywhere()
        XCTAssertTrue(membersOnly.waitForNonExistence(timeout: 90), "the app stayed signed in")
        save(app, "access-signed-out")
        app.tabBars.buttons["one"].tap()
        XCTAssertTrue(app.buttons["one.signIn"].waitForExistence(timeout: 10), "#one does not offer the sign-in")
        save(app, "access-sign-in")
        // This app is signed out now.
        SharedApp.drop()
    }

    private func launch(_ extra: [String: String]) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], !server.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1",
            "IPHONEBLOG_EPISODES_FIXTURE": "1",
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
