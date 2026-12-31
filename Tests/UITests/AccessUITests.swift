import XCTest

/// The server decides who sees #one, and the app follows (#264): an account without access to
/// the videos sees none of them, only why; an account whose chat access the server ends lands in
/// a clean state: first "Kein Zugang zu #one", then signed out with the sign-in on offer.
final class AccessUITests: XCTestCase {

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

    /// A blog article's own video is no #one episode: when the server refuses the episodes, which it
    /// answers to every reader without #one each time the app comes back to the front, the video's page
    /// stays open.
    func testARefusalLeavesAnArticlesVideoOpen() throws {
        let fixture = env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793"
        let app = try launch(["IPHONEBLOG_EPISODES_REFUSE_AFTER_BACKGROUND": "1", "IPHONEBLOG_PLAYBACK_RESET": "1",
                              "IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_START_HUB": "",
                              "IPHONEBLOG_BLOG_WEB": fixture + "/2026/12/01/video-im-artikel/", "IPHONEBLOG_BLOG_API": "\(fixture)/api"])
        // Signing in replaces the signed-out screens (RootView); a tap at that moment is lost.
        let forYou = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Für dich'")).firstMatch
        XCTAssertTrue(forYou.waitForExistence(timeout: 60), "the member is not signed in")
        // An iPad's wide layout leaves the start tab Blog for the Mediathek once it knows the member (Router.wide).
        if RedDotsRig.isPad {
            XCTAssertTrue(app.buttons["Mediathek"].firstMatch.waitForExistence(timeout: 60), "the wide layout did not come")
            app.buttons["Blog"].firstMatch.tap()
        }
        let play = app.webViews.buttons.matching(NSPredicate(format: "label IN {'Video abspielen', 'Abspielen'}")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 60), "no round play button on the article's video")
        play.tap()
        let title = app.staticTexts["episode.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "the tap did not open the app's video page")
        XCTAssertEqual(title.label, "Der Clip zum Artikel")
        save(app, "article-video-before-the-refusal")

        XCUIDevice.shared.press(.home)
        // Not the app's state: on an iPad the video goes on in Picture in Picture, and XCUITest calls the app in front
        // all that time. That the app was away shows at the end, when #one says that the episodes were refused.
        sleep(2)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app is not back in front")
        assertStays(for: 8, "the refusal closed the article's video") { title.exists }
        save(app, "article-video-after-the-refusal")

        // The episodes were refused meanwhile: #one says why it shows none.
        app.swipeDownTheVideo()
        if RedDotsRig.isPad { app.buttons["Mediathek"].firstMatch.tap() } else { app.tabBars.buttons["one"].firstMatch.tap() }
        XCTAssertTrue(app.descendants(matching: .any)["one.videos.notice"].waitForExistence(timeout: 20), "the episodes were not refused")
        // On an iPad the video plays on in Picture in Picture, and beside that small window there is no mini player
        // (MiniPlayerHost.isShown). The window is the system's: the test cannot see it, its pictures show it.
        if !RedDotsRig.isPad {
            let close = app.buttons["miniplayer.close"]
            XCTAssertTrue(close.exists, "the article's video is gone from the mini player")
            close.tap()
        }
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
