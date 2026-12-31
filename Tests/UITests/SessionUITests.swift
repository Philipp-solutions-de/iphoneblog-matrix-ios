import XCTest

/// A session the server no longer knows (revoked, or the server reset) ends in the app too: it
/// signs out on this device and says so, instead of staying "signed in" with nothing working.
final class SessionUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private var fixture: String { env["IPHONEBLOG_FIXTURE"] ?? "http://127.0.0.1:8793" }

    func testRevokedSessionSignsOut() throws {
        // A second account (Anna): revoking the tester's tokens would disturb the tests after this one.
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER2"],
              let password = env["IPHONEBLOG_TEST_PASSWORD2"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat",
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            // The app signs out only while the sign-in service answers. The real one, on the
            // internet, made this test depend on it.
            "IPHONEBLOG_SIGN_IN_ISSUER": fixture + "/issuer/",
        ])
        // Anna has no #one: #one-Chat shows "Nur für #one-Mitglieder" with Abmelden.
        XCTAssertTrue(app.buttons["one.signOut"].waitForExistence(timeout: 120), "not signed in")

        let askedBefore = try issuerAsks()
        // Every device of the account loses its token, as when the sign-in service revokes them.
        try revokeAllSessions(server: server, user: user, password: password)

        // Signing out returns to the Blog tab (with a short notice); #one-Chat then offers the sign-in.
        let signedOut = app.buttons["one.signOut"].waitForNonExistence(timeout: 90)
        let asks = try issuerAsks() - askedBefore
        XCTAssertTrue(signedOut, "the app stayed signed in; it asked the sign-in service \(asks) times")
        XCTAssertGreaterThan(asks, 0, "the app did not ask the fixture's sign-in service")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "session-lost"
        shot.lifetime = .keepAlways
        add(shot)
        app.tabBars.buttons["one"].tap()
        XCTAssertTrue(app.buttons["one.signIn"].waitForExistence(timeout: 10), "#one-Chat does not offer the sign-in")
        // The next test signs in again with the same password, in a new launch: this app is
        // signed out now.
        SharedApp.drop()
    }

    /// How often the app asked the fixture whether the sign-in service answers.
    private func issuerAsks() throws -> Int {
        let data = try Data(contentsOf: XCTUnwrap(URL(string: fixture + "/calls")))
        let calls = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return calls["issuer_asks"] as? Int ?? 0
    }

    private func revokeAllSessions(server: String, user: String, password: String) throws {
        func call(_ path: String, token: String?, body: [String: Any]) throws -> (status: Int, body: [String: Any]) {
            var request = URLRequest(url: try XCTUnwrap(URL(string: server + path)))
            request.httpMethod = "POST"
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            var result: Data?, status = 0
            let done = expectation(description: path)
            URLSession.shared.dataTask(with: request) { data, response, _ in
                result = data
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                done.fulfill()
            }.resume()
            wait(for: [done], timeout: 20)
            return (status, (try? JSONSerialization.jsonObject(with: result ?? Data()) as? [String: Any]) ?? [:])
        }
        let login = try call("/_matrix/client/v3/login", token: nil, body: [
            "type": "m.login.password", "identifier": ["type": "m.id.user", "user": user], "password": password,
        ])
        let token = try XCTUnwrap(login.body["access_token"] as? String)
        let answer = try call("/_matrix/client/v3/logout/all", token: token, body: [:])
        XCTAssertEqual(answer.status, 200, "the server did not end the account's sessions")
    }
}
