import XCTest

/// ios#561: after a fresh sign-in the rooms come seconds after the threads list has started; the
/// list then never asks for the threads, and the cards stay without their first message.
final class LateRoomsUITests: XCTestCase {
    func testThreadsLoadWhenTheRoomsComeLate() throws {
        guard let base = env["IPHONEBLOG_TEST_HOMESERVER"], let room = env["IPHONEBLOG_TEST_CHANNEL_ROOM"] else { throw XCTSkip("no server") }
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        // The tester has used this phone before …
        let before = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou"], fresh: true)
        XCTAssertTrue(before.tabBars.buttons["Für dich"].waitForExistence(timeout: 120))
        sleep(8)
        // … then somebody else, as after a red dots test.
        let rig = try RedDotsRig(self, room: "Späte Räume")
        _ = rig.launch(extra: ["IPHONEBLOG_START_TAB": "foryou"])
        sleep(12)

        let n = Int.random(in: 10000...99999), title = "Spät \(n)", answer = "Antwort \(n)"
        let root = try me.send(title, in: room)
        _ = try anna.send(answer, in: room, mention: me.userID, thread: root)
        let proxy = try CuttableProxy(to: base)
        // The next test must not inherit a session that signed in through the proxy.
        addTeardownBlock { @MainActor in
            let out = TestApp.launch(["IPHONEBLOG_SIGNED_OUT": "1"], member: false, fresh: true)
            XCTAssertTrue(out.tabBars.firstMatch.waitForExistence(timeout: 30), "the signed-out app did not start")
            proxy.stop()
            let again = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou"], fresh: true)
            XCTAssertTrue(again.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "not signed in again")
            sleep(3)
            again.terminate()
        }
        let isLate = env["IPHONEBLOG_LATE"] != "0"
        if isLate { proxy.refuse("simplified_msc3575/sync") }
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou", "IPHONEBLOG_HOMESERVER": proxy.url], fresh: true)
        if isLate {
            XCTAssertTrue(waitUntil(timeout: 60) { proxy.refusals > 0 }, "the sync was never held up")
            sleep(6)
            proxy.restore()
        }
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", answer)).firstMatch
        // Until the rooms come the app may take the reader for no member and go to #one; it stays
        // there, so the reader comes back.
        let hasCard = waitUntil(timeout: 90) {
            if app.buttons["one.threads"].exists { app.tabBars.buttons["Für dich"].tap() }
            return card.exists
        }
        XCTAssertTrue(hasCard, "no card at all")
        let hasTitle = waitUntil(timeout: 45) { card.label.contains(title) }
        attach(app, "cards")
        XCTAssertTrue(hasTitle, "the card stays without the thread's first message: \(card.label)")
    }
}
