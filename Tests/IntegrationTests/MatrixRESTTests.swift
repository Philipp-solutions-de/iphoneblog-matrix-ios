import XCTest
@testable import iphoneblog

/// The app's own Matrix calls against a real Synapse (ios#399): what `ChatSession.api` and
/// `ChatSession.call` answer, and that every way the app and ChatKit write a room or event ID
/// into a path reaches the same event. Pinned before the calls moved onto one helper.
@MainActor
final class MatrixRESTTests: XCTestCase {
    func testOwnCallsAnswerWithTheirStatus() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let store = SessionStore(service: "matrix-rest-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: server, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else {
            return XCTFail("not signed in: \(model.errorMessage ?? "no message")")
        }

        // whoami: the token goes along.
        let who = try await session.api("GET", "/_matrix/client/v3/account/whoami")
        XCTAssertEqual(try Self.json(who)["user_id"] as? String, session.userID)

        // A room and a message, through `api` with a JSON body.
        let created = try Self.json(try await session.api("POST", "/_matrix/client/v3/createRoom",
                                                          body: Self.body(["name": "REST helper", "preset": "private_chat"])))
        let roomID = try XCTUnwrap(created["room_id"] as? String)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)

        // Every way of writing an ID into a path that the app and ChatKit used reaches the same
        // room and event.
        for (n, style) in Self.styles.enumerated() {
            let room = try XCTUnwrap(style.encode(roomID), style.name)
            let sent = try Self.json(try await session.api("PUT", "/_matrix/client/v3/rooms/\(room)/send/m.room.message/rest\(stamp)-\(n)",
                                                           body: Self.body(["msgtype": "m.text", "body": "REST \(n)"])))
            let eventID = try XCTUnwrap(sent["event_id"] as? String, style.name)
            let event = try XCTUnwrap(style.encode(eventID), style.name)
            let fetched = try Self.json(try await session.api("GET", "/_matrix/client/v3/rooms/\(room)/event/\(event)"))
            XCTAssertEqual(fetched["event_id"] as? String, eventID, style.name)
            XCTAssertEqual(fetched["room_id"] as? String, roomID, style.name)
        }

        // A missing event: `api` throws a bad server response and its status is 404.
        let room = try XCTUnwrap(Self.styles[0].encode(roomID))
        let missing = "/_matrix/client/v3/rooms/\(room)/event/%24missing\(stamp)"
        do {
            _ = try await session.api("GET", missing)
            XCTFail("a missing event answered")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .badServerResponse)
            XCTAssertEqual(Self.status(of: error, session: session), 404)
        }

        // Missing account data, as ThreadMarks and ArticleReads read it: 404, not a failure.
        let user404 = try XCTUnwrap(Self.styles[0].encode(session.userID))
        do {
            _ = try await session.api("GET", "/_matrix/client/v3/user/\(user404)/rooms/\(room)/account_data/de.iphoneblog.rest-test.\(stamp)")
            XCTFail("missing account data answered")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .badServerResponse)
            XCTAssertEqual(Self.status(of: error, session: session), 404)
        }

        // A 403: someone else's account data.
        do {
            _ = try await session.api("GET", "/_matrix/client/v3/user/%40nobody%3Alocalhost/account_data/m.direct")
            XCTFail("someone else's account data answered")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .badServerResponse)
            XCTAssertEqual(Self.status(of: error, session: session), 403)
        }

        // A 4xx pauses nothing: the next call goes through at once.
        let again = try Self.json(try await session.api("GET", "/_matrix/client/v3/account/whoami"))
        XCTAssertEqual(again["user_id"] as? String, session.userID)

        // `call` answers with the status instead of throwing.
        let (_, status) = try await session.call("GET", missing)
        XCTAssertEqual(status, 404)
        let (data, ok) = try await session.call("GET", "/_matrix/client/v3/account/whoami")
        XCTAssertEqual(ok, 200)
        XCTAssertEqual(try Self.json(data)["user_id"] as? String, session.userID)

        // Since ios#399: account data at ThreadMarks' path (user and room encoded) goes in and
        // comes back, and a read receipt at the mentions' path is taken.
        let marks = try XCTUnwrap(ThreadMarks.path(userID: session.userID, roomID: roomID))
        _ = try await session.api("PUT", marks, body: Self.body(["roots": ["$x"]]))
        let stored = try Self.json(try await session.api("GET", marks))
        XCTAssertEqual(stored["roots"] as? [String], ["$x"])
        let lastEvent = try Self.json(try await session.api("GET", "/_matrix/client/v3/rooms/\(MatrixREST.segment(roomID))/messages?dir=b&limit=1"))
        let newest = try XCTUnwrap((lastEvent["chunk"] as? [[String: Any]])?.first?["event_id"] as? String)
        let (_, receipt) = try await session.call("POST", "/_matrix/client/v3/rooms/\(MatrixREST.segment(roomID))/receipt/m.read/\(MatrixREST.segment(newest))",
                                                  body: Self.body(["thread_id": "main"]))
        XCTAssertEqual(receipt, 200)

        // ChatKit's way: the helper on its own with the session's token, as ChatThreadsList does.
        let token = try session.client.session().accessToken
        let threads = try XCTUnwrap(MatrixREST.request(homeserver: server,
                                                       path: "/_matrix/client/v1/rooms/\(MatrixREST.segment(roomID))/threads?include=participated&limit=100",
                                                       token: token))
        let answer = try await MatrixREST.send(threads)
        XCTAssertEqual(answer.status, 200)
        XCTAssertNotNil(try Self.json(answer.data)["chunk"])

        _ = try? await session.api("POST", "/_matrix/client/v3/rooms/\(room)/leave", body: Self.body([:]))
        await model.signOut()
    }

    // MARK: Helpers

    /// The ways the code wrote an ID into a path before ios#399.
    private struct Style {
        let name: String
        let encode: (String) -> String?
    }

    private static let styles: [Style] = [
        Style(name: "path minus /?#") {
            $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#")))
        },
        Style(name: "path minus !: (thread list room)") {
            $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "!:")))
        },
        Style(name: "path minus $: (thread list root)") {
            $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "$:")))
        },
        Style(name: "unreserved (own threads)") {
            $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))
        },
        Style(name: "alphanumerics") { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) },
        Style(name: "URL.appending(path:) (notification extension)") {
            URL(string: "http://h")?.appending(path: $0).path(percentEncoded: true).dropFirst().description
        },
        // Since ios#399, everywhere.
        Style(name: "MatrixREST.segment") { MatrixREST.segment($0) },
    ]

    private static func status(of error: URLError, session: ChatSession) -> Int? {
        MatrixREST.status(of: error)
    }

    private static func json(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func body(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }
}
