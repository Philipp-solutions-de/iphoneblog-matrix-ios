import XCTest

/// ios#606: what is written while the connection drops goes out once it is back, in the order
/// written and once each, and so does what comes after it. Before, a room's sending stayed off
/// for good after one network failure.
final class SendQueueUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private struct Scene { let rig: RedDotsRig, proxy: CuttableProxy, app: XCUIApplication }

    func testAfterALostConnectionMessagesGoOutInOrder() throws {
        let scene = try open("Netz weg")
        scene.proxy.cut()
        write(["Erste", "Zweite"], scene)
        sleep(45) // the SDK has given up by then
        attach(scene.app, "send-lost")
        XCTAssertEqual(waiting(scene.app).count, 2, "a message that waits looks sent")
        scene.proxy.restore()
        try goesOut(["Erste", "Zweite"], scene)
        write(["Dritte"], scene)
        try goesOut(["Erste", "Zweite", "Dritte"], scene)
        XCTAssertEqual(waiting(scene.app).count, 0, "a sent message still shows as being sent")
        attach(scene.app, "send-back")
    }

    func testAfterAFiveSecondDropout() throws {
        let scene = try open("Kurz weg")
        scene.proxy.cut()
        write(["Erste"], scene)
        sleep(5)
        scene.proxy.restore()
        write(["Zweite"], scene)
        try goesOut(["Erste", "Zweite"], scene)
    }

    /// Only the sending breaks: the sync runs on, so nothing but the keeper's own pause helps.
    func testWhenOnlyTheSendingBreaksAlsoInAThread() throws {
        let rig = try RedDotsRig(self, room: "Senden weg")
        let root = try rig.anna.send("Faden \(rig.stamp)", in: rig.room)
        try rig.anna.send("Schon da \(rig.stamp)", in: rig.room, thread: root)
        let scene = try open(rig, at: ["IPHONEBLOG_START_THREAD": "\(rig.room)|\(root)", "IPHONEBLOG_START_HUB": ""])
        scene.proxy.refuse("/send/")
        write(["Erste"], scene)
        sleep(30)
        let tries = scene.proxy.refusals
        XCTAssertGreaterThan(tries, 0, "nothing was tried: the test proves nothing")
        XCTAssertLessThan(tries, 40, "the app hammers a server that is down")
        print("SendQueueUITests: \(tries) tries in 30 s")
        scene.proxy.restore()
        try goesOut(["Erste"], scene)
        let reply = try XCTUnwrap(rig.anna.message(in: rig.room, containing: body("Erste", rig), seconds: 1))
        XCTAssertEqual((reply["m.relates_to"] as? [String: Any])?["event_id"] as? String, root, "the reply left its thread")
    }

    func testTheNetworkComesBackWhileTheAppIsInTheBackground() throws {
        let scene = try open("Hintergrund")
        scene.proxy.cut()
        write(["Erste"], scene)
        sleep(45)
        XCUIDevice.shared.press(.home)
        sleep(5)
        scene.proxy.restore()
        sleep(10)
        scene.app.activate()
        try goesOut(["Erste"], scene)
    }

    func testAfterARestartOnTheStartPage() throws { try restart(inRoom: false) }

    func testAfterARestartInTheRoom() throws { try restart(inRoom: true) }

    private func restart(inRoom: Bool) throws {
        var scene = try open("Neustart")
        scene.proxy.cut()
        write(["Erste", "Zweite"], scene)
        sleep(45)
        scene.app.terminate()
        scene.proxy.restore()
        scene = Scene(rig: scene.rig, proxy: scene.proxy, app: scene.rig.launch(inRoom: inRoom, through: scene.proxy))
        try goesOut(["Erste", "Zweite"], scene)
        attach(scene.app, "send-restarted")
    }

    func testAPictureGoesOutToo() throws {
        let scene = try open("Bild ohne Netz")
        scene.app.pickLibraryPhoto()
        scene.proxy.cut()
        scene.app.buttons["room-send_button"].firstMatch.tap()
        sleep(45)
        attach(scene.app, "send-picture-lost")
        scene.proxy.restore()
        XCTAssertTrue(waitUntil(timeout: 90) { (try? self.pictures(scene.rig)) == 1 }, "the picture is not sent")
        assertStays(for: 10, "the picture was sent twice") { (try? self.pictures(scene.rig)) == 1 }
    }

    /// The server's no (403) is an answer, not an outage: one try, also after the app comes back.
    func testARefusedMessageIsNotTriedAgain() throws {
        let rig = try RedDotsRig(self, room: "Abgelehnt")
        try rig.member.setAccountData("de.iphoneblog.posting_notice", ["acknowledged": true])
        addTeardownBlock { [self] in _ = try? gate("open") }
        try gate("open")
        let app = rig.launch(extra: ["IPHONEBLOG_START_ROOM": rig.room, "IPHONEBLOG_START_HUB": "",
                                     "IPHONEBLOG_MATRIX_HTTP_PROXY": fixture])
        XCTAssertTrue(composer(app).waitUntilHittable(timeout: 120), "the room did not open")
        sleep(2)
        let before = try gate("fail")
        composer(app).tap()
        composer(app).typeText(body("Erste", rig))
        app.buttons["room-send_button"].firstMatch.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { (try? self.gate("fail")) ?? before > before }, "nothing was refused: the test proves nothing")
        let refused = try gate("fail")
        sleep(10)
        XCUIDevice.shared.press(.home); sleep(3)
        app.activate(); sleep(15)
        XCTAssertEqual(try gate("fail"), refused, "a refused message was sent again")
    }

    // MARK: - Helpers

    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    /// Sets the fixture proxy's gate; how many sends it has refused.
    @discardableResult
    private func gate(_ mode: String) throws -> Int {
        let data = try Data(contentsOf: XCTUnwrap(URL(string: "\(fixture)/matrix-gate?mode=\(mode)")))
        return try XCTUnwrap((JSONSerialization.jsonObject(with: data) as? [String: Any])?["refused"] as? Int)
    }

    /// The small circle below each own message that is not sent yet.
    private func waiting(_ app: XCUIApplication) -> XCUIElementQuery {
        app.images.matching(NSPredicate(format: "label IN {'Wird gesendet …', 'Sending…'}"))
    }

    private func open(_ title: String) throws -> Scene {
        let rig = try RedDotsRig(self, room: title)
        try rig.anna.send("Schon da \(rig.stamp)", in: rig.room)
        return try open(rig, at: ["IPHONEBLOG_START_ROOM": rig.room, "IPHONEBLOG_START_HUB": ""])
    }

    /// In the room, with a message sent through the proxy as the control.
    private func open(_ rig: RedDotsRig, at place: [String: String]) throws -> Scene {
        // Else "Bevor du schreibst" stands before the member's first message, and holds it back.
        try rig.member.setAccountData("de.iphoneblog.posting_notice", ["acknowledged": true])
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        let app = rig.launch(through: proxy, extra: place)
        XCTAssertTrue(composer(app).waitUntilHittable(timeout: 120), "the room did not open")
        if RedDotsRig.isPad, place["IPHONEBLOG_START_THREAD"] != nil {
            // The wide window starts in the thread's room; its card there opens the thread.
            let card = app.buttons.matching(identifier: "thread-row").firstMatch
            XCTAssertTrue(card.waitUntilHittable(timeout: 30), "no card of the thread in the room")
            card.tap()
            XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        }
        XCTAssertTrue(text("Schon da \(rig.stamp)", app).waitForExistence(timeout: 30), "the room is empty")
        sleep(2)
        let scene = Scene(rig: rig, proxy: proxy, app: app)
        write(["Vorher"], scene)
        XCTAssertNotNil(try rig.anna.message(in: rig.room, containing: body("Vorher", rig)), "sending does not work with a network either")
        return scene
    }

    private func body(_ word: String, _ rig: RedDotsRig) -> String { "\(word) \(rig.stamp)" }

    private func write(_ words: [String], _ scene: Scene) {
        for word in words {
            composer(scene.app).tap()
            composer(scene.app).typeText(body(word, scene.rig))
            tapSend(scene.app)
            XCTAssertTrue(text(body(word, scene.rig), scene.app).waitForExistence(timeout: 15), "\(word) does not show after sending")
        }
    }

    /// One tap on the part of the send button that lies free. Without a keyboard on screen the
    /// connection banner slides over the button (ios#610), and a tap at that moment met its
    /// "Nochmal" instead; so the banner has to stand still, or be away, for two seconds first.
    private func tapSend(_ app: XCUIApplication) {
        let button = app.buttons["room-send_button"].firstMatch
        let banner = bannerAtRest(app)
        guard !banner.isEmpty, banner.contains(CGPoint(x: button.frame.midX, y: button.frame.midY)) else { return button.tap() }
        let top = banner.maxY, bottom = button.frame.maxY
        XCTAssertGreaterThan(bottom, top + 4, "the banner covers the whole send button")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: button.frame.midX, dy: (top + bottom) / 2)).tap()
    }

    /// Where the banner stands once it has not moved for two seconds; empty when there is none.
    private func bannerAtRest(_ app: XCUIApplication) -> CGRect {
        let banner = app.descendants(matching: .any)["connection.banner"].firstMatch
        let end = Date().addingTimeInterval(20)
        // One look for both: between `exists` and `frame` the banner may go.
        func look() -> CGRect { (try? banner.snapshot())?.frame ?? .zero }
        var frame = look(), since = Date()
        while Date().timeIntervalSince(since) < 2, Date() < end {
            usleep(200_000)
            let now = look()
            if now != frame { (frame, since) = (now, Date()) }
        }
        return frame
    }

    /// On the server within 75 s, in this order, and 10 s later still once each.
    private func goesOut(_ words: [String], _ scene: Scene, line: UInt = #line) throws {
        let began = Date()
        let mine = { (try? scene.rig.anna.bodies(in: scene.rig.room, from: scene.rig.member.userID)) ?? [] }
        let wanted = (["Vorher"] + words).map { body($0, scene.rig) }
        let there = waitUntil(timeout: 75) { mine() == wanted }
        print("SendQueueUITests: \(name): \(there ? "sent after" : "not sent after") \(Int(Date().timeIntervalSince(began))) s")
        XCTAssertTrue(there, "on the server: \(mine())", line: line)
        assertStays(for: 10, "on the server: \(mine())", line: line) { mine() == wanted }
    }

    private func pictures(_ rig: RedDotsRig) throws -> Int {
        try rig.anna.bodies(in: rig.room, from: rig.member.userID, type: "m.image").count
    }

    private func composer(_ app: XCUIApplication) -> XCUIElement { app.textViews["room-message_composer"].firstMatch }

    /// Not the composer, which holds the text until it is sent.
    private func text(_ text: String, _ app: XCUIApplication) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "value CONTAINS %@ AND identifier != 'room-message_composer'", text)).firstMatch
    }
}
