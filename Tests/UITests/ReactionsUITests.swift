import XCTest

/// Reacting without the long press: the small button on a message's header offers the web
/// chat's quick reactions, 👍 👀 🙌, and "Reaktion hinzufügen" for the full emoji picker
/// (Shim/QuickReactions.swift). The chosen emoji arrives on the server as the tester's m.reaction.
final class ReactionsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// One tap on a quick reaction sends it; the bar shows the web's three, in its order, and
    /// the add-reaction button after them, each at least 44 pt.
    func testQuickReactionIsSentWithOneTap() throws {
        let (app, credentials) = try openChannel()
        XCTAssertTrue(app.buttons.matching(identifier: "row-react").firstMatch.waitForExistence(timeout: 30), "no react button on a message")
        // The only one on screen can lie under the room's bar, where a tap opens the next room
        // (ios#643): then earlier messages come down.
        for _ in 0..<5 where !waitUntil(timeout: 3, { self.reachableReact(app) != nil }) { app.swipeDown(velocity: .slow) }
        try XCTUnwrap(reachableReact(app), "no react button between the bar and the composer").tap()

        let quick = app.buttons.matching(identifier: "quick-reaction")
        XCTAssertTrue(quick.firstMatch.waitForExistence(timeout: 10), "no quick reactions")
        let buttons = quick.allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertEqual(buttons.count, 3)
        for (button, key) in zip(buttons, ["👍", "👀", "🙌"]) {
            XCTAssertTrue(button.label.contains(key), "\(button.label) is not \(key)")
        }
        let addButton = app.buttons.matching(identifier: "add-reaction").firstMatch
        XCTAssertTrue(addButton.exists, "no add-reaction button")
        XCTAssertEqual(addButton.label, "Reaktion hinzufügen")
        XCTAssertGreaterThan(addButton.frame.minX, buttons.last!.frame.minX, "the add-reaction button is not after the quick reactions")
        for button in buttons + [addButton] {
            XCTAssertGreaterThanOrEqual(button.frame.width, 44, button.label)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, button.label)
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "quick-reactions"
        shot.lifetime = .keepAlways
        add(shot)

        // One the tester has not given yet: a tap on one already given takes it back.
        let target = try XCTUnwrap(buttons.first { $0.label.hasPrefix("Mit ") }, "every quick reaction already given")
        let key = try XCTUnwrap(["👍", "👀", "🙌"].first { target.label.contains($0) })
        let before = Date()
        target.tap()
        XCTAssertTrue(addButton.waitForNonExistence(timeout: 5), "the quick reactions stayed open")
        XCTAssertTrue(try ownReactionArrived(credentials, key: key, after: before), "no \(key) on the server")
    }

    /// A message's react button that lies wholly below the room's bar, and above the composer and
    /// the connection's hint over it.
    private func reachableReact(_ app: XCUIApplication) -> XCUIElement? {
        let bar = app.buttons["one.roomBar.back"], hint = app.buttons["connection.retry"]
        let top = bar.exists ? bar.frame.maxY + 4 : 0
        let bottom = (hint.exists ? hint : app.textViews["room-message_composer"].firstMatch).frame.minY - 30
        return app.buttons.matching(identifier: "row-react").allElementsBoundByIndex.first {
            !$0.frame.isEmpty && $0.frame.minY >= top && $0.frame.maxY <= bottom // not drawn: an empty frame
        }
    }

    private struct Credentials { let server, user, password: String }

    private func openChannel() throws -> (XCUIApplication, Credentials) {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_START_ROOM": env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "",
        ])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "channel did not open")
        return (app, Credentials(server: server, user: user, password: password))
    }

    /// The tester's m.reaction since `after`, with `key` when one is given.
    private func ownReactionArrived(_ credentials: Credentials, key: String?, after: Date) throws -> Bool {
        let (server, user, password) = (credentials.server, credentials.user, credentials.password)
        func call(_ path: String, method: String, token: String?, body: [String: Any]?) throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: server + path)))
            request.httpMethod = method
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            var result: Data?
            let done = expectation(description: path)
            URLSession.shared.dataTask(with: request) { data, _, _ in result = data; done.fulfill() }.resume()
            wait(for: [done], timeout: 20)
            return (try? JSONSerialization.jsonObject(with: result ?? Data()) as? [String: Any]) ?? [:]
        }
        let login = try call("/_matrix/client/v3/login", method: "POST", token: nil, body: [
            "type": "m.login.password", "identifier": ["type": "m.id.user", "user": user], "password": password,
        ])
        let token = try XCTUnwrap(login["access_token"] as? String)
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"]?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
        for _ in 0..<30 {
            let page = try call("/_matrix/client/v3/rooms/\(room)/messages?dir=b&limit=30", method: "GET", token: token, body: nil)
            let found = (page["chunk"] as? [[String: Any]] ?? []).contains { event in
                event["type"] as? String == "m.reaction" && (event["sender"] as? String)?.hasPrefix("@\(user):") == true
                    && (event["origin_server_ts"] as? Double ?? 0) / 1000 >= after.timeIntervalSince1970 - 5
                    && (key == nil || ((event["content"] as? [String: Any])?["m.relates_to"] as? [String: Any])?["key"] as? String == key)
            }
            if found { return true }
            sleep(1)
        }
        return false
    }
}
