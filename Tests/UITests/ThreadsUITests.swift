import XCTest

/// Threads in #one-Chat, Slack's way: the row under a message with replies, a tap on a message
/// opens its thread, and "Threads" at the top lists yours. The tests write their own threads
/// just before, so the messages other tests add never bury them.
final class ThreadsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// `hub`: start on #one's hub (its Threads row); otherwise a run in #one lands in Chat.
    private func openChannel(inRoom: Bool = true, hub: Bool = false) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_ROOM": inRoom ? env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "" : "",
            "IPHONEBLOG_START_HUB": hub ? "1" : "",
        ])
        if inRoom {
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        }
        return app
    }

    private func element(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Scrolls the channel towards older messages until the element is on screen.
    /// On screen means inside the window, below the Threads row and above the composer; the list
    /// keeps rows it has scrolled away, with frames outside.
    private func scrollTo(_ target: XCUIElement, in app: XCUIApplication) {
        // Inside the band between the header and the composer. A target below the band, such
        // as a message just sent, needs a swipe up; one not loaded yet, a swipe down.
        func place() -> Int {
            guard target.exists else { return -1 }
            let frame = target.frame, window = app.windows.firstMatch.frame
            if frame.minY <= window.minY + 160 { return -1 }
            if frame.maxY >= window.maxY - 180 { return 1 }
            return 0
        }
        for _ in 0..<20 {
            switch place() {
            case 0: return
            case 1: app.swipeUp(velocity: .slow)
            default: app.swipeDown(velocity: .slow)
            }
            sleep(1) // older messages page in
        }
    }

    /// A thread with six replies from three people, the tester among them: the row under the
    /// root reads "6 Antworten" and opens the thread, with the count under the root. Its own
    /// thread, written just before, so the messages other tests add never bury it.
    /// Five quick replies from one person, three of them with an HTML body, all show in the
    /// thread (#allgemein, 2026-11-23: "5 Antworten" over a thread that showed two, the two
    /// without formatted_body).
    func testFormattedRepliesAllShowInTheThread() throws {
        let other = try TestServer.signIn(2)
        defer { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 1000...9999)
        let root = try other.send("Fünf Antworten \(stamp)", in: room)
        // As on the server: m.mentions {}, no fallback in the body, and each reply's in_reply_to
        // the one before (1 → root, 2 → 1, …). The HTML ones are <p> paragraphs with "\n" between
        // and after them, the plain ones one line.
        let line = String(repeating: "Ein längerer Satz mit ein paar Wörtern. ", count: 4)
        func html(_ parts: [String]) -> String { parts.map { "<p>\($0)</p>\n" }.joined() }
        let replies: [(String, String?)] = [
            ("Eins \(stamp) \(line)\n\n\(line)", html(["Eins \(stamp) \(line)", line])),
            ("Zwei \(stamp) \(line)\(line)", nil),
            ("Drei \(stamp) \(line)\n\n\(line)", html(["Drei \(stamp) \(line)", line])),
            ("Vier \(stamp) \(line)\n\n\(line)\n\n\(line)", html(["Vier \(stamp) \(line)", line, line])),
            ("Fünf \(stamp) Nur ein Test", nil),
        ]
        var previous = root
        for (body, formatted) in replies {
            var content: [String: Any] = ["msgtype": "m.text", "body": body, "m.mentions": [String: Any](),
                                          "m.relates_to": ["rel_type": "m.thread", "event_id": root, "is_falling_back": true,
                                                           "m.in_reply_to": ["event_id": previous]]]
            if let formatted { content["format"] = "org.matrix.custom.html"; content["formatted_body"] = formatted }
            previous = try other.sendContent(content, in: room)
        }

        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_THREAD": "\(room)|\(root)",
        ])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the thread did not open")
        // The replies load after the composer: the first of them, not a fixed 3 s.
        waitUntil(timeout: 20) { app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "\(stamp)")).count > 1 }
        var missing: [String] = []
        for word in ["Eins", "Zwei", "Drei", "Vier", "Fünf"] {
            let reply = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "\(word) \(stamp)")).firstMatch
            if !reply.exists { scrollTo(reply, in: app) }
            if !reply.waitForExistence(timeout: 5) { missing.append(word) }
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "thread-formatted-replies"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertEqual(missing, [], "replies missing from the thread")

        // Each reply reads as its own message: the break between two replies of the group is
        // clearly larger than a paragraph's 4 pt (ChatParagraphs, 16 pt; Thorsten 2026-11-24).
        app.swipeDown(velocity: .slow)
        sleep(1)
        func row(_ word: String) -> CGRect? {
            app.otherElements.matching(NSPredicate(format: "label CONTAINS %@", "\(word) \(stamp)"))
                .allElementsBoundByIndex.map(\.frame).filter { $0.height > 0 }.min { $0.height < $1.height }
        }
        var gaps: [String: CGFloat] = [:]
        for (upper, lower) in [("Eins", "Zwei"), ("Zwei", "Drei"), ("Drei", "Vier"), ("Vier", "Fünf")] {
            if let top = row(upper), let bottom = row(lower), top.maxY < bottom.minY {
                gaps["\(upper)–\(lower)"] = bottom.minY - top.maxY
            }
        }
        XCTAssertFalse(gaps.isEmpty, "no two replies on screen together to measure")
        XCTAssertTrue(gaps.values.allSatisfy { $0 >= 12 }, "replies run together: \(gaps)")
    }

    func testThreadRowShowsCountAndOpensTheThread() throws {
        let (root, stamp) = try makeBusyThread()
        _ = root
        let app = try openChannel()
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS '6 Antworten'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "no thread row with 6 Antworten")
        sleep(2) // repliers load
        attach(app, "channel-thread-row")
        row.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "thread did not open")
        XCTAssertTrue(element(app, containing: "Viel los \(stamp)").waitForExistence(timeout: 15), "the root is not on top")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES '6 Antworten'")).firstMatch.exists,
                      "no count under the root")
        attach(app, "thread-view")
    }

    /// Design C+ (Thorsten, 2026-12-04): every thread is a card under its start post. A named
    /// thread shows its name on top, a long name stops after two lines, a thread without a
    /// name says "Thread"; VoiceOver reads the name and the count, and the card opens the thread.
    func testThreadCardsShowTheirNames() throws {
        let creator = try TestServer.signIn(2)
        defer { creator.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int.random(in: 100_000...999_999)
        let unnamed = try creator.send("Ohne Namen \(stamp)", in: room)
        for n in 1...3 { try creator.send("Antwort \(n)", in: room, thread: unnamed) }
        let long = try creator.send("Lang \(stamp)", in: room)
        try creator.send("Antwort", in: room, thread: long)
        // 80 characters, the most a name may have: more than two lines on an iPhone.
        let longName = "Push-Mitteilungen kommen seit Build 352 doppelt an, auf iPhone und Watch \(stamp)!"
        XCTAssertEqual(longName.count, 80)
        try creator.nameThread(long, longName, in: room)
        let named = try creator.send("Benannt \(stamp)", in: room)
        try creator.send("Antwort eins", in: room, thread: named)
        try creator.send("Antwort zwei", in: room, thread: named)
        try creator.nameThread(named, "Kurz \(stamp)", in: room)

        let app = try openChannel()
        let card = { (label: String) in
            app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label BEGINSWITH %@", label)).firstMatch
        }
        let namedCard = card("Kurz \(stamp), Thread, 2 Antworten")
        XCTAssertTrue(namedCard.waitForExistence(timeout: 60), "no card with the name and the count")
        let longCard = card("\(longName), Thread, 1 Antwort")
        scrollTo(longCard, in: app)
        XCTAssertTrue(longCard.waitForExistence(timeout: 30), "no card with the long name")
        // Two lines, then cut off: one line taller than a card with a short name, not more.
        scrollTo(namedCard, in: app)
        let shortHeight = namedCard.frame.height
        scrollTo(longCard, in: app)
        let extra = longCard.frame.height - shortHeight
        XCTAssertTrue((10...32).contains(extra), "the long name is not two lines: \(extra) pt taller than a short one")
        attach(app, "thread-card-long")

        let root = element(app, containing: "Ohne Namen \(stamp)")
        scrollTo(root, in: app)
        XCTAssertTrue(card("Thread, 3 Antworten").waitForExistence(timeout: 30), "a thread without a name has no Thread card")
        // Other tests' threads may read the same; this one is the card right under its root.
        let unnamedCards = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label BEGINSWITH 'Thread, 3 Antworten'"))
        let under = unnamedCards.allElementsBoundByIndex.contains { (-2...80).contains($0.frame.minY - root.frame.maxY) }
        XCTAssertTrue(under, "no Thread card under the start post without a name")
        attach(app, "thread-card-unnamed")

        scrollTo(namedCard, in: app)
        namedCard.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the card did not open the thread")
        XCTAssertTrue(element(app, containing: "Benannt \(stamp)").waitForExistence(timeout: 15), "another thread opened")
    }

    /// Six replies from three people, the tester's among them, under a root by Anna.
    private func makeBusyThread() throws -> (String, Int) {
        let me = try TestServer.signIn(1)
        let other = try TestServer.signIn(2)
        let third = try TestServer.signIn(3)
        defer { me.signOut(); other.signOut(); third.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Viel los \(stamp)", in: room)
        for (n, writer) in [third, me, other, third, me, other].enumerated() {
            // The last one names the tester: Für dich lists notifications only (ios#413).
            try writer.send("Antwort \(n + 1)", in: room, mention: n == 5 ? me.userID : nil, thread: root)
        }
        return (root, stamp)
    }

    /// A thread that already has replies when the room opens reads "3 Antworten", never
    /// "Noch keine Antworten" (Thorsten, 2026-11-17: three repliers over "Noch keine Antworten").
    func testExistingThreadShowsItsCount() throws {
        let other = try TestServer.signIn(2)
        let third = try TestServer.signIn(3)
        defer { other.signOut(); third.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try other.send("Zähltest \(stamp)", in: room)
        try third.send("Antwort eins", in: room, thread: root)
        try other.send("Antwort zwei", in: room, thread: root)
        try third.send("Antwort drei", in: room, thread: root)

        let app = try openChannel()
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS '3 Antworten'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "no thread row reading 3 Antworten")
        // The repliers' fetch lands a moment later; the count must stay through it.
        assertStays(for: 3, "the count changed after the repliers loaded") { row.exists }
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS 'Noch keine Antworten'")).firstMatch.exists,
                       "a thread row reads Noch keine Antworten")
        attach(app, "thread-count")
    }

    /// Sends its own message first: other tests write into the channel, and the seeded ones
    /// scroll out of reach.
    func testTapOnMessageOpensItsThread() throws {
        let other = try TestServer.signIn(2)
        addTeardownBlock { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let text = "Tipptest \(Int(Date().timeIntervalSince1970))"
        try other.send(text, in: room)
        // Two more below it, so it sits clear of the composer: the newest row's lower half is
        // where a tap lands on the composer.
        try other.send("Tipptest danach 1", in: room)
        try other.send("Tipptest danach 2", in: room)
        let app = try openChannel()
        let message = app.otherElements.matching(NSPredicate(format: "label == %@", text)).firstMatch
        scrollTo(message, in: app)
        XCTAssertTrue(message.exists, "message not found")
        message.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "a tap did not open the thread")
        sleep(2)
        attach(app, "thread-new")
        add(XCTAttachment(string: app.debugDescription))
        XCTAssertTrue(element(app, containing: "Noch keine Antworten").waitForExistence(timeout: 30),
                      "a new thread should say it has no replies")
    }

    func testThreadsRowListsYourThreads() throws {
        let (_, stamp) = try makeBusyThread()
        let app = try openChannel(inRoom: false)
        XCTAssertTrue(app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120), "not signed in")
        app.tabBars.buttons["Für dich"].tap()
        // Newest activity first, so the thread just written is on top.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Viel los \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "your thread is not listed")
        let count = NSPredicate(format: "label CONTAINS '6 Antworten'")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: count, evaluatedWith: row)], timeout: 15), .completed,
                       "the list shows the wrong count: \(row.label)")
        attach(app, "threads-list")
    }

    /// Threads list cards (design A2, Thorsten 2026-12-06, with #183's pins): a named thread shows
    /// its name and not its start post, an unnamed one its start post in the name's place; both
    /// give the channel and the count.
    func testThreadCardsShowNameOrStartPost() throws {
        let anna = try TestServer.signIn(2), me = try TestServer.signIn(1)
        addTeardownBlock { anna.signOut(); me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        let unnamed = try anna.send("Ohne Namen \(stamp)", in: room)
        try me.send("Dabei", in: room, thread: unnamed)
        let named = try anna.send("Mit Namen \(stamp)", in: room)
        try me.send("Dabei", in: room, thread: named)
        try anna.nameThread(named, "Benannter Thread \(stamp)", in: room)

        let app = try openChannel(inRoom: false, hub: true)
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 120), "no Threads row in #one-Chat")
        threads.tap()
        let namedRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Benannter Thread \(stamp)")).firstMatch
        let unnamedRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Ohne Namen \(stamp)")).firstMatch
        XCTAssertTrue(namedRow.waitForExistence(timeout: 60), "the named thread is not listed with its name")
        XCTAssertTrue(unnamedRow.waitForExistence(timeout: 30), "the unnamed thread is not listed")
        sleep(1)
        for row in [namedRow, unnamedRow] {
            XCTAssertTrue(row.label.contains("#"), "a row shows no channel: \(row.label)")
            XCTAssertTrue(row.label.contains("1 Antwort"), "a row shows no count: \(row.label)")
        }
        XCTAssertFalse(namedRow.label.contains("Mit Namen \(stamp)"), "the named row shows its start post too: \(namedRow.label)")
        for (row, name) in [(namedRow, "thread-row-named"), (unnamedRow, "thread-row-unnamed")] {
            let shot = XCTAttachment(screenshot: row.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }
        attach(app, "threads-list-named-and-unnamed")
    }

    /// Chat › Threads lists every thread, also one you never wrote in, named or not: one left out
    /// would mark its room with nothing to find (ios#551, C2, C17).
    func testThreadsListShowsEveryThread() throws {
        let anna = try TestServer.signIn(2)
        addTeardownBlock { anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        let named = try anna.send("Fremd benannt \(stamp)", in: room)
        try anna.send("Annas Antwort", in: room, thread: named)
        try anna.nameThread(named, "Annas Thema \(stamp)", in: room)
        let unnamed = try anna.send("Fremd ohne Namen \(stamp)", in: room)
        try anna.send("Annas Antwort", in: room, thread: unnamed)

        let app = try openChannel(inRoom: false, hub: true)
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 120), "no Threads row in #one-Chat")
        threads.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Annas Thema \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "a named thread of others is not in Threads")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fremd ohne Namen \(stamp)")).firstMatch.waitForExistence(timeout: 20),
                      "an unnamed thread of others is not in Threads")
        attach(app, "threads-every-thread")
    }

    /// "Meine" of a member who has not written in a thread says what belongs there, and lets the
    /// tap on "Alle" through (hub#188). A fresh account, since the others have threads of their own.
    func testAnEmptyMineSaysWhatBelongsThere() throws {
        let tester = try TestServer.signIn(1), anna = try TestServer.signIn(2), admin = try TestServer.signIn(0)
        addTeardownBlock { tester.signOut(); anna.signOut(); admin.signOut() }
        let name = "mine\(Int.random(in: 100_000..<999_999))"
        let password = UUID().uuidString
        try admin.createUser(name, password: password, displayName: "Mine Test")
        let member = try TestServer.signIn(user: name, password: password)
        addTeardownBlock { member.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        for place in [try tester.resolve(try XCTUnwrap(env["IPHONEBLOG_ONE_ALIAS"])), room] {
            try tester.invite(member.userID, to: place)
            try member.join(place)
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try anna.send("Fremder Thread \(stamp)", in: room)
        try anna.send("Annas Antwort", in: room, thread: root)
        try anna.nameThread(root, "Annas Thema \(stamp)", in: room)

        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1",
            "IPHONEBLOG_DEV_USER": name, "IPHONEBLOG_DEV_PASSWORD": password,
        ])
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 120), "no Threads row in #one-Chat")
        threads.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Annas Thema \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "a named thread of others is not in Alle")
        let hint = element(app, containing: "Hier stehen Threads, in denen du geschrieben hast.")
        XCTAssertFalse(hint.exists, "the hint for Meine lies over Alle")

        app.buttons["Meine"].firstMatch.tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 10), "an empty Meine says nothing")
        XCTAssertTrue(element(app, containing: "Noch keine eigenen Threads").exists, "the hint has no title")
        XCTAssertFalse(row.exists, "a thread of others is in Meine")
        for (appearance, shot) in [(XCUIDevice.Appearance.light, "light"), (.dark, "dark")] {
            XCUIDevice.shared.appearance = appearance
            sleep(2)
            attach(app, "threads-mine-empty-\(shot)")
        }
        XCUIDevice.shared.appearance = .light

        app.buttons["Alle"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Alle does not come back from the empty Meine")
        XCTAssertFalse(hint.exists, "the hint stayed over Alle")
    }

    /// "Meine" of a member who has not written in a thread says what belongs there, and lets the
    /// tap on "Alle" through (hub#188). A fresh account, since the others have threads of their own.
    func testAnEmptyMineSaysWhatBelongsThere() throws {
        let tester = try TestServer.signIn(1), anna = try TestServer.signIn(2), admin = try TestServer.signIn(0)
        addTeardownBlock { tester.signOut(); anna.signOut(); admin.signOut() }
        let name = "mine\(Int.random(in: 100_000..<999_999))"
        let password = UUID().uuidString
        try admin.createUser(name, password: password, displayName: "Mine Test")
        let member = try TestServer.signIn(user: name, password: password)
        addTeardownBlock { member.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        for place in [try tester.resolve(try XCTUnwrap(env["IPHONEBLOG_ONE_ALIAS"])), room] {
            try tester.invite(member.userID, to: place)
            try member.join(place)
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let root = try anna.send("Fremder Thread \(stamp)", in: room)
        try anna.send("Annas Antwort", in: room, thread: root)
        try anna.nameThread(root, "Annas Thema \(stamp)", in: room)

        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1",
            "IPHONEBLOG_DEV_USER": name, "IPHONEBLOG_DEV_PASSWORD": password,
        ])
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 120), "no Threads row in #one-Chat")
        threads.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Annas Thema \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "a named thread of others is not in Alle")
        let hint = element(app, containing: "Hier stehen Threads, in denen du geschrieben hast.")
        XCTAssertFalse(hint.exists, "the hint for Meine lies over Alle")

        app.buttons["Meine"].firstMatch.tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 10), "an empty Meine says nothing")
        XCTAssertTrue(element(app, containing: "Noch keine eigenen Threads").exists, "the hint has no title")
        XCTAssertFalse(row.exists, "a thread of others is in Meine")
        for (appearance, shot) in [(XCUIDevice.Appearance.light, "light"), (.dark, "dark")] {
            XCUIDevice.shared.appearance = appearance
            sleep(2)
            attach(app, "threads-mine-empty-\(shot)")
        }
        XCUIDevice.shared.appearance = .light

        app.buttons["Alle"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Alle does not come back from the empty Meine")
        XCTAssertFalse(hint.exists, "the hint stayed over Alle")
    }

    /// A thread row's swipe (ThreadRowSwipe): a swipe reveals the button, a tap on it acts. An
    /// XCUITest swipe may go past half the row and act at once; then there is no button to tap.
    private func swipeAction(_ row: XCUIElement, right: Bool, in app: XCUIApplication) {
        right ? row.swipeRight() : row.swipeLeft()
        let button = app.buttons[right ? "threads.swipe.leading" : "threads.swipe.trailing"]
        if button.waitForExistence(timeout: 2) { button.tap() }
    }

    /// A swipe to the right pins a thread: it moves to the top, says "angepinnt", and the pin is
    /// in the account data the web reads (asked for on 2026-12-05); a swipe to the left hides it.
    func testASwipePinsAThreadOnTop() throws {
        let me = try TestServer.signIn(1)
        addTeardownBlock { me.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        let older = try me.send("Pinnen alt \(stamp)", in: room)
        try me.send("Antwort", in: room, thread: older)
        let newer = try me.send("Pinnen neu \(stamp)", in: room)
        try me.send("Antwort", in: room, thread: newer)

        let app = try openChannel(inRoom: false, hub: true)
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 120), "no Threads row in #one-Chat")
        threads.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Pinnen alt \(stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the thread is not listed")
        swipeAction(row, right: true, in: app)
        let pinned = NSPredicate(format: "value == %@", "angepinnt")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: pinned, object: row)], timeout: 15), .completed,
                       "the swipe did not pin the thread")
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Pinnen")).firstMatch
        XCTAssertTrue(first.label.contains("Pinnen alt \(stamp)"), "the pinned thread is not on top: \(first.label)")
        let data = try XCTUnwrap(me.accountData("de.iphoneblog.pinned_threads"), "no pins in the account data")
        let pins = data["pins"] as? [[String: Any]] ?? []
        XCTAssertTrue(pins.contains { $0["event_id"] as? String == older && $0["room_id"] as? String == room }, "\(data)")
        attach(app, "thread-pinned")

        XCTAssertTrue(app.descendants(matching: .any)["threads.section.pinned"].exists, "no section Angeheftet over the pinned thread")
        // "Neueste" has its header, beside Angeheftet as when alone (Kyrios, 2026-12-07).
        XCTAssertTrue(app.descendants(matching: .any)["threads.section.recent"].exists, "no header Neueste beside Angeheftet")

        // A read thread swiped left is hidden (Thorsten, 2026-12-06): unpinned, in the account
        // data, and under "Ausgeblendet" (folded by default); a long press shows it again.
        swipeAction(row, right: false, in: app)
        // Hidden: gone with the folded section, or "ausgeblendet" under an open one. The section's
        // fold is kept on the device, so a run after one that left it open (CI's retry,
        // v1.0.0-rc3) sees the row move there instead of disappearing.
        func isHidden() -> Bool {
            guard let snapshot = try? row.snapshot() else { return true } // gone
            return snapshot.value as? String == "ausgeblendet"
        }
        waitUntil(timeout: 15) { isHidden() }
        XCTAssertTrue(isHidden(), "a swipe to the left did not hide it")
        let hidden = try XCTUnwrap(me.accountData("de.iphoneblog.hidden_threads"), "nothing hidden in the account data")
        XCTAssertTrue((hidden["hidden"] as? [[String: Any]] ?? []).contains { $0["event_id"] as? String == older }, "\(hidden)")
        let section = app.descendants(matching: .any)["threads.section.hidden"]
        XCTAssertTrue(section.waitForExistence(timeout: 5), "no section Ausgeblendet")
        if !row.exists { section.tap() }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the hidden thread is not under Ausgeblendet")
        XCTAssertEqual(row.value as? String, "ausgeblendet")
        attach(app, "thread-hidden")
        row.press(forDuration: 1.0)
        let unhide = app.buttons["Einblenden"]
        XCTAssertTrue(unhide.waitForExistence(timeout: 5), "no Einblenden in the long press menu")
        unhide.tap()
        let shown = NSPredicate(format: "value != %@", "ausgeblendet")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: row)], timeout: 15), .completed,
                       "Einblenden did not show it again")

        // The same from a long press.
        row.press(forDuration: 1.0)
        let pin = app.buttons["Anpinnen"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "no Anpinnen in the long press menu")
        pin.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: pinned, object: row)], timeout: 15), .completed,
                       "the long press menu did not pin it")
        // The pinned thread went to the top; in a list longer than the screen that is above what shows.
        for _ in 0..<5 where !row.isHittable { app.swipeDown() }
        XCTAssertTrue(row.isHittable, "the pinned thread is not at the top of the list")
        swipeAction(row, right: true, in: app)
    }

    /// Pins live on the account (ios#461): a pin the web wrote shows here, also for a thread of
    /// others older than a room's first page of threads (Synapse answers 5 a page), and a pin the
    /// web writes while the list is open shows without leaving it. Unpinning here keeps the web's
    /// pins and the content's other keys.
    func testPinsFromTheWebShowHere() throws {
        let me = try TestServer.signIn(1)
        let anna = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); anna.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let stamp = Int(Date().timeIntervalSince1970)
        // Unnamed threads of someone else: only a pin brings them into my Threads list.
        let old = try anna.send("Web-Pin alt \(stamp)", in: room)
        try anna.send("Antwort", in: room, thread: old)
        let live = try anna.send("Web-Pin live \(stamp)", in: room)
        try anna.send("Antwort", in: room, thread: live)
        // Six newer threads push both off the room's first page.
        for i in 0..<6 {
            let newer = try anna.send("Darüber \(stamp) \(i)", in: room)
            try anna.send("Antwort", in: room, thread: newer)
        }
        // A thread of my own, so the hub has its Threads tile (it shows once you have threads).
        let mine = try me.send("Mein Thread \(stamp)", in: room)
        try anna.send("Antwort", in: room, thread: mine)
        let type = "de.iphoneblog.pinned_threads"
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        func pin(_ root: String, _ ts: Int64) -> [String: Any] { ["room_id": room, "event_id": root, "pinned_ts": ts] }
        try me.setAccountData(type, ["pins": [pin(old, now)], "web_only": "bleibt"])

        let app = try openChannel(inRoom: false, hub: true)
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 120), "no Threads row in #one-Chat")
        threads.tap()
        let pinned = NSPredicate(format: "value == %@", "angepinnt")
        let oldRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Web-Pin alt \(stamp)")).firstMatch
        XCTAssertTrue(oldRow.waitForExistence(timeout: 60), "the web's pin of an older thread does not show")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: pinned, object: oldRow)], timeout: 15), .completed,
                       "the web's pin does not show as angepinnt")

        // The web pins another while the list is open.
        try me.setAccountData(type, ["pins": [pin(old, now), pin(live, now + 1000)], "web_only": "bleibt"])
        let liveRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Web-Pin live \(stamp)")).firstMatch
        XCTAssertTrue(liveRow.waitForExistence(timeout: 45), "a pin from the web does not show while the list is open")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: pinned, object: liveRow)], timeout: 15), .completed,
                       "the live pin does not show as angepinnt")
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Web-Pin")).firstMatch
        XCTAssertTrue(first.label.contains("Web-Pin live \(stamp)"), "the newest pin is not on top: \(first.label)")
        attach(app, "threads-web-pins")

        // Unpinned here: the web's other pin and keys stay.
        swipeAction(liveRow, right: true, in: app)
        waitUntil(timeout: 15) { ((try? me.accountData(type))?["pins"] as? [[String: Any]])?.count == 1 }
        let data = try XCTUnwrap(me.accountData(type), "no pins in the account data")
        let pins = data["pins"] as? [[String: Any]] ?? []
        XCTAssertEqual(pins.compactMap { $0["event_id"] as? String }, [old], "\(data)")
        XCTAssertEqual(data["web_only"] as? String, "bleibt", "the unpin dropped the content's other keys: \(data)")
        try me.setAccountData(type, ["pins": []])
    }

    /// #one-Chat lists the #one rooms in order; a tap opens one.
    func testRoomListOpensARoom() throws {
        let app = try openChannel(inRoom: false)
        let rooms = app.buttons.matching(identifier: "one-room")
        XCTAssertTrue(rooms.element(boundBy: 1).waitForExistence(timeout: 120), "fewer than two rooms")
        XCTAssertTrue(rooms.element(boundBy: 0).label.contains("Allgemein"), rooms.element(boundBy: 0).label)
        XCTAssertTrue(rooms.element(boundBy: 1).label.contains("Raum 2"), rooms.element(boundBy: 1).label)
        attach(app, "room-list")
        rooms.element(boundBy: 1).tap()
        XCTAssertTrue(app.textViews["Nachricht an #Raum 2"].waitForExistence(timeout: 60), "Raum 2 did not open")
        attach(app, "room-raum-2")
    }

    /// A swipe across most of the card: XCUITest's swipeLeft from the middle stopped just short
    /// of the action on the inset cards (design A2), leaving the card 55 pt aside.
    private func drag(_ row: XCUIElement, from: CGFloat, to: CGFloat) {
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)),
                    withVelocity: .default, thenHoldForDuration: 0.05)
    }
}
