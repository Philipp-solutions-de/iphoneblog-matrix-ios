import XCTest

/// A member with access whose membership the app cannot ask for, or not yet: no answer is not a
/// no. "Kein Zugang zu #one" is only for an account the server says has none.
final class MemberNoAnswerUITests: XCTestCase {
    /// The server's answer about #one comes late after a sign-in: the alias lookup and the
    /// membership question (joined_rooms) are held back 30 s, everything else passes. Until the
    /// answer the app does not know; it may not say "no".
    func testASlowSignIn() throws {
        let proxy = try proxied()
        signOut()
        for part in Self.aboutOne { proxy.delay(part, by: 30) }
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1", "IPHONEBLOG_HOMESERVER": proxy.url], fresh: true)
        watch(app, "slow sign-in", for: 90, until: { hub(app).exists })
        XCTAssertEqual(gateSeconds, 0, "a member is told there is no access")
        // No answer in time: #one says it is still loading and offers "Nochmal".
        let retry = app.buttons["one.membershipRetry"]
        guard !hub(app).exists else { return }
        XCTAssertTrue(retry.waitForExistence(timeout: 30), "neither #one nor a way to ask again")
        // The server answers again: "Nochmal" opens #one, no endless spinner.
        proxy.restore()
        retry.tap()
        XCTAssertTrue(hub(app).waitForExistence(timeout: 60), "#one never opened for the member after Nochmal")
    }

    /// The sync and the questions about #one break for a while right after a sign-in, as on a
    /// train: every such request fails until the network is back.
    func testASignInWithABrokenSync() throws {
        let proxy = try proxied()
        signOut()
        proxy.refuse(["simplified_msc3575/sync"] + Self.aboutOne)
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou", "IPHONEBLOG_HOMESERVER": proxy.url], fresh: true)
        // 20 s without answers, well past the point where the app used to decide (8 to 21 s
        // after the sign-in on 6ac31a61), then 40 s with them.
        let broken = Date()
        var back = false
        watch(app, "broken sync", for: 60) {
            if !back, Date().timeIntervalSince(broken) > 20 {
                XCTAssertGreaterThan(proxy.refusals, 0, "nothing was refused: the test checked nothing")
                proxy.restore()
                back = true
            }
            return false
        }
        XCTAssertEqual(gateSeconds, 0, "a member is told there is no access")
        // On the iPad "Für dich" is a tab of the wide layout, not of a tab bar.
        let forYou = UIDevice.current.userInterfaceIdiom == .pad
            ? app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Für dich'")).firstMatch
            : app.tabBars.buttons["Für dich"]
        XCTAssertTrue(forYou.isSelected, "the reader was moved off Für dich")
        // On the iPad a member has Foyer, Threads and Mediathek in place of the "one" tab.
        if UIDevice.current.userInterfaceIdiom != .pad { app.tabBars.buttons["one"].tap() }
        XCTAssertTrue(hub(app).waitForExistence(timeout: 30), "#one never opened for the member after the network came back")
    }

    /// The phone knows the member from the last run, and starts without a network.
    func testAStartWithoutANetwork() throws {
        let proxy = try proxied()
        signOut()
        let place = ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1", "IPHONEBLOG_HOMESERVER": proxy.url]
        let first = TestApp.launch(place, fresh: true)
        XCTAssertTrue(hub(first).waitForExistence(timeout: 120), "never a member")
        sleep(8)
        first.terminate()
        proxy.cut()
        // Without the test's own sign-in (ios#573): only the session kept on the phone may keep
        // the member, not a new sign-in.
        let known = TestApp.member.filter { !$0.key.hasPrefix("IPHONEBLOG_DEV_") }
        let app = TestApp.launch(known.merging(place) { _, own in own }, member: false, fresh: true)
        signedOutSeconds = 0
        watch(app, "no network", for: 75)
        let offline = gateSeconds
        XCTAssertEqual(signedOutSeconds, 0, "a known member is shown as signed out while the network is away")
        // What the phone has, or a word that the connection is missing.
        // What the phone has: on the iPhone a stored #one room (the Threads tile needs data that
        // comes with the sync), on the iPad the Threads tab.
        let stored = UIDevice.current.userInterfaceIdiom == .pad
            ? hub(app)
            : app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'one.room.'")).firstMatch
        XCTAssertTrue(stored.exists || app.descendants(matching: .any)["start.waitingForConnection"].exists,
                      "without a network the app shows neither what it has nor that the connection is missing")
        let banner = app.descendants(matching: .any)["connection.banner"].exists
        XCTContext.runActivity(named: "member: no network: connection banner \(banner ? "shown" : "not shown")") { _ in }
        proxy.restore()
        gateSeconds = 0
        watch(app, "network back", for: 30, until: { hub(app).exists })
        XCTAssertFalse(signedOut(app), "still signed out 30 s after the network came back")
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        watch(app, "back in front", for: 30, until: { hub(app).exists })
        XCTAssertFalse(signedOut(app), "still signed out after the app came back in front")
        // Without the test's own sign-in: only the session kept on the phone can bring the member back.
        app.terminate()
        let again = TestApp.launch(known.merging(place) { _, own in own }, member: false, fresh: true)
        watch(again, "started again with a network", for: 60, until: { hub(again).exists })
        XCTAssertTrue(hub(again).exists, "the session is gone")
        XCTAssertEqual(offline, 0, "a known member is told there is no access")
        XCTAssertEqual(gateSeconds, 0, "still after the network came back")
    }

    // MARK: Helpers

    /// The requests that answer whether this account is in #one: the alias lookup and joined_rooms.
    private static let aboutOne = ["/directory/room/", "/joined_rooms"]

    private func signedOut(_ app: XCUIApplication) -> Bool { app.buttons["Anmelden"].exists }

    /// Where a member's #one shows: the hub's "Threads" tile, on the iPad the "Threads" tab.
    private func hub(_ app: XCUIApplication) -> XCUIElement {
        UIDevice.current.userInterfaceIdiom == .pad
            ? app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Threads'")).firstMatch
            : app.buttons["one.threads"]
    }

    private var gateSeconds: Double = 0
    private var signedOutSeconds: Double = 0

    private func proxied() throws -> CuttableProxy {
        guard let base = env["IPHONEBLOG_TEST_HOMESERVER"] else { throw XCTSkip("no server") }
        let proxy = try CuttableProxy(to: base)
        // The next test must not inherit a session that signed in through the proxy.
        addTeardownBlock { @MainActor in
            proxy.restore()
            self.signOut()
            proxy.stop()
        }
        return proxy
    }

    private func signOut() {
        let out = TestApp.launch(["IPHONEBLOG_SIGNED_OUT": "1"], member: false, fresh: true)
        // The iPad's wide layout has no tab bar; its "Blog" tab is a button of its own.
        let started = UIDevice.current.userInterfaceIdiom == .pad
            ? out.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Blog'")).firstMatch
            : out.tabBars.firstMatch
        XCTAssertTrue(started.waitForExistence(timeout: 30), "the signed-out app did not start")
        out.terminate()
    }

    /// Writes down what shows, twice a second, whenever it changes.
    private func watch(_ app: XCUIApplication, _ name: String, for seconds: Double, until done: () -> Bool = { false }) {
        let start = Date()
        var last = ""
        while Date().timeIntervalSince(start) < seconds {
            let isGate = app.buttons["one.signOut"].exists
            let now = [isGate ? "KEIN ZUGANG" : "", signedOut(app) ? "ABGEMELDET" : "", hub(app).exists ? "hub" : "",
                       app.tabBars.buttons["Für dich"].exists ? "member tabs" : "guest tabs"].filter { !$0.isEmpty }.joined(separator: ", ")
            if isGate { gateSeconds += 0.5 }
            if signedOut(app) { signedOutSeconds += 0.5 }
            if now != last {
                XCTContext.runActivity(named: "member: \(name): \(String(format: "%.1f", Date().timeIntervalSince(start))) s: \(now)") { _ in attach(app, name) }
                last = now
            }
            if done() { break }
            usleep(500_000)
        }
        XCTContext.runActivity(named: "member: \(name): gate seen in \(Int(gateSeconds * 2)) looks") { _ in }
    }
}
