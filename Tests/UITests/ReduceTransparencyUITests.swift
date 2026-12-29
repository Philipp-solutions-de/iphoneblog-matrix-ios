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
        var room = try makeRoom(readUpTo: Self.count)
        let root = room.newest
        let replies = try (1...16).map { try room.other.send("Antwort \($0) \(room.stamp)", in: room.id, thread: root) }
        try room.me.readReceipt(replies[replies.count - 1], in: room.id, thread: root)
        room.ids = replies
        let app = try open(room, size, thread: root)
        try check(app, room, shows: replies.count, "thread")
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
            attach(app, name)
            let frame = message.frame.intersection(app.windows.firstMatch.frame)
            XCTAssertTrue(isDrawn(frame, app.screenshot().image, app), "\(name): the message is said to be at \(frame), but nothing is drawn there")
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
