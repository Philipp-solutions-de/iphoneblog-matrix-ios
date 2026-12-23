import XCTest

/// A thread's notifications (ios#418): a thread is not a notification by default; the
/// entry in its menu writes an account push rule that makes every reply one, and takes it away.
final class ThreadNotifyUITests: XCTestCase {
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

        let app = TestApp.app([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER3"] ?? "",
            "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD3"] ?? "",
            "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
        ])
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
        XCTAssertEqual(toggle.label, "Mitteilungen einschalten")
        toggle.tap()
        XCTAssertTrue(waitFor { (try? member.pushRules("underride")[ruleID]) != nil }, "the switch wrote no rule")

        let after = try writer.send("Nachher \(stamp)", in: room, thread: root)
        XCTAssertTrue(waitFor { (try? member.notifiedEvents().contains(after)) == true }, "a reply in a followed thread is no notification")
        XCTAssertFalse(try member.notifiedEvents().contains(before), "a reply before the switch became a notification")

        menu.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Mitteilungen ausschalten")
        toggle.tap()
        XCTAssertTrue(waitFor { (try? member.pushRules("underride")[ruleID]) == nil }, "the switch left the rule")
        let off = try writer.send("Wieder aus \(stamp)", in: room, thread: root)
        assertStays(for: 3, "a reply after switching off is a notification") { (try? member.notifiedEvents().contains(off)) == false }
    }

    /// The entry says what a tap does, and follows a switch on another device or in the web while
    /// the thread is open (hub#197).
    func testTheEntryFollowsAnotherDevice() throws {
        let me = try TestServer.signIn(3)
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let root = try me.send("Wohin im Urlaub? \(stamp)", in: room)
        _ = try me.send("Ans Meer", in: room, thread: root)
        defer { try? me.followThread(root, in: room, false); me.signOut() }

        let app = TestApp.app([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER3"] ?? "",
            "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD3"] ?? "",
            "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
            "IPHONEBLOG_APPEARANCE": env["IPHONEBLOG_APPEARANCE"] ?? "",
        ])
        SharedApp.quiet(app)
        app.launch()
        let menu = app.buttons["thread.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 120), "no thread menu")
        for on in [false, true, false] {
            try me.followThread(root, in: room, on)
            XCTAssertTrue(app.threadNotifyEntry(on: on) { menu.tap() }, "the menu does not show that another device switched \(on ? "on" : "off")")
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "thread-menu-\(on ? "on" : "off")"
            shot.lifetime = .keepAlways
            add(shot)
            app.closeMenu()
        }
    }

    private func waitFor(_ seconds: Int = 20, _ check: () -> Bool) -> Bool {
        for _ in 0..<seconds {
            if check() { return true }
            sleep(1)
        }
        return check()
    }
}

extension XCUIApplication {
    /// Opens a menu until its entry says that the thread's notifications are on, or off, for up to
    /// 30 s; the menu stays open then.
    func threadNotifyEntry(on: Bool, open: () -> Void) -> Bool {
        let entry = buttons[on ? "Mitteilungen ausschalten" : "Mitteilungen einschalten"]
        let deadline = Date().addingTimeInterval(30)
        repeat {
            open()
            if entry.waitForExistence(timeout: 3), entry.isEnabled { return true }
            closeMenu()
        } while Date() < deadline
        return false
    }

    /// A tap beside an open menu closes it.
    func closeMenu() {
        coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
        sleep(1)
    }
}
