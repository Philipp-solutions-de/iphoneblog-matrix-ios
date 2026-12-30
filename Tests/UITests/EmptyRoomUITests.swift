import XCTest

/// A room that shows no message says so and offers "Neu laden"; one nobody wrote in says that. Neither
/// comes while a room loads slowly, or without a network over the messages the device has (hub#251).
final class EmptyRoomUITests: NewestMessageTestCase {
    private static let size = "UICTContentSizeCategoryL"

    private func launch(_ roomID: String, broken: String? = nil, dark: Bool = false, through proxy: CuttableProxy? = nil) -> XCUIApplication {
        var place = ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": roomID, "IPHONEBLOG_READ_START": "1", "IPHONEBLOG_ROW_TRACE": trace.path]
        if let broken { place["IPHONEBLOG_EMPTY_ROOM"] = broken }
        if dark { place["IPHONEBLOG_APPEARANCE"] = "dark" }
        if let proxy { place["IPHONEBLOG_HOMESERVER"] = proxy.url }
        trace.clear()
        let app = TestApp.launch(place, arguments: TestApp.german + ["-UIPreferredContentSizeCategoryName", Self.size], fresh: true)
        XCTAssertTrue(app.textViews["room-message_composer"].waitForExistence(timeout: 120), "the room did not open; \(trace.lists())")
        return app
    }

    /// The list stands away from its messages. "Neu laden" lays it out anew, and the log says so.
    func testNeuLadenBringsTheMessagesBack() throws {
        let room = try makeRoom(readUpTo: Self.count)
        for dark in [false, true] {
            let app = launch(room.id, broken: "once", dark: dark)
            let notice = app.staticTexts["room.showsNothing"], reload = app.buttons["room.reload"]
            XCTAssertTrue(notice.waitForExistence(timeout: 40), "the room is empty and does not say so; \(trace.lists())")
            XCTAssertEqual(notice.label, "Hier werden gerade keine Nachrichten angezeigt.")
            attach(app, "empty-room-\(dark ? "dark" : "light")")
            reload.tap()
            try check(app, room, shows: Self.count, "after Neu laden")
            XCTAssertFalse(notice.exists, "the notice stays over the messages")
            app.terminate()
        }
        // Under Ich the whole log can be read before it is sent.
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "me"], fresh: true)
        let about = app.buttons["me.page.about"], row = app.buttons["me.log"], text = app.staticTexts["log.text"]
        XCTAssertTrue(about.waitForExistence(timeout: 60), "no Über die App")
        for _ in 0..<4 where !about.isHittable { app.swipeUp() }
        about.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no Protokoll teilen")
        row.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 10), "no log")
        attach(app, "log")
        XCTAssertTrue(text.label.contains("Raum zeigt keine Nachrichten") && text.label.contains("neu ausgelegt hat geholfen"), text.label)
        for secret in [room.id, room.newest, "\(Self.word) ", "Schriftgröße", room.me.userID] {
            XCTAssertFalse(text.label.contains(secret), "\(secret) is in the log")
        }
        XCTAssertTrue(app.buttons["log.share"].exists, "no Teilen")
    }

    /// The room's own timeline shows nothing however often it is laid out: the newest message comes from the server.
    func testNeuLadenAsksTheServer() throws {
        let room = try makeRoom(readUpTo: Self.count)
        let app = launch(room.id, broken: "live")
        let reload = app.buttons["room.reload"]
        XCTAssertTrue(reload.waitForExistence(timeout: 40), "the room is empty and does not say so; \(trace.lists())")
        reload.tap()
        try check(app, room, shows: Self.count, "after Neu laden")
        sleep(8) // it does not go back to the timeline that shows nothing
        try check(app, room, shows: Self.count, "a while after Neu laden")
        XCTAssertFalse(reload.exists, "the notice is back")
    }

    func testNobodyHasWritten() throws {
        let me = try TestServer.signIn(1)
        addTeardownBlock { me.signOut() }
        let stamp = Int(Date().timeIntervalSince1970), space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom("Leer \(stamp)")
        try me.addChild(room, toSpace: space, order: "z\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
        let app = launch(room)
        XCTAssertTrue(app.staticTexts["room.empty"].waitForExistence(timeout: 40), "a room nobody wrote in does not say so; \(trace.lists())")
        XCTAssertFalse(app.buttons["room.reload"].exists, "Neu laden in a room with nothing to load")
        attach(app, "nobody-has-written")
    }

    /// The first page takes twelve seconds.
    func testNothingIsSaidWhileItLoadsSlowly() throws {
        let room = try makeRoom(readUpTo: Self.count)
        let proxy = try makeProxy(to: room.me)
        proxy.delay("/messages", by: 12)
        proxy.delay("/context/", by: 12)
        let app = launch(room.id, through: proxy)
        XCTAssertFalse(app.staticTexts["room.showsNothing"].waitForExistence(timeout: 25), "the notice came while the room loaded; \(trace.lists())")
        XCTAssertFalse(app.staticTexts["room.empty"].exists, "said to be empty while it loaded")
        try check(app, room, shows: Self.count, "loaded slowly")
    }

    func testNothingIsSaidWithoutANetworkOverMessages() throws {
        let room = try makeRoom(readUpTo: Self.count)
        let proxy = try makeProxy(to: room.me)
        var app = launch(room.id, through: proxy)
        try check(app, room, shows: Self.count, "with a network")
        app.terminate()
        proxy.cut()
        app = launch(room.id, through: proxy)
        XCTAssertFalse(app.staticTexts["room.showsNothing"].waitForExistence(timeout: 15), "the notice came over messages the device has; \(trace.lists())")
        try check(app, room, shows: Self.count, "without a network")
    }
}
