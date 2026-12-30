import XCTest

/// A message the server refuses says "Senden fehlgeschlagen" under it, and a tap there offers
/// "Erneut versuchen" and "Nachricht entfernen" (ios#530). The app's Matrix requests go through the
/// blog fixture server (IPHONEBLOG_MATRIX_HTTP_PROXY), whose gate refuses sent messages with 403
/// while it is "fail". Each test has a member and a room of its own: a refused message stays.
final class FailedSendUITests: XCTestCase {

    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    /// The gate counts over the whole run.
    private var refusedBefore = 0

    override func setUp() { continueAfterFailure = false }

    override func tearDown() { try? gate("open") }

    func testARefusedMessageInARoomIsRemovedOrSentAgain() throws {
        let rig = try RedDotsRig(self, room: "Abgelehnt im Raum")
        try rig.anna.send("Schon da \(rig.stamp)", in: rig.room)
        let app = try launch(rig, ["IPHONEBLOG_START_ROOM": rig.room])

        try refuseSending()
        send("Verworfen \(rig.stamp)", app)
        try waitForRefusal()
        let mark = failedMark(app)
        XCTAssertTrue(mark.waitForExistence(timeout: 10), "a refused message looks sent")
        XCTAssertEqual(mark.label, "Senden fehlgeschlagen", "VoiceOver does not say what happened")
        XCTAssertGreaterThanOrEqual(mark.frame.height, 40, "too small for a finger: \(mark.frame)")
        XCTAssertGreaterThan(mark.frame.midY, text(app, "Verworfen \(rig.stamp)").frame.midY, "the mark is not under the message")
        attach(app, "failed-room")

        mark.tap()
        let remove = app.buttons["Nachricht entfernen"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "no choice after a tap on the mark")
        XCTAssertTrue(app.buttons["Erneut versuchen"].exists, "the choice has no \"Erneut versuchen\"")
        // The gate answers with M_FORBIDDEN and an English sentence.
        XCTAssertEqual(app.alerts.firstMatch.staticTexts.allElementsBoundByIndex.map(\.label),
                       ["Senden fehlgeschlagen", "Der Server hat die Nachricht nicht angenommen."], "the choice does not speak with our words alone")
        attach(app, "failed-choice")
        remove.tap()
        XCTAssertTrue(text(app, "Verworfen \(rig.stamp)").waitForNonExistence(timeout: 15), "the removed message is still there")
        XCTAssertFalse(mark.exists, "the mark stayed after its message was removed")

        send("Nochmal \(rig.stamp)", app)
        XCTAssertTrue(mark.waitForExistence(timeout: 20), "the second refused message looks sent")
        try gate("open")
        try retry(app)
        XCTAssertNotNil(try rig.anna.message(in: rig.room, containing: "Nochmal \(rig.stamp)"), "the retried message did not reach the server")
        XCTAssertTrue(mark.waitForNonExistence(timeout: 15), "the mark stayed although the message was sent")
        XCTAssertTrue(text(app, "Nochmal \(rig.stamp)").exists, "the sent message is not there")
        XCTAssertNil(try rig.anna.message(in: rig.room, containing: "Verworfen \(rig.stamp)", seconds: 1), "the removed message was sent")
    }

    /// The hint in a room and in a thread, in light and dark, and with large text (ios#637).
    func testPictures() throws {
        let looks: [(name: String, style: String, size: String?)] = [("hell", "light", nil), ("dunkel", "dark", nil),
                                                                     ("gross", "light", "UICTContentSizeCategoryAccessibilityXL")]
        for (name, style, size) in looks {
            for place in ["raum", "thread"] {
                // A room for each: the refused message stays, and what is written after it in its room waits with it.
                let rig = try RedDotsRig(self, room: "Abgelehnt \(place) \(name)")
                let root = try rig.anna.send("Kommt jemand mit? \(rig.stamp)", in: rig.room)
                try rig.anna.send("Ich bin dabei \(rig.stamp)", in: rig.room, thread: root)
                let start = place == "raum" ? ["IPHONEBLOG_START_ROOM": rig.room] : ["IPHONEBLOG_START_THREAD": "\(rig.room)|\(root)"]
                let app = try launch(rig, start.merging(["IPHONEBLOG_APPEARANCE": style]) { $1 },
                                     arguments: size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
                try refuseSending()
                send("Ich auch, \(place) \(rig.stamp)", app)
                try waitForRefusal()
                let mark = failedMark(app)
                XCTAssertTrue(mark.waitForExistence(timeout: 10), "a refused message looks sent")
                XCTAssertTrue(app.windows.firstMatch.frame.contains(mark.frame), "\(name), \(place): cut off, \(mark.frame)")
                sleep(1)
                attach(app, "failed-hint-\(RedDotsRig.isPad ? "ipad" : "iphone")-\(place)-\(name)")
                app.terminate()
            }
        }
    }

    /// The SDK keeps a room's messages in order: what is written after a refused message waits with
    /// it, and goes out once the refused one is sent again or removed.
    func testTheNextMessageGoesOutOnceTheRefusedOneIsRemoved() throws {
        let rig = try RedDotsRig(self, room: "Nach der Absage")
        try rig.anna.send("Schon da \(rig.stamp)", in: rig.room)
        let app = try launch(rig, ["IPHONEBLOG_START_ROOM": rig.room])
        try refuseSending()
        send("Abgelehnt \(rig.stamp)", app)
        try waitForRefusal()
        try gate("open")
        sleep(3)
        send("Danach \(rig.stamp)", app)
        let byItself = try rig.anna.message(in: rig.room, containing: "Danach \(rig.stamp)", seconds: 20) != nil
        print("FailedSendUITests: the next message went out by itself: \(byItself)")
        if !byItself { XCTAssertEqual(waiting(app).count, 1, "the next message is not sent, and looks sent") }
        attach(app, "failed-then-next")
        failedMark(app).tap()
        let remove = app.buttons["Nachricht entfernen"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "no choice after a tap on the mark")
        remove.tap()
        XCTAssertNotNil(try rig.anna.message(in: rig.room, containing: "Danach \(rig.stamp)"), "the next message is not sent")
        XCTAssertNil(try rig.anna.message(in: rig.room, containing: "Abgelehnt \(rig.stamp)", seconds: 1), "the removed message was sent")
    }

    /// In a thread: the refused reply is not in its number, and it is still there with its mark
    /// after the app was closed and opened again.
    func testARefusedReplyIsNotCountedAndSurvivesARestart() throws {
        let rig = try RedDotsRig(self, room: "Abgelehnt im Faden")
        let root = try rig.anna.send("Faden \(rig.stamp)", in: rig.room)
        try rig.anna.send("Erste Antwort \(rig.stamp)", in: rig.room, thread: root)
        let place = ["IPHONEBLOG_START_THREAD": "\(rig.room)|\(root)"]
        var app = try launch(rig, place)
        XCTAssertTrue(app.staticTexts["1 Antwort"].waitForExistence(timeout: 60), "the thread does not say \"1 Antwort\"")

        try refuseSending()
        send("Abgelehnt \(rig.stamp)", app)
        try waitForRefusal()
        XCTAssertTrue(failedMark(app).waitForExistence(timeout: 10), "a refused reply looks sent")
        attach(app, "failed-thread")
        XCTAssertTrue(app.staticTexts["1 Antwort"].waitForExistence(timeout: 5), "the refused reply counts in the thread's number")

        app.terminate()
        app = try launch(rig, place)
        XCTAssertTrue(text(app, "Abgelehnt \(rig.stamp)").waitForExistence(timeout: 60), "the refused reply is gone after a restart")
        XCTAssertTrue(failedMark(app).waitForExistence(timeout: 15), "after a restart the refused reply looks sent")
        XCTAssertTrue(app.staticTexts["1 Antwort"].waitForExistence(timeout: 30), "after a restart the refused reply counts")
        attach(app, "failed-thread-after-restart")

        try gate("open")
        try retry(app)
        XCTAssertNotNil(try rig.anna.message(in: rig.room, containing: "Abgelehnt \(rig.stamp)"), "the retried reply did not reach the server")
        XCTAssertTrue(failedMark(app).waitForNonExistence(timeout: 15), "the mark stayed although the reply was sent")
        XCTAssertTrue(app.staticTexts["2 Antworten"].waitForExistence(timeout: 30), "the sent reply does not count")
    }

    /// Under an article, where the refused comment is the first one.
    func testARefusedCommentUnderAnArticle() throws {
        let rig = try RedDotsRig(self, room: "Abgelehnt im Artikel")
        let blog = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"])
        try? rig.anna.join(blog)
        try rig.member.join(blog)
        let root = try rig.anna.send("Artikel \(rig.stamp)", in: blog)
        let app = try launch(rig, ["IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_START_DISCUSSION": root,
                                   "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1", "IPHONEBLOG_BLOG_API": "\(fixture)/api"])
        try refuseSending()
        send("Kommentar \(rig.stamp)", app)
        try waitForRefusal()
        XCTAssertTrue(failedMark(app).waitForExistence(timeout: 10), "a refused comment looks sent")
        XCTAssertFalse(app.staticTexts["1 Antwort"].exists, "the refused comment counts")
        XCTAssertFalse(app.staticTexts["discussion.empty"].exists, "the empty note stands over the refused comment")
        attach(app, "failed-article")
        try gate("open")
        try retry(app)
        XCTAssertNotNil(try rig.anna.message(in: blog, containing: "Kommentar \(rig.stamp)"), "the retried comment did not reach the server")
        XCTAssertTrue(failedMark(app).waitForNonExistence(timeout: 15), "the mark stayed although the comment was sent")
    }

    func testARefusedPicture() throws {
        let rig = try RedDotsRig(self, room: "Abgelehntes Bild")
        try rig.anna.send("Schon da \(rig.stamp)", in: rig.room)
        let app = try launch(rig, ["IPHONEBLOG_START_ROOM": rig.room])
        app.pickLibraryPhoto()
        try refuseSending()
        sendButton(app).tap()
        try waitForRefusal(seconds: 60)
        XCTAssertTrue(failedMark(app).waitForExistence(timeout: 10), "a refused picture looks sent")
        attach(app, "failed-picture")
        XCTAssertEqual(try images(rig), 0, "the refused picture is on the server")
        try gate("open")
        try retry(app)
        XCTAssertTrue(waitUntil(timeout: 60) { (try? self.images(rig)) == 1 }, "the retried picture did not reach the server")
        XCTAssertTrue(failedMark(app).waitForNonExistence(timeout: 15), "the mark stayed although the picture was sent")
    }

    /// Refused, and then sent again while the network is gone: from there on it waits like any other
    /// message (ios#606), and goes out by itself, once, before the one written after it.
    func testARefusedMessageSentAgainWithoutANetworkGoesOutOnceAndInOrder() throws {
        let rig = try RedDotsRig(self, room: "Abgelehnt und Netz weg")
        try rig.anna.send("Schon da \(rig.stamp)", in: rig.room)
        // The fixture's gate refuses, and behind it lies the way to the server that the test cuts.
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        let app = try launch(rig, ["IPHONEBLOG_START_ROOM": rig.room], through: proxy)
        let mine = { (try? rig.anna.bodies(in: rig.room, from: rig.member.userID)) ?? ["no answer"] }

        try refuseSending()
        send("Erste \(rig.stamp)", app)
        try waitForRefusal()
        XCTAssertTrue(failedMark(app).waitForExistence(timeout: 10), "a refused message looks sent")
        send("Zweite \(rig.stamp)", app)
        try gate("open")
        proxy.cut()
        try retry(app)
        XCTAssertTrue(waitUntil(timeout: 20) { !self.failedMark(app).exists && self.waiting(app).count == 2 }, "the two do not wait for the network")
        assertStays(for: 40, "a message that waits for the network says it failed") { !self.failedMark(app).exists }
        XCTAssertEqual(waiting(app).count, 2, "a message that waits looks sent")
        attach(app, "failed-then-waiting")
        XCTAssertEqual(mine(), [], "something went out although the network is gone: this proves nothing")

        proxy.restore()
        let wanted = ["Erste \(rig.stamp)", "Zweite \(rig.stamp)"]
        XCTAssertTrue(waitUntil(timeout: 75) { mine() == wanted }, "on the server: \(mine())")
        assertStays(for: 10, "on the server: \(mine())") { mine() == wanted }
        XCTAssertFalse(failedMark(app).exists, "a sent message says it failed")
        XCTAssertEqual(waiting(app).count, 0, "a sent message still shows as being sent")
    }

    /// Written without a network, a message waits to be sent. That is no failure; that it goes out
    /// once the network is back: SendQueueUITests (ios#606).
    func testAMessageWrittenWithoutANetworkHasNotFailed() throws {
        let rig = try RedDotsRig(self, room: "Ohne Netz geschrieben")
        try hasReadThePostingNotice(rig)
        try rig.anna.send("Schon da \(rig.stamp)", in: rig.room)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        let app = rig.launch(inRoom: true, through: proxy)
        XCTAssertTrue(composer(app).waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(text(app, "Schon da \(rig.stamp)").waitForExistence(timeout: 30), "the room is empty")
        sleep(2)
        proxy.cut()
        send("Wartet \(rig.stamp)", app)
        XCTAssertTrue(text(app, "Wartet \(rig.stamp)").waitForExistence(timeout: 10), "the message does not show without a network")
        assertStays(for: 30, "a message that waits for the network says it failed") { !self.failedMark(app).exists }
        XCTAssertEqual(waiting(app).count, 1, "a message that waits looks sent")
        attach(app, "waiting-without-network")
    }

    // MARK: - Helpers

    /// Fresh: the proxy is set when the app builds its client.
    private func launch(_ rig: RedDotsRig, _ place: [String: String], through proxy: CuttableProxy? = nil,
                        arguments: [String] = []) throws -> XCUIApplication {
        try gate("open")
        try hasReadThePostingNotice(rig)
        let app = rig.launch(through: proxy, extra: place.merging(["IPHONEBLOG_START_HUB": "", "IPHONEBLOG_MATRIX_HTTP_PROXY": fixture]) { $1 },
                             arguments: arguments)
        if RedDotsRig.isPad, place["IPHONEBLOG_START_DISCUSSION"] != nil {
            // Signed in after its start, the wide window goes to the Mediathek once (Router.wide); the
            // discussion stays open in the Blog tab.
            let mediathek = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mediathek'")).firstMatch
            XCTAssertTrue(mediathek.waitForExistence(timeout: 120), "no wide window")
            sleep(2)
            app.buttons["Blog"].firstMatch.tap()
        }
        if RedDotsRig.isPad, place["IPHONEBLOG_START_THREAD"] != nil {
            // The wide window starts in the thread's room; its card there opens the thread beside it.
            let card = app.buttons.matching(identifier: "thread-row").firstMatch
            XCTAssertTrue(card.waitUntilHittable(timeout: 120), "no card of the thread in the room")
            card.tap()
            XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        }
        XCTAssertTrue(composer(app).waitUntilHittable(timeout: 120), "the composer takes no tap")
        sleep(2)
        return app
    }

    /// Else "Bevor du schreibst" stands before the member's first message, and holds it back.
    private func hasReadThePostingNotice(_ rig: RedDotsRig) throws {
        try rig.member.setAccountData("de.iphoneblog.posting_notice", ["acknowledged": true])
    }

    /// The thread's own where one is open: on a wide iPad its room stands beside it, with a field of its own.
    private func composer(_ app: XCUIApplication) -> XCUIElement {
        let thread = app.textViews["Antworten…"].firstMatch
        return RedDotsRig.isPad && thread.exists ? thread : app.textViews["room-message_composer"].firstMatch
    }

    private func sendButton(_ app: XCUIApplication) -> XCUIElement {
        let end = composer(app).frame.maxX, all = app.buttons.matching(identifier: "room-send_button")
        return all.allElementsBoundByIndex.min { abs($0.frame.midX - end) < abs($1.frame.midX - end) } ?? all.firstMatch
    }

    private func send(_ body: String, _ app: XCUIApplication) {
        composer(app).tap()
        composer(app).typeText(body)
        sendButton(app).tap()
        XCTAssertTrue(text(app, body).waitForExistence(timeout: 15), "the message does not show after sending")
    }

    private func failedMark(_ app: XCUIApplication) -> XCUIElement { app.buttons["row-send-failed"].firstMatch }

    /// The small circle below each own message that is not sent yet.
    private func waiting(_ app: XCUIApplication) -> XCUIElementQuery {
        app.images.matching(NSPredicate(format: "label IN {'Wird gesendet …', 'Sending…'}"))
    }

    private func retry(_ app: XCUIApplication) throws {
        failedMark(app).tap()
        let retry = app.buttons["Erneut versuchen"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), "no \"Erneut versuchen\" after a tap on the mark")
        retry.tap()
    }

    private func waitForRefusal(seconds: Int = 20) throws {
        for _ in 0..<seconds {
            if try refused() > refusedBefore { return }
            sleep(1)
        }
        XCTFail("the gate refused nothing: the message did not go through it")
    }

    private func refuseSending() throws { refusedBefore = try gate("fail")["refused"] as? Int ?? 0 }

    private func refused() throws -> Int { try gate("fail")["refused"] as? Int ?? 0 }

    private func images(_ rig: RedDotsRig) throws -> Int { try rig.anna.bodies(in: rig.room, from: rig.member.userID, type: "m.image").count }

    /// Sets the fixture proxy's gate for sent messages and returns its counts.
    @discardableResult
    private func gate(_ mode: String) throws -> [String: Any] {
        let url = try XCTUnwrap(URL(string: "\(fixture)/matrix-gate?mode=\(mode)"))
        let done = DispatchSemaphore(value: 0)
        var answer: Data?
        URLSession.shared.dataTask(with: url) { data, _, _ in answer = data; done.signal() }.resume()
        _ = done.wait(timeout: .now() + 10)
        let data = try XCTUnwrap(answer, "the fixture server did not answer /matrix-gate")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func text(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        // Not the composer, which holds the text until it is sent.
        app.textViews.matching(NSPredicate(format: "value CONTAINS %@ AND identifier != 'room-message_composer'", text)).firstMatch
    }
}
