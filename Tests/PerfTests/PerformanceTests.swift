import XCTest

/// **Throwaway, never merge.** One test for two versions of the app: where does the time go when the
/// long thread opens? The same file goes over each version's own PerformanceTests.swift.
final class PerformanceTests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    /// Where the app writes its frame totals: scripts/perf.sh passes a path under build/.
    private var statsPath: String {
        env["IPHONEBLOG_PERF_STATS"] ?? NSTemporaryDirectory() + "perf-stats.json"
    }

    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8796" }

    private func app(member: Bool = true) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_BLOG_WEB": "\(fixture)/blog/?app=1",
            "IPHONEBLOG_BLOG_API": "\(fixture)/api",
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            // The frame-rate readout, whose totals HitchMetric reads from this file.
            "IPHONEBLOG_FPS": "1",
            "IPHONEBLOG_PERF_STATS": statsPath,
        ]
        if member {
            guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
                  let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
                throw XCTSkip("no test homeserver configured (scripts/perf.sh)")
            }
            app.launchEnvironment.merge([
                "IPHONEBLOG_HOMESERVER": server,
                "IPHONEBLOG_DEV_USER": user,
                "IPHONEBLOG_DEV_PASSWORD": password,
                "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
                "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
                "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
            ]) { _, new in new }
        } else {
            app.launchEnvironment["IPHONEBLOG_SIGNED_OUT"] = "1"
        }
        return app
    }

    private func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// The app's own totals (FrameRateOverlay): seconds its screen clock ran, and frames it got.
    /// Time without frames is time something held the app's main thread.
    private func lost() -> Double? {
        guard let data = FileManager.default.contents(atPath: statsPath),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Double],
              let seconds = o["seconds"], let frames = o["frames"] else { return nil }
        return seconds - frames / 60
    }

    private func step(_ kind: String, _ n: Int, _ values: [(String, Double)]) {
        print("PERF-STEP \(kind) \(n) " + values.map { "\($0.0)=\(String(format: "%.3f", $0.1))" }.joined(separator: " "))
    }

    func testOpenThread() throws {
        let app = try app()
        launchSignedIn(app)
        let list = try openOneChat(app)
        let row = try threadSummary(app, in: list)
        let send = app.buttons["room-send_button"]

        // Once outside the measurement, and to learn which back button this version has: the thread's
        // own, or the navigation bar's.
        row.tap()
        let own = app.buttons["thread.back"]
        _ = send.waitForExistence(timeout: 20)
        let back = own.waitForExistence(timeout: 10) ? own : app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.exists, "no way back out of the thread")
        print("PERF-STEP back \(back.debugDescription.contains("thread.back") ? "own" : "bar")")
        back.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 20), "not back in the room")

        // 1. The steps of testOpenThread, each on the clock.
        for n in 0..<4 {
            let t0 = now()
            row.tap()
            let t1 = now()
            _ = send.waitForExistence(timeout: 20)
            let t2 = now()
            XCTAssertTrue(back.waitForExistence(timeout: 20), "thread did not open")
            let t3 = now()
            back.tap()
            let t4 = now()
            XCTAssertTrue(row.waitForExistence(timeout: 20), "not back in the room")
            let t5 = now()
            step("clock", n, [("tap", t1 - t0), ("send", t2 - t1), ("back", t3 - t2), ("backtap", t4 - t3), ("return", t5 - t4), ("total", t5 - t0)])
        }

        // 2. What one look at the app costs, with nothing going on.
        func looks(_ place: String) {
            Thread.sleep(forTimeInterval: 2)
            for n in 0..<3 {
                let t = now()
                _ = app.buttons["no-such-button"].exists
                step("look_" + place, n, [("s", now() - t)])
            }
        }
        looks("room")
        row.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 20), "thread did not open")
        looks("thread")
        back.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 20), "not back in the room")

        // 3. The app alone: a tap by screen coordinates, then six seconds without a single look at
        // the app. Only the app's own file is read.
        for n in 0..<5 {
            let frame = row.frame
            let spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
            Thread.sleep(forTimeInterval: 2)
            guard let before = lost() else { XCTFail("the app writes no frame totals"); return }
            spot.tap()
            let start = now()
            var last = before, settled = 0.0
            while now() - start < 6 {
                if let value = lost(), value != last {
                    if value - last > 0.05 { settled = now() - start }
                    last = value
                }
                usleep(20_000)
            }
            step("quiet", n, [("held", last - before), ("settled", settled)])
            XCTAssertTrue(back.waitForExistence(timeout: 20), "thread did not open")
            back.tap()
            XCTAssertTrue(row.waitForExistence(timeout: 20), "not back in the room")
        }
    }

    private func launchSignedIn(_ app: XCUIApplication) {
        let reset = XCUIApplication()
        reset.launchEnvironment = ["IPHONEBLOG_SIGNED_OUT": "1", "IPHONEBLOG_NO_PUSH_PROMPT": "1"]
        reset.launch()
        reset.terminate()
        app.launch()
    }

    private func allowLocalNetwork() {
        #if !targetEnvironment(simulator)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Erlauben", "Allow"] {
            let button = springboard.alerts.buttons[label]
            if button.waitForExistence(timeout: 4) { button.tap(); return }
        }
        #endif
    }

    private func openOneChat(_ app: XCUIApplication) throws -> XCUIElement {
        allowLocalNetwork()
        let tab = tabButton(app, "one")
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "no #one tab")
        // The sign-in runs in the background after launch; the tab shows the channel once the
        // session and the space are there.
        // Two minutes: a CI runner's simulator signs in and syncs slowly.
        let deadline = Date().addingTimeInterval(120)
        // #one's room bar; Allgemein, the first room, holds the seeded history.
        let room = app.buttons.matching(identifier: "one-room").firstMatch
        // The tab opens on #one's start screen; a room row leads to the rooms.
        let chatTile = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'one.room.' OR identifier == 'hub.tile.chat'")).firstMatch
        repeat {
            tab.tap()
            if chatTile.waitForExistence(timeout: 5) { chatTile.tap() }
            if room.waitForExistence(timeout: 5) { room.tap() }
            if app.staticTexts["Felix H."].firstMatch.waitForExistence(timeout: 5) { break }
        } while Date() < deadline
        if !app.staticTexts["Felix H."].firstMatch.exists {
            print("PERF-HIERARCHY-BEGIN\n\(app.debugDescription)\nPERF-HIERARCHY-END")
            XCTFail("#one shows no seeded messages")
        }
        return timeline(app)
    }

    private func tabButton(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[name]
        if inBar.exists { return inBar }
        let anywhere = app.buttons.matching(identifier: name).firstMatch
        if anywhere.exists { return anywhere }
        return UIDevice.current.userInterfaceIdiom == .pad ? anywhere : inBar
    }

    private func timeline(_ app: XCUIApplication) -> XCUIElement {
        let collection = app.collectionViews.firstMatch
        if collection.exists { return collection }
        let table = app.tables.firstMatch
        if table.exists { return table }
        return app.scrollViews.firstMatch
    }

    private func threadSummary(_ app: XCUIApplication, in list: XCUIElement) throws -> XCUIElement {
        // By its number of replies: allgemein has a second, short thread further up
        // (scripts/homeserver.sh), and a swipe that carried past the long one ended there. That
        // thread hardly scrolls, so testScrollThread measured 0.000 and passed (#617).
        // Looked up inside the timeline, not the whole app: a query from the app snapshots every
        // element on screen, and after the thread's back swipe that timed out on a CI runner
        // (#98, #107: "Timed out while evaluating UI query", the test then reported nothing).
        let isLong = NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS '90'")
        let inList = list.buttons.matching(isLong).firstMatch
        let summary = inList.waitForExistence(timeout: 20) ? inList : app.buttons.matching(isLong).firstMatch
        print("PERF-STEP row \(inList.exists ? "in the list" : "from the app")")
        // The room's bar and its composer lie over the list: a tap there never reaches the row.
        let bar = app.scrollViews["one.roomBar"], send = app.buttons["room-send_button"]
        let top = bar.exists ? max(bar.frame.maxY, list.frame.minY) : list.frame.minY
        let bottom = send.exists ? min(send.frame.minY, list.frame.maxY) : list.frame.maxY
        let free = CGRect(x: list.frame.minX, y: top, width: list.frame.width, height: bottom - top)
            .insetBy(dx: 0, dy: (bottom - top) * 0.15)   // away from whatever lies over the edges
        // **From the newest message on.** A room with unread messages opens at its "Neu" line, here
        // 150 messages above the long thread, and at its end once they are read: a search that only
        // went up from where the room opened ran away from the thread (2026-12-30, four of four).
        // The arrow stands while the newest message is off the screen. A row measured late can
        // leave it standing: again, then.
        let toEnd = app.buttons["room.jumpToEnd"]
        for _ in 0..<5 where toEnd.waitForExistence(timeout: 2) {
            toEnd.tap()
            _ = toEnd.waitForNonExistence(timeout: 10)
        }
        XCTAssertFalse(toEnd.exists, "allgemein did not reach its newest message")
        // **Few looks, and a limit in drags, not in seconds.** On GitHub's Mac one swipe with the
        // looks after it took about 40 s (2026-12-30: 50 of them in 30 to 37 minutes), because each
        // question to the list makes it build all its rows. A limit of two minutes was over after
        // two or three swipes, before the row could come. So the drags go by screen coordinates,
        // and one snapshot after each says where the row is.
        // Each drag is held, so it does not fling, and moves less than half the free part: the row
        // cannot be carried past unseen. The list holds a row it has not drawn with an empty frame.
        // The row stands about 1500 points up; 15 drags reach twice as far on an iPhone.
        let start = Date()
        let middle = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: free.midX, dy: free.midY))
        let reach = free.height * 0.4
        func look() -> CGRect { (try? summary.snapshot())?.frame ?? .zero }
        var row = look(), before = CGRect.zero, drags = 0
        // On the screen, and twice in the same place: the tap goes to where the row was looked up.
        while !(free.contains(row) && !row.isEmpty && row == before), drags < 45 {
            before = row
            if row.isEmpty || !free.contains(row) {
                let way = row.isEmpty ? (drags < 15 ? reach : -reach) : min(max(free.midY - row.midY, -reach), reach)
                let from = middle.withOffset(CGVector(dx: 0, dy: -way / 2)), to = middle.withOffset(CGVector(dx: 0, dy: way / 2))
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
                drags += 1
            }
            row = look()
        }
        guard !row.isEmpty, free.contains(row) else {
            XCTFail("the long thread's row is not on screen in allgemein after \(drags) drags in \(Int(Date().timeIntervalSince(start))) s: \(summary.exists ? "in the list at \(row)" : "not in the list"), the free part is \(free)")
            throw XCTSkip("thread summary not found")
        }
        return summary
    }
}
