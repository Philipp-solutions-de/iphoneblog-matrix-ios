import XCTest

/// Update test, new side (ios#638, scripts/update-test.sh): installed over the store version,
/// whose test (in its own worktree) left a session, read state, unread messages and a draft, and
/// wrote what it saw to UPD_STATE. The app starts as a member's phone starts it: without the test
/// member's sign-in, from what the store version stored.
final class UpdateFromStoreUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // Only scripts/update-test.sh sets the scene up (the store version before, a state file);
        // in the CI shards and a plain `build.sh ui` these tests skip.
        try XCTSkipUnless(env["UPD_STATE"] != nil, "the update test runs from scripts/update-test.sh")
    }

    private var state: [String: Any] {
        get throws {
            let path = try XCTUnwrap(env["UPD_STATE"], "no UPD_STATE")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        }
    }

    /// The app as the phone starts it: no test member, no server named; only the badge readout,
    /// no push prompt (as on the store version) and German.
    private func app(_ place: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        // The test server's #one, blog and channel, as the live app knows the live server's (no
        // sign-in, no server named: those come from what the store version stored).
        let names = ["IPHONEBLOG_ONE_ALIAS", "IPHONEBLOG_BLOG_ALIAS", "IPHONEBLOG_CHANNEL_ALIAS"]
        let aliases = Dictionary(uniqueKeysWithValues: names.map { ($0, env[$0] ?? "") })
        app.launchEnvironment = ["IPHONEBLOG_NO_PUSH_PROMPT": "1", "IPHONEBLOG_EXPOSE_BADGES": "1"]
            .merging(aliases) { $1 }.merging(place) { $1 }
        app.launchArguments += TestApp.german
        return app
    }

    private func note(_ text: String) {
        let note = XCTAttachment(string: text)
        note.name = text
        note.lifetime = .keepAlways
        add(note)
    }

    /// The first start after the update: signed in, alive, the same badges, no "Direkt".
    private func firstStart(_ label: String) throws -> (XCUIApplication, [String]) {
        let state = try self.state
        let app = self.app(["IPHONEBLOG_START_TAB": "chat"])
        app.launch()
        var lines: [String] = []
        let signedIn = app.tabBars.buttons["Für dich"].waitForExistence(timeout: 90)
        attach(app, "\(label)-first-start")
        sleep(20)
        let alive = app.state == .runningForeground
        attach(app, "\(label)-after-20s")
        let badge = app.descendants(matching: .any)["debug.badges"]
        let wanted = (state["badges"] as? String) ?? ""
        // The badge settles after the first sync; the parts the store version knew must come out the same.
        let same = { badge.exists && badge.label.hasPrefix(wanted) }
        let deadline = Date().addingTimeInterval(60)
        while !same() && Date() < deadline { Thread.sleep(forTimeInterval: 1) }
        let direct = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Direkt'")).count
        lines.append("signedIn=\(signedIn) alive=\(alive) badgesStore=\"\(wanted)\" badgesNew=\"\(badge.exists ? badge.label : "-")\" sameBadges=\(same()) direktShown=\(direct)")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "\(label)-chat tree"
        tree.lifetime = .keepAlways
        add(tree)
        XCTAssertTrue(signedIn, "\(label): not signed in after the update")
        XCTAssertTrue(alive, "\(label): the app is not running 20 s after its first start")
        // 1.1 counted differently from 1.2 on; a store version that counts as this one says so.
        if state["sameCounts"] as? Bool == true, env["UPD_OFFLINE"] != "1" {
            XCTAssertFalse(wanted.isEmpty, "\(label): the store version wrote no numbers")
            XCTAssertTrue(same(), "\(label): other numbers after the update: " + lines.joined(separator: " | "))
        }
        return (app, lines)
    }

    func testBFirstStartAfterUpdate() throws {
        let state = try self.state
        var (app, lines) = try firstStart("new")
        let stamp = state["stamp"] as? Int ?? 0, roomA = state["roomA"] as? String ?? "", roomB = state["roomB"] as? String ?? ""
        let text = { (app: XCUIApplication, s: String) in app.textViews.matching(NSPredicate(format: "value CONTAINS %@", s)).firstMatch }
        // The number on the app icon, as the home screen shows it.
        XCUIDevice.shared.press(.home)
        sleep(2)
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = board.icons.matching(NSPredicate(format: "label CONTAINS 'iPhoneBlog'")).firstMatch
        let iconText = icon.exists ? "\(icon.label) | \(icon.value as? String ?? "-")" : "-"
        let home = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        home.name = "new-home-icon"
        home.lifetime = .keepAlways
        add(home)
        lines.append("iconStore=\"\(state["icon"] ?? "-")\" iconNew=\"\(iconText)\"")
        app.terminate()
        app = self.app(["IPHONEBLOG_START_TAB": "foryou"]); app.launch()
        sleep(5)
        attach(app, "new-foryou")
        app.terminate()
        // The long unread thread: still unread on the server (its row in room A is read below).
        let lastUnread = state["lastUnread"] as? String ?? ""
        let covered = (try? TestServer.signIn(1).receiptsCover(lastUnread, in: roomA, thread: state["unreadRoot"] as? String)) ?? nil

        // Room A with its draft, the read thread, and room B (opened last: opening reads it).
        app = self.app(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": roomA]); app.launch()
        let roomAOpens = text(app, "Gelesen A \(stamp)").waitForExistence(timeout: 120)
        let composer = app.textViews["room-message_composer"].firstMatch
        _ = composer.waitForExistence(timeout: 20)
        let draft = (composer.value as? String ?? "").contains("Entwurf \(stamp)")
        attach(app, "new-room-A")
        // The long thread's row under its root (14 + 1 replies, the last one a mention). From 1.2 on
        // there is no Threads tab; the room shows the thread's state.
        let row = app.buttons.matching(identifier: "thread-row")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Thread, 15 Antworten")).firstMatch
        lines.append("longThreadReadOnServer=\(covered.map { "\($0)" } ?? "?") longThreadRow=\"\(row.exists ? row.label : "-")\"")
        app.terminate()
        app = self.app(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(roomA)|\(state["readRoot"] as? String ?? "")"]); app.launch()
        let threadOpens = text(app, "Antwort gelesen \(stamp)").waitForExistence(timeout: 120)
        let threadDraft = text(app, "Fadenentwurf \(stamp)").waitForExistence(timeout: 20)
        attach(app, "new-thread-read")
        app.terminate()

        let me = try TestServer.signIn(1)
        let unreadB = (try? me.notificationCount(in: roomB)) ?? -1, unreadA = (try? me.notificationCount(in: roomA)) ?? -1
        app = self.app(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": roomB]); app.launch()
        let roomBOpens = text(app, "Ungelesen B2 \(stamp)").waitForExistence(timeout: 120)
        attach(app, "new-room-B")
        let pushers = (try? pushers()) ?? -1
        let draftBefore = (state["draftKept"] ?? state["draft11Kept"]) as? Bool ?? false
        let threadDraftBefore = state["threadDraftKept"] as? Bool ?? false
        lines.append("roomAOpens=\(roomAOpens) draftKept=\(draft) threadDraftKept=\(threadDraft) (kept by the store version itself: \(draftBefore), \(threadDraftBefore)) threadOpens=\(threadOpens) roomBOpens=\(roomBOpens)")
        lines.append("server unread A \(state["unreadA"] ?? "-")→\(unreadA), B \(state["unreadB"] ?? "-")→\(unreadB); pushers \(state["pushers"] ?? "-")→\(pushers)")
        note("upd new " + lines.joined(separator: " | "))
        XCTAssertTrue(roomAOpens && threadOpens && roomBOpens && covered != true, lines.joined(separator: " | "))
        // What the store version kept over a restart of its own must be there after the update too.
        XCTAssertTrue(draft || !draftBefore, "the room's draft is gone: " + lines.joined(separator: " | "))
        XCTAssertTrue(threadDraft || !threadDraftBefore, "the thread's draft is gone: " + lines.joined(separator: " | "))
        if state["sameCounts"] as? Bool == true {
            XCTAssertEqual(unreadB, state["unreadB"] as? Int, "room B's unread count on the server changed before it was opened")
        }
    }

    /// The first start after the update, nothing opened; with the server not answering when the
    /// run holds it (UPD_OFFLINE=1).
    func testCFirstStartOffline() throws {
        let name = ProcessInfo.processInfo.environment["UPD_OFFLINE"] == "1" ? "new-offline" : "new-first"
        let (app, lines) = try firstStart(name)
        attach(app, name + "-chat")
        note("upd " + name + " " + lines.joined(separator: " | "))
    }

    /// The new version installed fresh on another simulator, the same account signed in anew: its badge,
    /// read after the updated one's first start and before anything is opened there.
    func testDFreshInstallBadge() throws {
        let app = TestApp.launch(["IPHONEBLOG_EXPOSE_BADGES": "1", "IPHONEBLOG_START_TAB": "chat"], fresh: true)
        let signedIn = app.tabBars.buttons["Für dich"].waitForExistence(timeout: 120)
        let badge = app.descendants(matching: .any)["debug.badges"]
        var last = "", same = 0
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline && same < 10 {
            let now = badge.exists ? badge.label : "-"
            same = now == last ? same + 1 : 0
            last = now
            Thread.sleep(forTimeInterval: 1)
        }
        attach(app, "new-fresh-chat")
        note("upd fresh signedIn=\(signedIn) badgesFresh=\"\(last)\" settled=\(same >= 10)")
        XCTAssertTrue(signedIn, "the fresh install did not sign in")
    }

    private func pushers() throws -> Int {
        let base = try XCTUnwrap(env["IPHONEBLOG_TEST_HOMESERVER"])
        var request = URLRequest(url: URL(string: "\(base)/_matrix/client/v3/login")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "type": "m.login.password", "identifier": ["type": "m.id.user", "user": env["IPHONEBLOG_TEST_USER"] ?? ""],
            "password": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
        ])
        let token = try XCTUnwrap(Self.json(request)["access_token"] as? String)
        var get = URLRequest(url: URL(string: "\(base)/_matrix/client/v3/pushers")!)
        get.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return (try Self.json(get)["pushers"] as? [Any])?.count ?? -1
    }

    private static func json(_ request: URLRequest) throws -> [String: Any] {
        var result: Data?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, _, _ in result = data; done.signal() }.resume()
        _ = done.wait(timeout: .now() + 30)
        return (try JSONSerialization.jsonObject(with: result ?? Data("{}".utf8))) as? [String: Any] ?? [:]
    }
}
