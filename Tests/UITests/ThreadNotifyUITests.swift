import XCTest

/// "Mitteilungen für diesen Thread" (ios#418): a thread is not a notification by default; the
/// switch in its menu writes an account push rule that makes every reply one, and takes it away.
final class ThreadNotifyUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() { continueAfterFailure = false }

    func testTheSwitchMakesEveryReplyANotification() throws {
        let writer = try TestServer.signIn(2), member = try TestServer.signIn(3)
        defer { writer.signOut(); member.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try writer.send("Folgen \(stamp)", in: room)
        _ = try writer.send("Start \(stamp)", in: room, thread: root)
        let ruleID = "de.iphoneblog.thread.\(room).\(root)"
        member.deleteRule("underride", ruleID)

        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER3"] ?? "",
            "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD3"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
            "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.quiet(app)
        app.launch()

        let menu = app.buttons["thread.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 120), "no thread menu")
        // The app's defaults are in (messages quiet): a reply now is no notification.
        XCTAssertTrue(waitFor(60) { (try? member.pushRules("underride")[".m.rule.message"]?["enabled"] as? Bool) == false },
                      "the app did not turn the message rule off")
        let before = try writer.send("Vorher \(stamp)", in: room, thread: root)
        menu.tap()
        let toggle = app.descendants(matching: .any)["thread.notify"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "no notification switch")
        toggle.tap()
        XCTAssertTrue(waitFor { (try? member.pushRules("underride")[ruleID]) != nil }, "the switch wrote no rule")

        let after = try writer.send("Nachher \(stamp)", in: room, thread: root)
        XCTAssertTrue(waitFor { (try? member.notifiedEvents().contains(after)) == true }, "a reply in a followed thread is no notification")
        XCTAssertFalse(try member.notifiedEvents().contains(before), "a reply before the switch became a notification")

        menu.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertTrue(waitFor { (try? member.pushRules("underride")[ruleID]) == nil }, "the switch left the rule")
        let off = try writer.send("Wieder aus \(stamp)", in: room, thread: root)
        sleep(3)
        XCTAssertFalse(try member.notifiedEvents().contains(off), "a reply after switching off is a notification")
    }

    private func waitFor(_ seconds: Int = 20, _ check: () -> Bool) -> Bool {
        for _ in 0..<seconds {
            if check() { return true }
            sleep(1)
        }
        return check()
    }
}
