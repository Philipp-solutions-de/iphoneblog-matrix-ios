import XCTest

/// "1 Thread mit Neuem" at the top of a room stands below the room's bar, with a gap, not
/// partly under it (hub#221: on an iPhone 15, build 1119, it lay about 7 pt under the #one room
/// bar). "Zum ersten Neuen" uses the same place. A room of its own in #one.
final class RoomButtonsUITests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    func testThreadsWithNewsStandsBelowTheRoomBar() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2)
        addTeardownBlock { [me, anna].forEach { $0.signOut() } }
        let stamp = Int(Date().timeIntervalSince1970)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let name = "Knopftest \(stamp)"
        let room = try me.createRoom(name)
        try me.addChild(room, toSpace: space, order: "z\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
        try anna.join(room)
        // The room read to its end, a thread under it with a reply the member has not read.
        let root = try anna.send("Fadenstart \(stamp)", in: room)
        try me.readReceipt(root, in: room, thread: "main")
        try anna.send("Eine Antwort für dich", in: room, mention: me.userID, thread: root)

        for appearance in ["light", "dark"] {
            let app = launch(room: room, appearance: appearance)
            defer { app.terminate() }
            try checkButton(app, room: name, appearance: appearance)
        }
    }

    private func checkButton(_ app: XCUIApplication, room name: String, appearance: String) throws {
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        let composer = app.textViews.matching(NSPredicate(format: "placeholderValue CONTAINS %@ OR label CONTAINS %@", name, name)).firstMatch
        if app.windows.firstMatch.frame.width > 700, !composer.waitForExistence(timeout: 10) {
            // The iPad's Foyer can open its first room (#Allgemein) instead of the start room
            // (package 17's run, twice; ios#592): the test then taps its own in the list.
            // The new room stands last ("z…"), below the rows on screen, and a list gives no element
            // for a row out of sight: the Foyer's column is scrolled to it.
            let entry = app.descendants(matching: .any)["foyer.room.\(name)"].firstMatch
            let first = app.descendants(matching: .any)["foyer.room.Allgemein"].firstMatch
            let x = first.exists ? first.frame.midX / app.windows.firstMatch.frame.width : 0.12
            for _ in 0..<12 where !entry.waitForExistence(timeout: 5) {
                app.windows.firstMatch.coordinate(withNormalizedOffset: .init(dx: x, dy: 0.8))
                    .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: .init(dx: x, dy: 0.35)))
            }
            XCTAssertTrue(entry.waitForExistence(timeout: 10), "another room opened, and the new room is not in the Foyer")
            entry.tap()
            XCTAssertTrue(composer.waitForExistence(timeout: 30), "\(name) did not open from the Foyer")
        }
        let button = app.buttons["room.threadsWithNews"]
        XCTAssertTrue(button.waitForExistence(timeout: 60), "no \"Thread mit Neuem\" at the top of the room")
        XCTAssertEqual(button.label, "1 Thread mit Neuem")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "room-threads-with-news-\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")-\(appearance)"
        shot.lifetime = .keepAlways
        add(shot)

        // Everything that makes up the bar over the button: the #one room bar on iPhone, a
        // navigation bar where there is one; on iPad, where the room has no bar of its own in the
        // Foyer's card, the app's tabs at the top.
        let frame = button.frame
        let bars = [app.buttons["one.roomBar.back"], app.descendants(matching: .any)["one.roomBar"], app.buttons["Foyer"].firstMatch]
            + app.navigationBars.allElementsBoundByIndex
        let barBottom = bars.filter { $0.exists && !$0.frame.isEmpty && $0.frame.minY < frame.minY + 1 }
            .map(\.frame.maxY).max() ?? 0
        XCTContext.runActivity(named: "button \(frame), bar to \(barBottom)") { _ in }
        XCTAssertGreaterThan(barBottom, 0, "no bar found over the room")
        XCTAssertGreaterThanOrEqual(frame.minY, barBottom + 4,
                                    "\"Thread mit Neuem\" at \(frame) lies under the room bar (to \(barBottom))")
    }

    private func launch(room: String, appearance: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
            "IPHONEBLOG_APPEARANCE": appearance,
            "IPHONEBLOG_HOMESERVER": env["IPHONEBLOG_TEST_HOMESERVER"] ?? "",
            "IPHONEBLOG_DEV_USER": env["IPHONEBLOG_TEST_USER"] ?? "", "IPHONEBLOG_DEV_PASSWORD": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "", "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        return SharedApp.launch(app)
    }
}
