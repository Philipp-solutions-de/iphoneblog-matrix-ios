import XCTest

/// Scroll, open and launch timings, with hitch ratios, against the test homeserver's seeded
/// history (scripts/perf.sh, scripts/seed-perf-data.py; docs/performance.md).
///
/// Each test measures five iterations after one warm-up. `scripts/perf-gate.py` reads the
/// results and fails CI when a number is over its budget or worse than its baseline in
/// `scripts/perf-baseline.json` by more than the tolerance there. Xcode's own baselines are
/// tied to one machine's id and cannot follow GitHub's runners, so the gate keeps its own.
final class PerformanceTests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    private var options: XCTMeasureOptions {
        let o = XCTMeasureOptions()
        o.iterationCount = 5
        return o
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

    // MARK: Launch

    /// Cold launch to the first frame that answers a touch, signed out (the Blog tab).
    func testLaunch() throws {
        let app = try app(member: false)
        // The clock as well: a CI runner's simulator does not always report the launch metric.
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true), XCTClockMetric()], options: options) {
            app.launch()
            app.terminate()
        }
    }

    // MARK: #one-Chat

    /// A launch with a stored session to the first message in #one, through a phone's round
    /// trip (latency-proxy.py, 100 ms). Start-up steps that wait one after another cost a round
    /// trip each: the room list, the bots, the name and the picture held the screens back by
    /// about a second (2026-11-20, docs/performance.md).
    func testOneChatAfterLaunch() throws {
        let app = try app()
        guard let slow = env["IPHONEBLOG_SLOW_HOMESERVER"] else { throw XCTSkip("no slow homeserver (scripts/perf.sh)") }
        app.launchEnvironment["IPHONEBLOG_HOMESERVER"] = slow
        app.launchEnvironment["IPHONEBLOG_START_TAB"] = "chat"
        let startFile = (statsPath as NSString).deletingLastPathComponent + "/perf-start.json"
        app.launchEnvironment["IPHONEBLOG_PERF_START"] = startFile
        // Signed in once outside the measurement: each measured launch restores that session.
        launchSignedIn(app)
        let message = app.staticTexts["Felix H."].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 120), "#one shows no seeded messages")
        app.terminate()
        let measured = XCTMeasureOptions()
        measured.iterationCount = 5
        measured.invocationOptions = [.manuallyStop]
        measure(metrics: [FirstMessagesMetric(path: startFile)], options: measured) {
            app.launch()
            XCTAssertTrue(message.waitForExistence(timeout: 60), "#one shows no seeded messages after a launch")
            // The app writes "first messages" as the timeline fills, "fresh" when the server's
            // answers have replaced a warm launch's cache: wait for both.
            let until = Date().addingTimeInterval(15)
            while Date() < until {
                if let data = FileManager.default.contents(atPath: startFile),
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Double],
                   object["first_messages_s"] != nil, object["fresh_s"] != nil { break }
                usleep(200_000)
            }
            stopMeasuring()
            app.terminate()
        }
    }

    /// The channel with 160 messages, 30 of them photos up to 4032x3024: fling up through the
    /// history and back down, by screen coordinates (`flings`).
    func testScrollOneChat() throws {
        let app = try app()
        launchSignedIn(app)
        let fling = flings(app, in: try openOneChat(app))
        // Load the history once outside the measurement, so the test measures scrolling, not the
        // network: up until the top, then back to the newest.
        for _ in 0..<12 { fling(.older) }
        for _ in 0..<12 { fling(.newer) }
        // **The measured flings come from the app itself** (App/Sources/Perf/SelfScroll.swift):
        // XCUITest's own flings snapshot the app five times each while the list scrolls, and how
        // long a snapshot takes changes from one simulator start to the next, so the hitch ratio
        // came in two modes on one build (about 60 and 180 ms/s). Here the test only writes a
        // file and waits for one: no query reaches the app during the measured scroll. Without
        // a stats file the simulator shares (a device), XCUITest flings as before.
        guard env["IPHONEBLOG_PERF_STATS"] != nil else {
            measure(metrics: [HitchMetric(statsPath: statsPath), XCTOSSignpostMetric.scrollDecelerationMetric, XCTOSSignpostMetric.scrollDraggingMetric],
                    options: options) {
                fling(.older)
                fling(.older)
                fling(.newer)
                fling(.newer)
            }
            return
        }
        // The last warm-up fling decelerates for about 2 s; it must not count.
        Thread.sleep(forTimeInterval: 3)
        measure(metrics: [HitchMetric(statsPath: statsPath)], options: options) {
            selfScroll(["older", "older", "newer", "newer"])
        }
    }

    /// The app plays the flings itself, and the test waits for its done file: the trigger and
    /// the done file sit next to the stats file, which the simulator shares with the Mac.
    private func selfScroll(_ directions: [String]) {
        let trigger = statsPath + ".iphoneblog-perf-self-scroll"
        let done = trigger + ".done"
        try? FileManager.default.removeItem(atPath: done)
        XCTAssertTrue(FileManager.default.createFile(atPath: trigger, contents: Data(directions.joined(separator: ",").utf8)),
                      "could not write \(trigger)")
        let deadline = Date().addingTimeInterval(60)
        while !FileManager.default.fileExists(atPath: done), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: done), "the app did not scroll by itself within 60 s")
        try? FileManager.default.removeItem(atPath: done)
        // The app writes its totals every 0.1 s: the last frames reach the file before
        // HitchMetric reads it.
        Thread.sleep(forTimeInterval: 0.3)
    }

    /// From the channel into the long thread (90 replies, 12 photos) until its first replies show.
    func testOpenThread() throws {
        let app = try app()
        launchSignedIn(app)
        let list = try openOneChat(app)
        let summary = try threadSummary(app, in: list)
        measure(metrics: [XCTClockMetric(), XCTOSSignpostMetric.navigationTransitionMetric], options: options) {
            summary.tap()
            // The thread's own back arrow, part of its page over a #one room (#330). Not the send
            // button: the room below has one too, so that says nothing about the thread.
            let back = app.buttons["thread.back"]
            XCTAssertTrue(back.waitForExistence(timeout: 20), "thread did not open")
            back.tap()
            XCTAssertTrue(summary.waitForExistence(timeout: 10))
        }
    }

    /// The long thread itself, flung down and up; the measured flings come from the app (`selfScroll`).
    func testScrollThread() throws {
        let app = try app()
        launchSignedIn(app)
        let list = try openOneChat(app)
        try threadSummary(app, in: list).tap()
        XCTAssertTrue(app.buttons["thread.back"].waitForExistence(timeout: 20), "thread did not open")
        let fling = flings(app, in: timeline(app))
        for _ in 0..<8 { fling(.older) }
        for _ in 0..<8 { fling(.newer) }
        // The measured flings come from the app, as in testScrollOneChat: the warm-up flings
        // above moved the thread's timeline last, so that is the list SelfScroll plays them on.
        // Without a stats file the simulator shares (a device), XCUITest flings as before.
        guard env["IPHONEBLOG_PERF_STATS"] != nil else {
            measure(metrics: [HitchMetric(statsPath: statsPath), XCTOSSignpostMetric.scrollDecelerationMetric, XCTOSSignpostMetric.scrollDraggingMetric],
                    options: options) {
                fling(.older)
                fling(.older)
                fling(.newer)
                fling(.newer)
            }
            return
        }
        // The last warm-up fling decelerates for about 2 s; it must not count.
        Thread.sleep(forTimeInterval: 3)
        measure(metrics: [HitchMetric(statsPath: statsPath)], options: options) {
            selfScroll(["older", "older", "newer", "newer"])
        }
    }

    // MARK: Tabs

    /// Blog → #one → Für dich → Ich → Blog, timed by the app itself (`TabSwitchMetric`): from
    /// the tab's change to the last frame its main thread held back. Not the clock around the
    /// taps: that measured XCUITest's wait for the app to idle, ~1.7 s a tap, while the app's own
    /// work is a few ms (#171, docs/performance.md). The tabs are tapped by their place on
    /// screen, read once, and each tap waits for the app's record of the switch in its file, so
    /// no accessibility snapshot of the whole app falls into a switch.
    func testSwitchTabs() throws {
        let app = try app()
        let tabsFile = (statsPath as NSString).deletingLastPathComponent + "/perf-tabs.json"
        try? FileManager.default.removeItem(atPath: tabsFile)
        app.launchEnvironment["IPHONEBLOG_PERF_TABS"] = tabsFile
        launchSignedIn(app)
        _ = try openOneChat(app)
        let names = ["one", "Für dich", "Ich", "Blog"]
        let origin = app.coordinate(withNormalizedOffset: .zero)
        var places: [String: XCUICoordinate] = [:]
        for name in names {
            let tab = tabButton(app, name)
            XCTAssertTrue(tab.waitForExistence(timeout: 10), "no tab \(name)")
            places[name] = origin.withOffset(CGVector(dx: tab.frame.midX, dy: tab.frame.midY))
        }
        func show(_ name: String) {
            let before = TabSwitchMetric.switches(at: tabsFile)
            places[name]?.tap()
            let until = Date().addingTimeInterval(5)
            while TabSwitchMetric.switches(at: tabsFile) == before, Date() < until { usleep(20_000) }
            XCTAssertGreaterThan(TabSwitchMetric.switches(at: tabsFile), before, "the app recorded no switch to \(name)")
        }
        // Start on Blog, so every tap of the round switches.
        show("Blog")
        measure(metrics: [TabSwitchMetric(path: tabsFile), XCTOSSignpostMetric.navigationTransitionMetric], options: options) {
            for name in names { show(name) }
        }
        XCTAssertTrue(tabButton(app, "Blog").isSelected, "Blog not selected after the round")
    }

    // MARK: Blog

    /// The Blog tab's web view, flung down and up (the fixture's article list).
    func testScrollBlog() throws {
        let app = try app(member: false)
        app.launch()
        allowLocalNetwork()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 20), "no blog web view")
        // The page has loaded when its scroll bar counts more than one page. Not the page's own
        // text: a CI runner's simulator hides WebKit's content from XCUITest. The app is German
        // only (CFBundleLocalizations), so WebKit says "Vertikaler Rollbalken, 7 Seiten".
        let pages = web.otherElements.matching(NSPredicate(format: "label MATCHES %@",
            "(Vertical scroll bar|Vertikaler Rollbalken), ([2-9]|[1-9][0-9]+) (pages|Seiten)")).firstMatch
        if !pages.waitForExistence(timeout: 60) {
            print("PERF-HIERARCHY-BEGIN\n\(app.debugDescription)\nPERF-HIERARCHY-END")
            XCTFail("blog page not loaded")
        }
        measure(metrics: [HitchMetric(statsPath: statsPath), XCTOSSignpostMetric.scrollDecelerationMetric, XCTOSSignpostMetric.scrollDraggingMetric],
                options: options) {
            web.swipeUp(velocity: .fast)
            web.swipeUp(velocity: .fast)
            web.swipeDown(velocity: .fast)
            web.swipeDown(velocity: .fast)
        }
    }

    // MARK: Helpers

    /// Launches the member app with a fresh sign-in. Each run starts a new test server, and a
    /// device keeps the last run's session in its keychain, which the new server answers with
    /// 401. A signed-out launch first deletes it (AppModel.restore, IPHONEBLOG_SIGNED_OUT).
    private func launchSignedIn(_ app: XCUIApplication) {
        let reset = XCUIApplication()
        reset.launchEnvironment = ["IPHONEBLOG_SIGNED_OUT": "1", "IPHONEBLOG_NO_PUSH_PROMPT": "1"]
        reset.launch()
        reset.terminate()
        app.launch()
    }

    /// On a device, the first connection to the Mac's LAN address asks for local network access.
    // MARK: Search

    /// The search over blog and #one (ADR-0010): the fixture's 60 mixed hits with their marks,
    /// all three pages loaded, flung up and down. Every row's text and highlights are prepared
    /// off the main thread when the answer arrives; scrolling only lays them out.
    func testScrollSearch() throws {
        let app = try app(member: false)
        app.launchEnvironment["IPHONEBLOG_SEARCH_URL"] = "\(fixture)/_iphoneblog/v1/search"
        app.launch()
        allowLocalNetwork()
        // The search tab at the tab bar's end (iOS 26's search tab).
        let tab = app.tabBars.buttons.matching(NSPredicate(format: "label IN {'Suchen', 'Suche', 'Search'}")).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 60), "no search tab")
        tab.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no search field")
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        // "Suchen" closes the keyboard, which would otherwise take the lower half's drags.
        field.typeText("akku\n")
        let hit = app.descendants(matching: .any).matching(identifier: "site-search-hit").firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20), "no hits")
        // Drags inside the list of hits, flung at 2500 pt/s. Down to the end first, so all three pages are in before the
        // measuring starts.
        let list = app.descendants(matching: .any)["site-search.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 10), "no list of hits")
        func fling(_ from: CGFloat, _ to: CGFloat) {
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)),
                       withVelocity: 2500, thenHoldForDuration: 0)
        }
        for _ in 0..<16 { fling(0.85, 0.15) }
        for _ in 0..<16 { fling(0.15, 0.85) }
        measure(metrics: [HitchMetric(statsPath: statsPath), XCTOSSignpostMetric.scrollDecelerationMetric, XCTOSSignpostMetric.scrollDraggingMetric],
                options: options) {
            fling(0.85, 0.15)
            fling(0.85, 0.15)
            fling(0.15, 0.85)
            fling(0.15, 0.85)
        }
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

    /// Opens the #one tab and returns its timeline once the newest seeded messages show.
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
        let chatTile = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'one.room.'")).firstMatch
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

    /// A tab's button. An iPhone has a tab bar at the bottom; on an iPad, iPadOS draws the tabs
    /// at the top, outside any element XCUITest calls a tab bar.
    private func tabButton(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[name]
        if inBar.exists { return inBar }
        let anywhere = app.buttons.matching(identifier: name).firstMatch
        if anywhere.exists { return anywhere }
        return UIDevice.current.userInterfaceIdiom == .pad ? anywhere : inBar
    }

    enum Fling { case older, newer }

    /// Flings inside `list` by screen coordinates, its frame read once, at XCUITest's fast swipe
    /// speed: toward the older messages (finger down) or the newer ones (finger up).
    ///
    /// Not `list.swipeDown()`: every gesture on an element resolves it first, and that
    /// accessibility snapshot makes UIKit build a cell for every row of the list (160 in #one,
    /// ~90 in the thread), 100 to 400 ms on the app's main thread, often while the last fling
    /// still coasts. That was a large part of the hitch ratio these tests measured (#171,
    /// docs/performance.md).
    private func flings(_ app: XCUIApplication, in list: XCUIElement) -> (Fling) -> Void {
        let frame = list.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func point(_ y: CGFloat) -> XCUICoordinate {
            origin.withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * y))
        }
        return { direction in
            let (from, to): (CGFloat, CGFloat) = direction == .older ? (0.2, 0.8) : (0.8, 0.2)
            point(from).press(forDuration: 0.05, thenDragTo: point(to), withVelocity: .fast, thenHoldForDuration: 0)
        }
    }

    /// The timeline's scroll view: Element X's is a collection view in the conversation.
    private func timeline(_ app: XCUIApplication) -> XCUIElement {
        let collection = app.collectionViews.firstMatch
        if collection.exists { return collection }
        let table = app.tables.firstMatch
        if table.exists { return table }
        return app.scrollViews.firstMatch
    }

    /// The long thread's "NN Antworten" under its root (scripts/seed-perf-data.py puts the root
    /// ten messages above the newest), scrolled into view.
    private func threadSummary(_ app: XCUIApplication, in list: XCUIElement) throws -> XCUIElement {
        // By its number of replies: allgemein has a second, short thread further up
        // (scripts/homeserver.sh), and a swipe that carried past the long one ended there. That
        // thread hardly scrolls, so testScrollThread measured 0.000 and passed (#617).
        // Looked up inside the timeline, not the whole app: a query from the app snapshots every
        // element on screen, and after the thread's back swipe that timed out on a CI runner
        // (#98, #107: "Timed out while evaluating UI query", the test then reported nothing).
        let isLong = NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS '90 Antworten'")
        let summary = list.buttons.matching(isLong).firstMatch
        // The room's bar and its composer lie over the list: a tap there never reaches the row.
        let bar = app.scrollViews["one.roomBar"], send = app.buttons["room-send_button"]
        let top = bar.exists ? max(bar.frame.maxY, list.frame.minY) : list.frame.minY
        let bottom = send.exists ? min(send.frame.minY, list.frame.maxY) : list.frame.maxY
        let free = CGRect(x: list.frame.minX, y: top, width: list.frame.width, height: bottom - top)
        // **After each swipe, wait for the row to be drawn, not for it to exist.** The list holds a
        // row it has not drawn yet with an empty frame (measured 2026-12-30: from the first look on,
        // while the row stood three swipes away), so `waitForExistence` was true at once
        // and gave a slow Mac no time: the next swipe could carry past the row before it showed.
        // First up into the older messages, then back; two minutes in all, so a search that fails
        // leaves the run its time. A row that is drawn is dragged to the middle, without a fling
        // that carries past it.
        let start = Date()
        let middle = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: free.midX, dy: free.midY))
        func search(until limit: TimeInterval, _ swipe: () -> Void) -> Bool {
            while !onScreen(summary, in: free) {
                guard Date().timeIntervalSince(start) < limit else { return false }
                let row = summary.exists ? summary.frame : .null
                if row.isNull || row.isEmpty {
                    swipe()
                } else {
                    let reach = free.height * 0.4, way = min(max(free.midY - row.midY, -reach), reach)
                    middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: way)), withVelocity: .slow, thenHoldForDuration: 0.3)
                }
                let drawn = Date().addingTimeInterval(3)
                while Date() < drawn, !onScreen(summary, in: free) { Thread.sleep(forTimeInterval: 0.2) }
            }
            return true
        }
        let found = search(until: 80, { list.swipeDown(velocity: .slow) }) || search(until: 120, { list.swipeUp(velocity: .slow) })
        // The tap goes to where the row was when it was looked up, so it has to stand still.
        var before = CGRect.null
        for _ in 0..<20 where found && summary.exists && summary.frame != before {
            before = summary.frame
            Thread.sleep(forTimeInterval: 0.3)
        }
        guard found, onScreen(summary, in: free) else {
            let row = summary.exists ? "in the list at \(summary.frame), the free part is \(free)" : "not in the list"
            XCTFail("the long thread's row is not on screen in allgemein after \(Int(Date().timeIntervalSince(start))) s: \(row); \(ScreenReport.make(app, "no-thread-row"))")
            throw XCTSkip("thread summary not found")
        }
        return summary
    }

    /// Whether the row lies whole inside the free part of the timeline, where a tap reaches it.
    /// Not `isHittable`: for a row the list keeps but has moved out of sight, that fails the test
    /// ("Failed to determine hittability … Activation point invalid", #98 and #107) instead of
    /// answering false.
    private func onScreen(_ element: XCUIElement, in free: CGRect) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        return !frame.isEmpty && frame.minY >= free.minY && frame.maxY <= free.maxY
    }
}
