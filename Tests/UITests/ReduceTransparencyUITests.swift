import XCTest

/// Rooms, threads and lists show their messages with "Transparenz reduzieren" on (Bedienungshilfen ›
/// Anzeige & Textgröße). The edge effect iOS 26 puts over a list turned opaque there and covered every
/// message of a room. The app and XCUITest both said they were on screen: only the picture tells.
final class ReduceTransparencyUITests: NewestMessageTestCase {
    private let size = "UICTContentSizeCategoryL"

    override func setUpWithError() throws {
        try super.setUpWithError()
        addTeardownBlock { @MainActor in
            XCUIDevice.shared.appearance = .light
            if RedDotsRig.isPad { XCUIDevice.shared.orientation = .portrait }
            try Self.reduceTransparency(false)
        }
        try Self.reduceTransparency(true)
    }

    func testRoomInLight() throws { try showsRoom(.light) }
    func testRoomInDark() throws { try showsRoom(.dark) }

    private func showsRoom(_ appearance: XCUIDevice.Appearance) throws {
        XCUIDevice.shared.appearance = appearance
        let room = try makeRoom(readUpTo: 15)
        let app = try open(room, size)
        try check(app, room, shows: 16, "room with news")
        let jump = app.buttons["room.jumpToEnd"]
        if jump.waitForExistence(timeout: 10) { jump.tap() }
        try check(app, room, shows: Self.count, "room at its end")
        app.terminate()
    }

    /// The setting changes while the room is open.
    func testSwitchedOnInTheRoom() throws {
        try Self.reduceTransparency(false)
        let room = try makeRoom(readUpTo: Self.count)
        let app = try open(room, size)
        try check(app, room, shows: Self.count, "before")
        try Self.reduceTransparency(true)
        sleep(3)
        try check(app, room, shows: Self.count, "switched on")
        app.terminate()
    }

    func testThread() throws {
        let room = try makeRoom(readUpTo: Self.count), thread = try addThread(to: room)
        let app = try open(thread, size, thread: room.newest)
        try check(app, thread, shows: thread.ids.count, "thread")
        app.terminate()
    }

    /// A read thread under the room's newest message.
    private func addThread(to room: Room) throws -> Room {
        var thread = room
        thread.ids = try (1...16).map { try room.other.send("Antwort \($0) \(room.stamp)", in: room.id, thread: room.newest) }
        try room.me.readReceipt(thread.newest, in: room.id, thread: room.newest)
        return thread
    }

    func testThreadBesideItsRoomOnAnIPad() throws {
        try XCTSkipUnless(RedDotsRig.isPad, "an iPad on its side")
        XCUIDevice.shared.orientation = .landscapeLeft
        let room = try makeRoom(readUpTo: Self.count), thread = try addThread(to: room)
        let app = try open(thread, size, thread: room.newest)
        XCTAssertEqual(app.textViews.matching(identifier: "room-message_composer").count, 2, "the thread does not stand beside its room")
        try check(app, thread, shows: thread.ids.count, "thread beside its room")
        try check(app, room, shows: Self.count, besideThread: true, "room beside its thread")
        app.terminate()
    }

    /// A conversation of two (hub#234), against `DirectMessagesStub`.
    func testConversation() throws {
        try XCTSkipUnless(Brand.directMessages, "built without direct messages")
        let rig = try RedDotsRig(self, room: "Direkt")
        try rig.member.readToNewest(in: rig.room)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        let stub = DirectMessagesStub(rig, enabled: true)
        stub.attach(to: proxy)
        let id = try stub.haveConversation("Magst du mir von deinem Garten erzählen?")
        var talk = Room(id: id, stamp: rig.stamp, ids: [], me: rig.member, other: rig.anna)
        try talk.write(Self.count)
        try rig.member.readToNewest(in: id, isPrivate: true)
        trace.clear()
        let app = rig.launch(through: proxy, extra: ["IPHONEBLOG_START_PROFILE": rig.anna.userID, "IPHONEBLOG_ROW_TRACE": trace.path])
        let enter = app.buttons["profile.dm.open"]
        XCTAssertTrue(enter.waitForExistence(timeout: 120), "no way into the conversation on the profile")
        enter.tap()
        XCTAssertTrue(app.textViews["room-message_composer"].waitForExistence(timeout: 60), "the conversation does not open")
        try check(app, talk, shows: Self.count, "conversation")
        app.terminate()
    }

    /// "Aufholen" and the list of "Für dich".
    func testCatchUpAndForYou() throws {
        let rig = try RedDotsRig(self, room: "Klar")
        let text = "Neu im Raum \(rig.stamp)"
        try rig.anna.send(text, in: rig.room, mention: rig.member.userID)
        for (name, place) in [("catch-up", ["IPHONEBLOG_START_CATCHUP": "1"]), ("for you", ["IPHONEBLOG_START_TAB": "foryou"])] {
            let app = rig.launch(extra: place)
            let message = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            XCTAssertTrue(message.waitForExistence(timeout: 120), "\(name): the message is not there")
            sleep(3)
            let picture = Self.screen()
            keep(picture, name)
            let frame = message.frame.intersection(app.windows.firstMatch.frame)
            XCTAssertTrue(isDrawn(frame, picture), "\(name): the message is said to be at \(frame), but nothing is drawn there")
            app.terminate()
        }
    }

    /// The switch in Settings, thrown from here: a simulator has no command for it (`simctl ui` knows
    /// contrast and text size only). The setter is the system's own, in the test runner, not in the app.
    private static func reduceTransparency(_ on: Bool) throws {
        typealias Setter = @convention(c) (UInt8) -> Void
        let library = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), "no libAccessibility")
        let symbol = try XCTUnwrap(dlsym(library, "_AXSSetEnhanceBackgroundContrastEnabled"), "no setter for Reduce Transparency")
        unsafeBitCast(symbol, to: Setter.self)(on ? 1 : 0)
        let deadline = Date().addingTimeInterval(10)
        while UIAccessibility.isReduceTransparencyEnabled != on, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertEqual(UIAccessibility.isReduceTransparencyEnabled, on, "Reduce Transparency could not be switched")
        // The simulator writes it down a little later. Shut down before that, it would start with the old value.
        guard !on, let home = ProcessInfo.processInfo.environment["SIMULATOR_SHARED_RESOURCES_DIRECTORY"] else { return }
        let file = home + "/Library/Preferences/com.apple.Accessibility.plist", latest = Date().addingTimeInterval(20)
        repeat { sleep(1) } while NSDictionary(contentsOfFile: file)?["EnhancedBackgroundContrastEnabled"] as? Bool == true && Date() < latest
    }
}
