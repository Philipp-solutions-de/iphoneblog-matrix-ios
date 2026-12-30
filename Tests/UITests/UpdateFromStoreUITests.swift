import XCTest

/// Update test, store version side (ios#638, scripts/update-test.sh): a member on 1.2.1 reads a room
/// and a thread, leaves a room, a thread and a mention unread, and writes a draft in both. What the app
/// shows is written to UPD_STATE for the new version's side, which installs over this app and checks it.
final class UpdateFromStoreUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testAPrepareOnTheStoreVersion() throws {
        let path = try XCTUnwrap(env["UPD_STATE"], "no UPD_STATE")
        let me = try TestServer.signIn(1), two = try TestServer.signIn(2)
        let roomA = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"]), roomB = try XCTUnwrap(env["IPHONEBLOG_TEST_ROOM2"])
        let stamp = Int.random(in: 100_000...999_999)
        try two.send("Gelesen A \(stamp)", in: roomA)
        let readRoot = try two.send("Faden gelesen \(stamp)", in: roomA)
        try two.send("Antwort gelesen \(stamp)", in: roomA, thread: readRoot)
        let unreadRoot = try two.send("Faden ungelesen \(stamp)", in: roomA)
        // Longer than a screen, so a wrong "read" after the update would show.
        for n in 1...14 { try two.send("Antwort ungelesen \(n) \(stamp)", in: roomA, thread: unreadRoot) }
        let lastUnread = try two.send("Antwort ungelesen \(stamp)", in: roomA, mention: me.userID, thread: unreadRoot)
        // The second account is not in room 2 (public) until it joins.
        try two.join(roomB)
        try two.send("Ungelesen B1 \(stamp)", in: roomB)
        try two.send("Ungelesen B2 \(stamp)", in: roomB, mention: me.userID)
        let text = { (app: XCUIApplication, s: String) in app.textViews.matching(NSPredicate(format: "value CONTAINS %@", s)).firstMatch }
        let badges = ["IPHONEBLOG_EXPOSE_BADGES": "1"]

        // Room A read, and a draft left in its composer.
        var app = TestApp.launch(badges.merging(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": roomA]) { $1 }, fresh: true)
        XCTAssertTrue(text(app, "Gelesen A \(stamp)").waitForExistence(timeout: 120), "room A did not open on 1.2.1")
        sleep(3)
        let composer = app.textViews["room-message_composer"].firstMatch
        var draft = false
        if composer.waitForExistence(timeout: 20) {
            composer.tap()
            composer.typeText("Entwurf \(stamp)")
            draft = true
            sleep(1)
        }
        attach(app, "store-room-A-with-draft")
        // 1.2.1 keeps a draft when the app leaves the foreground (willResignActive) or the room closes.
        XCUIDevice.shared.press(.home)
        sleep(3)
        app = TestApp.launch(badges.merging(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": roomA]) { $1 }, fresh: true)
        let again = app.textViews["room-message_composer"].firstMatch
        _ = again.waitForExistence(timeout: 60)
        sleep(2)
        let draftKept = (again.value as? String ?? "").contains("Entwurf \(stamp)")
        attach(app, "store-room-A-draft-after-restart")

        // The read thread.
        app = TestApp.launch(badges.merging(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(roomA)|\(readRoot)"]) { $1 })
        XCTAssertTrue(text(app, "Antwort gelesen \(stamp)").waitForExistence(timeout: 120), "the read thread did not open on 1.2.1")
        sleep(3)
        // A draft in the thread as well.
        let reply = app.textViews["Antworten…"].firstMatch
        var threadDraft = false
        if reply.waitForExistence(timeout: 20) {
            reply.tap()
            reply.typeText("Fadenentwurf \(stamp)")
            sleep(1)
            XCUIDevice.shared.press(.home)
            sleep(3)
            app = TestApp.launch(badges.merging(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "\(roomA)|\(readRoot)"]) { $1 }, fresh: true)
            threadDraft = text(app, "Fadenentwurf \(stamp)").waitForExistence(timeout: 60)
        }
        attach(app, "store-thread-read")

        // The list, as the member leaves it: room B, the other thread and the mention unread.
        app = TestApp.launch(badges.merging(["IPHONEBLOG_START_TAB": "chat"]) { $1 })
        sleep(8)
        attach(app, "store-before-chat")
        let badge = app.descendants(matching: .any)["debug.badges"]
        _ = badge.waitForExistence(timeout: 20)
        let before = badge.exists ? badge.label : ""
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "store-before-chat tree"
        tree.lifetime = .keepAlways
        add(tree)
        app = TestApp.launch(badges.merging(["IPHONEBLOG_START_TAB": "foryou"]) { $1 })
        sleep(5)
        attach(app, "store-before-foryou")
        // The number on the app icon, as the home screen shows it.
        XCUIDevice.shared.press(.home)
        sleep(2)
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = board.icons.matching(NSPredicate(format: "label CONTAINS 'iPhoneBlog'")).firstMatch
        let iconText = icon.exists ? "\(icon.label) | \(icon.value as? String ?? "-")" : "-"
        let home = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        home.name = "store-home-icon"
        home.lifetime = .keepAlways
        add(home)

        let state: [String: Any] = [
            "stamp": stamp, "roomA": roomA, "roomB": roomB, "readRoot": readRoot, "unreadRoot": unreadRoot,
            "badges": before, "draft": draft, "draftKept": draftKept, "threadDraftKept": threadDraft,
            // The new version counts as this one does: its numbers must come out the same.
            "store": "1.2.1", "sameCounts": true, "user": me.userID, "lastUnread": lastUnread, "icon": iconText,
            "pushers": (try? pushers(me)) ?? -1,
            "unreadB": (try? me.notificationCount(in: roomB)) ?? -1,
            "unreadA": (try? me.notificationCount(in: roomA)) ?? -1,
        ]
        try JSONSerialization.data(withJSONObject: state).write(to: URL(fileURLWithPath: path))
        let note = XCTAttachment(string: "upd 1.2.1 state \(state)")
        note.lifetime = .keepAlways
        add(note)
        app.terminate()
    }

    /// How many pushers the account has on the server (push registration).
    private func pushers(_ me: TestServer) throws -> Int {
        let login = try XCTUnwrap(env["IPHONEBLOG_TEST_HOMESERVER"])
        var request = URLRequest(url: URL(string: "\(login)/_matrix/client/v3/login")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "type": "m.login.password", "identifier": ["type": "m.id.user", "user": env["IPHONEBLOG_TEST_USER"] ?? ""],
            "password": env["IPHONEBLOG_TEST_PASSWORD"] ?? "",
        ])
        let token = try XCTUnwrap(Self.json(request)["access_token"] as? String)
        var get = URLRequest(url: URL(string: "\(login)/_matrix/client/v3/pushers")!)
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
