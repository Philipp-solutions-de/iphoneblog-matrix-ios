import XCTest

/// ios#560: without a connection, a thread the phone already has showed only the spinner for 30
/// seconds and more. It shows the replies the phone has, and the rest once the network is back.
final class OfflineThreadUITests: XCTestCase {
    private func text(_ n: Int, _ rig: RedDotsRig) -> String { String(format: "Funkloch Antwort %02d %d", n, rig.stamp) }

    func testAThreadThePhoneHasOpensWithoutANetwork() throws {
        let rig = try RedDotsRig(self, room: "Faden ohne Netz")
        let root = try rig.anna.send("Faden ohne Netz \(rig.stamp)", in: rig.room)
        for n in 1...5 {
            try rig.anna.send(text(n, rig), in: rig.room, mention: n == 5 ? rig.member.userID : nil, thread: root)
        }
        // The iPad shows a thread beside Für dich, with no way back: a second thread takes its place.
        let other = try rig.anna.send("Anderer Faden \(rig.stamp)", in: rig.room)
        try rig.anna.send("Anderswo \(rig.stamp)", in: rig.room, mention: rig.member.userID, thread: other)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        let app = rig.launch(through: proxy, extra: ["IPHONEBLOG_START_TAB": "foryou"])
        let entry = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@", text(5, rig))).firstMatch
        let otherEntry = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@", "Anderswo \(rig.stamp)")).firstMatch

        // Read once with a network: the phone has the thread.
        XCTAssertTrue(entry.waitForExistence(timeout: 120), "the thread is not in Für dich")
        entry.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(5, rig), app) }, "the thread did not open with a network")
        if RedDotsRig.isPad {
            XCTAssertTrue(otherEntry.waitForExistence(timeout: 30), "the second thread is not in Für dich")
            otherEntry.tap()
            XCTAssertTrue(waitUntil(timeout: 30) { !RedDotsRig.isOnScreen(self.text(5, rig), app) }, "the first thread did not close")
        } else {
            app.tapBack()
        }
        // A new mention keeps it in Für dich, and the phone gets it before the network goes.
        try rig.anna.send(text(6, rig), in: rig.room, mention: rig.member.userID, thread: root)
        let updated = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@", text(6, rig))).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 60), "the new reply did not reach the phone")

        // Away for a while, back without a network.
        XCUIDevice.shared.press(.home)
        sleep(20)
        app.activate()
        proxy.cut()
        XCTAssertTrue(updated.waitForExistence(timeout: 30), "the thread left Für dich")
        let opened = Date()
        updated.tap()
        let shows = waitUntil(timeout: 10) { RedDotsRig.isOnScreen(self.text(6, rig), app) }
        attach(app, "offline-thread")
        XCTAssertTrue(shows, "without a network the thread shows no replies after 10 s")
        print("OfflineThreadUITests: replies after \(String(format: "%.1f", Date().timeIntervalSince(opened))) s")

        // What came while the network was gone shows once it is back.
        try rig.anna.send(text(7, rig), in: rig.room, thread: root)
        proxy.restore()
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isOnScreen(self.text(7, rig), app) }, "the reply written meanwhile does not load once the network is back")
    }

    /// After a restart without a network, from its card in the room: a card stands under a thread's
    /// root only, so the thread opens with what the phone has, with nothing to ask the server first.
    func testAfterARestartWithoutANetworkAThreadOpensFromItsCard() throws {
        let rig = try RedDotsRig(self, room: "Neustart ohne Netz")
        let root = try rig.anna.send("Neustart Faden \(rig.stamp)", in: rig.room)
        for n in 1...3 { try rig.anna.send(text(n, rig), in: rig.room, thread: root) }
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        var app = rig.launch(through: proxy)
        var card = threadCard(rig, app)
        XCTAssertTrue(card.waitForExistence(timeout: 60), "no thread card in the room")
        card.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(3, rig), app) }, "the thread did not open with a network")
        sleep(3)

        app.terminate()
        proxy.cut()
        app = rig.launch(through: proxy)
        card = threadCard(rig, app)
        XCTAssertTrue(card.waitForExistence(timeout: 60), "without a network the room shows no thread card after a restart")
        card.tap()
        let shows = waitUntil(timeout: 10) { RedDotsRig.isOnScreen(self.text(3, rig), app) }
        attach(app, "offline-thread-after-restart")
        XCTAssertTrue(shows, "after a restart without a network the thread shows no replies after 10 s")
    }

    /// After a restart without a network "Threads" is there and lists what the phone knows, and the
    /// rest comes by itself with the network (ios#596).
    func testAfterARestartWithoutANetworkThreadsAreListed() throws {
        let rig = try RedDotsRig(self, room: "Liste ohne Netz")
        let title = "Bekannter Faden \(rig.stamp)"
        let root = try rig.anna.send(title, in: rig.room)
        for n in 1...3 { try rig.anna.send(text(n, rig), in: rig.room, thread: root) }
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        var app = rig.launch(through: proxy)
        XCTAssertTrue(rig.threadsEntry(app).waitForExistence(timeout: 60), "no way to Threads with a network")
        rig.threadsEntry(app).tap()
        XCTAssertTrue(row(title, app).waitForExistence(timeout: 60), "the thread is not listed with a network")
        sleep(2)

        app.terminate()
        proxy.cut()
        app = rig.launch(through: proxy)
        let entry = rig.threadsEntry(app)
        XCTAssertTrue(entry.waitForExistence(timeout: 60), "after a restart without a network there is no way to Threads")
        attach(app, "offline-threads-entry")
        entry.tap()
        XCTAssertTrue(row(title, app).waitForExistence(timeout: 15), "after a restart without a network the thread is not listed")
        XCTAssertFalse(app.descendants(matching: .any)["threads.noConnection"].exists)
        attach(app, "offline-threads-list")

        let later = "Neuer Faden \(rig.stamp)"
        try rig.anna.send("Antwort", in: rig.room, thread: rig.anna.send(later, in: rig.room))
        proxy.restore()
        XCTAssertTrue(row(later, app).waitForExistence(timeout: 90), "the list does not fill once the network is back")
        XCTAssertTrue(row(title, app).exists, "the thread left the list when the network came back")
        attach(app, "offline-threads-back")
    }

    /// The access to a room ended while the phone was off: its rows go with the first contact, and are
    /// not back after the next start without a network. The other room's stay.
    func testRowsOfARoomWithoutAccessGoWithTheFirstContact() throws {
        let rig = try RedDotsRig(self, room: "Zugang weg")
        let other = try rig.anotherRoom(self, "Zugang bleibt")
        let gone = "Faden ohne Zugang \(rig.stamp)", stays = "Faden mit Zugang \(rig.stamp)"
        for (title, room) in [(gone, rig.room), (stays, other.id)] {
            try rig.anna.send("Antwort", in: room, thread: rig.anna.send(title, in: room))
        }
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        var app = rig.launch(through: proxy)
        XCTAssertTrue(rig.threadsEntry(app).waitForExistence(timeout: 60), "no way to Threads with a network")
        rig.threadsEntry(app).tap()
        for title in [gone, stays] { XCTAssertTrue(row(title, app).waitForExistence(timeout: 60), "\(title) is not listed with a network") }
        sleep(2)

        app.terminate()
        proxy.cut()
        let tester = try TestServer.signIn(1)
        addTeardownBlock { tester.signOut() }
        // Out of #one first: the app joins the rooms #one lists.
        try tester.removeChild(rig.room, fromSpace: tester.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost"))
        try tester.kick(rig.member.userID, from: rig.room)
        app = rig.launch(through: proxy)
        XCTAssertTrue(rig.threadsEntry(app).waitForExistence(timeout: 60), "after a restart without a network there is no way to Threads")
        rig.threadsEntry(app).tap()
        XCTAssertTrue(row(gone, app).waitForExistence(timeout: 15), "without a network the phone cannot know, and lists what it has")
        proxy.restore()
        XCTAssertTrue(waitUntil(timeout: 90) { !self.row(gone, app).exists }, "the room is gone, and its thread is still listed")
        XCTAssertTrue(row(stays, app).waitForExistence(timeout: 30), "the other room's thread went too")
        attach(app, "offline-threads-no-access")
        sleep(2)

        app.terminate()
        proxy.cut()
        app = rig.launch(through: proxy)
        XCTAssertTrue(rig.threadsEntry(app).waitForExistence(timeout: 60), "no way to Threads after the second restart")
        rig.threadsEntry(app).tap()
        XCTAssertTrue(row(stays, app).waitForExistence(timeout: 15), "the other room's thread is not kept")
        XCTAssertFalse(row(gone, app).exists, "the phone still keeps the thread of the room without access")
    }

    /// A phone that knows no thread says why the list is empty. On the iPhone there is no way to the
    /// list then.
    func testWithoutANetworkAndWithoutKnownThreadsTheListSaysSo() throws {
        try XCTSkipUnless(RedDotsRig.isPad, "the iPhone's tile comes with the first thread")
        let rig = try RedDotsRig(self, room: "Leer ohne Netz")
        let title = "Spaeter Faden \(rig.stamp)"
        try rig.anna.send("Antwort", in: rig.room, thread: rig.anna.send(title, in: rig.room))
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        var app = rig.launch(through: proxy)
        XCTAssertTrue(rig.roomEntry(app).waitForExistence(timeout: 60), "the room did not sync")
        app.terminate()
        proxy.cut()
        app = rig.launch(through: proxy, extra: ["IPHONEBLOG_NO_KEPT_THREADS": "1", "IPHONEBLOG_CONNECTION": "offline"])
        XCTAssertTrue(rig.threadsEntry(app).waitForExistence(timeout: 60), "no Threads tab")
        rig.threadsEntry(app).tap()
        XCTAssertTrue(app.staticTexts["Die Threads laden, sobald das Netz wieder da ist."].waitForExistence(timeout: 15), "the empty list does not say why")
        attach(app, "offline-threads-none")
        proxy.restore()
        XCTAssertTrue(row(title, app).waitForExistence(timeout: 90), "the list does not fill once the network is back")
    }

    private func row(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    /// The thread's card in its room, opened from the room list. On the iPad the connection banner
    /// lies over the room's last message and its card, so there the root's "Im Thread antworten"
    /// button on its name line, which ChatKit opens the same way.
    private func threadCard(_ rig: RedDotsRig, _ app: XCUIApplication) -> XCUIElement {
        let room = rig.roomEntry(app)
        if room.waitForExistence(timeout: 60) { room.tap() }
        return app.buttons.matching(identifier: RedDotsRig.isPad ? "row-thread" : "thread-row").firstMatch
    }
}
