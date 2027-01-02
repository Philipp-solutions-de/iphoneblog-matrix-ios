import XCTest

/// The one launch set-up of the UI tests (ios#404): the signed-in member's launch environment,
/// the German language, and `SharedApp.launch`. A test names only what is its own (a start
/// place, a fixture, a switch); everything every test needs comes from here.
enum TestApp {
    private static var env: [String: String] { ProcessInfo.processInfo.environment }

    /// The test member's account on the test homeserver (scripts/build.sh hands it over as
    /// TEST_RUNNER_IPHONEBLOG_TEST_*), the room aliases, and no push prompt. A value the run
    /// does not have stays empty, as before, so the launch environment keeps the same keys.
    static var member: [String: String] {
        [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "",
            "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
    }

    /// The blog and its API: the run's own fixture server, which answers the episode list as the test
    /// site does without its gate's session. Without this every start asked the real test site, and a
    /// restart there put "Schwache Verbindung" over a room under test (ios#643).
    private static var blog: [String: String] {
        guard let fixture = env["IPHONEBLOG_FIXTURE"] else { return [:] }
        return ["IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1", "IPHONEBLOG_BLOG_API": "\(fixture)/api"]
    }

    /// German, as the app's users read it: CI's simulator runs in English, and Element X's
    /// labels ("Datei", "Bildunterschrift hinzufügen") follow the system language.
    static let german = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
    static let english = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]

    /// An app with the fixture's blog and `member`'s environment, `environment` on top (its value wins), and
    /// `arguments`. Not launched yet: for a test that changes it before `SharedApp.launch`.
    static func app(_ environment: [String: String] = [:], member: Bool = true,
                    arguments: [String] = german) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = blog.merging(member ? Self.member : [:]) { _, own in own }
            .merging(environment) { _, own in own }
        app.launchArguments += arguments
        return app
    }

    /// `app(…)`, launched through `SharedApp` (or moved to its start place when the app runs).
    @discardableResult
    static func launch(_ environment: [String: String] = [:], member: Bool = true,
                       arguments: [String] = german, fresh: Bool = false) -> XCUIApplication {
        let app = app(environment, member: member, arguments: arguments)
        SharedApp.launch(app, fresh: fresh)
        return app
    }
}

extension XCTestCase {
    /// The test run's environment: the test homeserver, accounts, rooms and fixture
    /// (scripts/build.sh, TEST_RUNNER_IPHONEBLOG_*).
    var env: [String: String] { ProcessInfo.processInfo.environment }

    /// Keeps a screenshot of `app` in the test's result.
    func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
