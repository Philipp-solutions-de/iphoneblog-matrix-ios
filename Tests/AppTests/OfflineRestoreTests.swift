import MatrixRustSDK
import XCTest
@testable import iphoneblog

/// A kept session builds its client without asking the server (ios#573), and a failed start
/// signs out only when the sign-in service refused the session.
final class OfflineRestoreTests: XCTestCase {
    func testAKeptSessionAsksTheServerNothingWhileTheClientIsBuilt() {
        XCTAssertEqual(MatrixClientFactory.versionBuilder(restoring: "native"), .none)
        XCTAssertEqual(MatrixClientFactory.versionBuilder(restoring: "stable"), .none)
    }

    func testASignInAndAKeptNoneStillDiscover() {
        XCTAssertEqual(MatrixClientFactory.versionBuilder(restoring: nil), .discoverUnstable)
        XCTAssertEqual(MatrixClientFactory.versionBuilder(restoring: "none"), .discoverUnstable)
    }

    /// The fault itself: a kept session against a server nobody answers for. With discovery the
    /// build failed; built for the kept session it restores, and the session keeps its version.
    func testAKeptSessionRestoresWithoutAServer() async throws {
        let storeID = "offline-test-\(UUID().uuidString)"
        defer { MatrixClientFactory.deleteStore(storeID: storeID) }
        // Port 9 on this machine: nothing listens, every connection is refused.
        let stored = Session(accessToken: "token", refreshToken: nil, userId: "@member:localhost", deviceId: "DEVICE",
                             homeserverUrl: "http://127.0.0.1:9", oauthData: nil, slidingSyncVersion: .unstable)
        // The app's builder takes the multi-process lock, which needs a session delegate; this
        // one keeps the session in memory, the keychain is not touched.
        let client = try await MatrixClientFactory.makeClient(homeserverURL: stored.homeserverUrl, storeID: storeID,
                                                              sessionDelegate: MemorySessionDelegate(stored),
                                                              restoring: "native")
        try await client.restoreSession(session: stored)
        XCTAssertEqual(try client.userId(), "@member:localhost")
        XCTAssertEqual(try client.session().slidingSyncVersion, .unstable, "the kept session's version is not the client's")
    }

    func testOnlyTheSignInServicesRefusalEndsTheSession() {
        struct Failure: Error, CustomStringConvertible { let description: String }
        let failure = { AppModel.restoreFailure(Failure(description: $0), offline: false) }
        XCTAssertEqual(failure("OAuth(RefreshToken(ErrorResponse { error: invalid_grant }))"), .refused)
        // A token error alone proves nothing (AuthGuard), a 403 is about one request.
        XCTAssertEqual(failure("Api(Server(ClientApi(Error { status_code: 401, body: Standard { kind: M_UNKNOWN_TOKEN } })))"), .other)
        XCTAssertEqual(failure("Api(Server(ClientApi(Error { status_code: 403, body: Standard { kind: M_FORBIDDEN } })))"), .other)
        XCTAssertEqual(failure("Store(Sqlite(\"database is locked\"))"), .other)
    }

    func testANetworkErrorWaitsForTheNetwork() {
        struct Failure: Error, CustomStringConvertible { let description: String }
        let failure = { AppModel.restoreFailure(Failure(description: $0), offline: false) }
        XCTAssertEqual(failure("Http(reqwest::Error { kind: Request, source: ConnectError(\"tcp connect error\", Os { code: 61, kind: ConnectionRefused }) })"), .network)
        XCTAssertEqual(failure("operation timed out"), .network)
        XCTAssertEqual(AppModel.restoreFailure(URLError(.notConnectedToInternet), offline: false), .network)
        XCTAssertEqual(AppModel.restoreFailure(URLError(.badServerResponse), offline: false), .other)
        // Offline by the system's own word: whatever the error says.
        XCTAssertEqual(AppModel.restoreFailure(Failure(description: "Store(…)"), offline: true), .network)
    }
}

/// A session delegate that keeps the session in memory, for a test client.
private final class MemorySessionDelegate: ClientSessionDelegate, @unchecked Sendable {
    private var session: Session
    init(_ session: Session) { self.session = session }
    func retrieveSessionFromKeychain(userId: String) throws -> Session { session }
    func saveSessionInKeychain(session: Session) { self.session = session }
}
