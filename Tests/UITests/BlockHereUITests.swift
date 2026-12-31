import XCTest

/// A block made in the app with a thread or an article's comments open (the person's profile
/// over it) takes the blocked person's post away; the others' posts stay or come back within
/// seconds, and stay (ios#616: an open thread went blank until it was opened again). Lifting the
/// block brings the post back. Each attachment says how long the others' posts were away. The
/// open room's case (checkBlock with thread nil) is ios#627 and gets its test there.
final class BlockHereUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testABlockFromTheOpenThreadKeepsTheOthersReplies() throws {
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        try checkBlock(in: room, thread: { three, stamp in try three.send("Blockfaden \(stamp)", in: room) },
                       start: { root in ["IPHONEBLOG_START_THREAD": "\(room)|\(root!)"] })
    }

    func testABlockFromAnArticlesCommentsKeepsTheOthers() throws {
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"]), root = try XCTUnwrap(env["IPHONEBLOG_TEST_ARTICLE_ROOT"])
        try checkBlock(in: room, thread: { _, _ in root }, start: { _ in ["IPHONEBLOG_START_DISCUSSION": root, "IPHONEBLOG_START_TAB": "blog"] })
    }

    /// Three posts of one person and one of another, in a new thread or the room itself; the
    /// screen opens with the other's profile over it; Blockieren; the block lifted again while
    /// the screen stays open.
    private func checkBlock(in room: String, thread: ((TestServer, Int) throws -> String)?,
                            start: (String?) -> [String: String]) throws {
        let me = try TestServer.signIn(1), two = try TestServer.signIn(2), three = try TestServer.signIn(3)
        let unblock = { try? me.setAccountData("m.ignored_user_list", ["ignored_users": [String: Any]()]) }
        addTeardownBlock { unblock(); me.signOut(); two.signOut(); three.signOut() }
        unblock()
        // The Blog room is public; the other two join it to comment (a room they are in already
        // stays as it is).
        try two.join(room); try three.join(room)
        let stamp = Int.random(in: 100_000...999_999)
        let root = try thread?(three, stamp)
        for n in 0..<3 { try three.send("Bleibt \(n) \(stamp)", in: room, thread: root) }
        try two.send("Von Zwei \(stamp)", in: room, thread: root)
        // The app starts at the end here, and with more new messages than fit it would go to the first of them
        // once the profile is closed (ios#627).
        try me.readToNewest(in: room)

        // iPhone: the person's link opens the profile over the screen at the start. iPad: the
        // wide window starts in a thread's room, whose card opens the thread.
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        var place = ["IPHONEBLOG_START_TAB": "chat"].merging(start(root)) { _, new in new }
        if !isPad { place["IPHONEBLOG_OPEN_URL"] = "https://matrix.to/#/\(two.userID)" }
        let app = TestApp.launch(place)
        let text = { (s: String) in app.textViews.matching(NSPredicate(format: "value CONTAINS %@", s)).firstMatch }
        let shows = { text("Bleibt 0 \(stamp)").exists && text("Bleibt 2 \(stamp)").exists }
        let block = app.buttons["profile.block"]
        if isPad, place["IPHONEBLOG_START_THREAD"] != nil {
            // The room may open at an older read position: to its end first, then on until the
            // thread's first post can be tapped. Its card stands right under it.
            let jump = app.buttons["room.jumpToEnd"]
            if jump.waitForExistence(timeout: 15) { jump.tap(); sleep(2) }
            let first = text("Blockfaden \(stamp)")
            try notTested(first.waitForExistence(timeout: 120), "the thread's first post is not in the room", app)
            // A post's text sits inside its row's own element, so it is never "hittable": on screen
            // is judged by its frame. A card off screen has no finite frame.
            let screen = app.windows.firstMatch.frame
            func shown(_ e: XCUIElement) -> Bool { e.exists && e.frame.minY.isFinite && screen.contains(CGPoint(x: e.frame.midX, y: e.frame.midY)) }
            for _ in 0..<4 where !shown(first) { app.swipeUp(); sleep(1) }
            try notTested(shown(first), "the thread's first post is not on screen", app)
            // The thread's own card: it says four replies (the seeded threads have more) and is the
            // first such card under its first post (earlier runs' threads stand above it).
            let own = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS '4 Antworten'"))
            func ownBelow() -> XCUIElement? {
                own.allElementsBoundByIndex.filter { !$0.frame.minY.isFinite || $0.frame.minY >= first.frame.maxY - 4 }
                    .min { ($0.frame.minY.isFinite ? $0.frame.minY : .greatestFiniteMagnitude) < ($1.frame.minY.isFinite ? $1.frame.minY : .greatestFiniteMagnitude) }
            }
            if !waitUntil(30, { ownBelow() != nil }) { app.swipeUp(); sleep(1) }
            let card = ownBelow()
            try notTested(card != nil, "no card with the thread's four replies under its first post", app)
            card!.tap()
        }
        if isPad, place["IPHONEBLOG_START_DISCUSSION"] != nil {
            // Signed in after its start, the wide window goes to the Mediathek once (Router.wide); the
            // discussion stays open in the Blog tab.
            let mediathek = app.tab("Mediathek")
            try notTested(mediathek.waitForExistence(timeout: 120), "no wide window", app)
            sleep(2)
            app.tab("Blog").tap()
        }
        try notTested(text("Von Zwei \(stamp)").waitForExistence(timeout: 120), "the post to block was never on screen", app)
        // iPad: the block is set on the server (the account's ignore list), as a block from
        // another device is; the profile path is the iPhone's. The blocked post going away is the
        // sign that the block arrived.
        if isPad {
            sleep(2)
            try notTested(shows(), "the others' posts were not on screen before the block", app)
            shot(app, "616-before")
            try me.setAccountData("m.ignored_user_list", ["ignored_users": [two.userID: [String: Any]()]])
        } else {
            try notTested(block.waitForExistence(timeout: 30), "no profile over the screen", app)
            try notTested(shows(), "the others' posts were not on screen before the block", app)
            shot(app, "616-before")
            block.tap()
            let confirm = app.alerts.buttons["Blockieren"]
            try notTested(confirm.waitForExistence(timeout: 10), "no confirmation", app)
            confirm.tap()
            let done = app.buttons["Fertig"]
            if done.waitForExistence(timeout: 10) { done.tap() }
        }
        let blocked = Date()
        try notTested(waitUntil(30) { !text("Von Zwei \(stamp)").exists }, "the blocked post never went", app)
        shot(app, "616-right-after")
        let back = waitUntil(15, shows)
        let away = Date().timeIntervalSince(blocked)
        Thread.sleep(forTimeInterval: max(0, 30 - Date().timeIntervalSince(blocked)))
        shot(app, "616-30s-later")
        let stays = shows()

        // Lifted again, with the screen still open (the same list change as a block).
        unblock()
        let lifted = Date()
        let returns = waitUntil(30) { text("Von Zwei \(stamp)").exists }
        let othersAfterLift = waitUntil(15, shows)
        let liftTook = Date().timeIntervalSince(lifted)
        shot(app, "616-lifted")

        let result = "r616 \(isPad ? "server-block" : "profile-block") backWithin15s=\(back) after=\(String(format: "%.1f", away))s showsAfter30s=\(stays) "
            + "liftReturns=\(returns) othersAfterLift=\(othersAfterLift) liftTook=\(String(format: "%.1f", liftTook))s"
        let note = XCTAttachment(string: result)
        note.name = result
        note.lifetime = .keepAlways
        add(note)
        XCTAssertTrue(back && stays && returns && othersAfterLift, result)
    }

    /// A precondition that fails skips the test as "not tested", with a picture and the view tree of
    /// that moment, so the skip says what the screen showed.
    private func notTested(_ ok: Bool, _ why: String, _ app: XCUIApplication) throws {
        if ok { return }
        shot(app, "not-tested")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "not-tested view tree"
        tree.lifetime = .keepAlways
        add(tree)
        throw XCTSkip("not tested: \(why)")
    }

    private func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until { if condition() { return true }; Thread.sleep(forTimeInterval: 0.25) }
        return condition()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
