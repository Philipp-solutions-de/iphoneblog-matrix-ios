import XCTest

/// A room the device has kept for a while shows its messages: its store holds an old part and a new one
/// with a gap between them, and the new one can hold nothing the room shows (replies in threads are
/// counted on their thread's card). At a larger text size, where fewer messages fill the screen.
final class LongAwayRoomUITests: NewestMessageTestCase {
    private static let size = "UICTContentSizeCategoryXXL"
    /// More than the app loads at once (50).
    private static let replies = 120

    /// Three visits, only replies in between: the newest message is older than all of them.
    func testOnlyRepliesSinceTheLastVisit() throws {
        let room = try makeRoom(readUpTo: Self.count)
        try see(room, Self.count, "first visit")
        for visit in 1...3 {
            try reply(room, to: visit)
            // The app is open elsewhere first, and keeps only the last of what came.
            if visit > 1 { startElsewhere() }
            try see(room, Self.count, "visit \(visit) after replies only")
        }
    }

    /// New messages, and more replies than one page behind them: the room opens at the first new one.
    func testNewMessagesBeforeManyReplies() throws {
        var room = try makeRoom(readUpTo: Self.count)
        try see(room, Self.count, "first visit")
        for visit in 1...2 {
            let first = room.ids.count + 1
            try room.write(6)
            try reply(room, to: visit)
            startElsewhere()
            let app = try open(room, Self.size)
            try check(app, room, shows: first, "visit \(visit), at the first new message")
            let jump = app.buttons["room.jumpToEnd"]
            if jump.exists { jump.tap() }
            try check(app, room, shows: room.ids.count, "visit \(visit), at the newest message")
            let newest = room.newest, id = room.id, me = room.me
            XCTAssertTrue(waitUntil(timeout: 30) { (try? me.receiptsCover(newest, in: id, thread: nil)) == true }, "no receipt for the newest message")
            app.terminate()
            try see(room, room.ids.count, "visit \(visit), opened again")
        }
    }

    /// Without a network the room shows what the device kept.
    func testFromTheDeviceAlone() throws {
        let room = try makeRoom(readUpTo: Self.count)
        let proxy = try CuttableProxy(to: room.me.base)
        addTeardownBlock { proxy.stop() }
        var app = try open(room, Self.size, through: proxy)
        try check(app, room, shows: Self.count, "with a network")
        app.terminate()
        proxy.cut()
        app = try open(room, Self.size, through: proxy)
        try check(app, room, shows: Self.count, "without a network")
        app.terminate()
    }

    private func see(_ room: Room, _ number: Int, _ when: String) throws {
        let app = try open(room, Self.size)
        try check(app, room, shows: number, when)
        app.terminate()
    }

    private func reply(_ room: Room, to visit: Int) throws {
        for n in 1...Self.replies { try room.other.send("Antwort \(visit) \(n)", in: room.id, thread: room.ids[visit]) }
    }

    /// The app syncs on another tab, without the room.
    private func startElsewhere() {
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "foryou", "IPHONEBLOG_READ_START": "1", "IPHONEBLOG_ROW_TRACE": trace.path],
                                 arguments: TestApp.german + ["-UIPreferredContentSizeCategoryName", Self.size], fresh: true)
        XCTAssertTrue(app.tab("Für dich").waitForExistence(timeout: 120), "not signed in")
        sleep(12) // the sync has no sign on this tab
        app.terminate()
    }
}
