import MatrixRustSDK
import XCTest
@testable import iphoneblog

final class SessionStoreTests: XCTestCase {
    func testBrandPointsAtOurServer() {
        // The live chat's server name, or the test chat's under it (the beta app).
        XCTAssertTrue(Brand.serverName == "iphoneblog.de" || Brand.serverName.hasSuffix(".iphoneblog.de"), Brand.serverName)
        XCTAssertTrue(Brand.homeserverURL.hasPrefix("https://"))
        XCTAssertTrue(Brand.oauthRedirectURI.hasPrefix(Brand.oauthRedirectScheme + ":"))
        XCTAssertEqual(Brand.pusherAppID, Brand.bundleID + ".ios.prod")
        XCTAssertLessThanOrEqual(Brand.appName.count, 12)
    }

    /// MAS accepts a custom redirect scheme only when it is the reverse of the client URI's host.
    func testRedirectSchemeIsReverseOfClientHost() throws {
        let host = try XCTUnwrap(URL(string: Brand.oauthClientURI)?.host())
        let reversed = host.split(separator: ".").reversed().joined(separator: ".")
        XCTAssertEqual(Brand.oauthRedirectScheme, reversed)
    }

    func testOAuthPagesShareTheClientHost() throws {
        let host = URL(string: Brand.oauthClientURI)?.host()
        for page in [Brand.oauthLogoURI, Brand.oauthTermsURI, Brand.oauthPolicyURI] {
            XCTAssertEqual(URL(string: page)?.host(), host, page)
        }
    }

    func testStoredSessionRoundTrip() throws {
        let stored = StoredSession(.init(accessToken: "a", refreshToken: "r", userId: "@x:iphoneblog.de",
                                         deviceId: "D", homeserverUrl: "https://example.org",
                                         oauthData: nil, slidingSyncVersion: .unstable),
                                   storeID: "s")
        let data = try JSONEncoder().encode(stored)
        let back = try JSONDecoder().decode(StoredSession.self, from: data)
        XCTAssertEqual(back, stored)
        XCTAssertEqual(back.sdkSession.slidingSyncVersion, .unstable)
        XCTAssertEqual(stored.slidingSyncVersion, "native", "the word builds before SDK 26.12 wrote and read")
    }

    /// A session stored by a build before SDK 26.12 ("native") still signs in on the same
    /// endpoint (ios#462).
    func testASessionStoredBeforeSDK2612ReadsAsUnstable() {
        XCTAssertEqual(StoredSession.sdkVersion("native"), .unstable)
        XCTAssertEqual(StoredSession.sdkVersion("stable"), .stable)
        XCTAssertEqual(StoredSession.sdkVersion("none"), .none)
    }

    // A member updating from the store version 1.1 (v1.1.0-rc2, SDK 26.11) keeps the keychain
    // item 1.1 wrote. These are that item's bytes as 1.1's JSONEncoder writes them (its
    // StoredSession: the same fields; nil fields left out; "/" escaped), with the shapes of a
    // generated account on the local test server and made-up tokens (ios#645, ios#638).
    // scripts/update-test.sh runs the whole update on a simulator.

    /// Browser sign-in (OAuth): oauthData is the SDK 26.11 string, a refresh token is stored.
    static let storedByTheStoreVersionOAuth = #"""
    {"accessToken":"mat_Inv3nt3dAcc3ssT0k3nF0rT3st_1a2b3c","refreshToken":"mar_Inv3nt3dR3fr3shT0k3n_4d5e6f","userID":"@tester:localhost","deviceID":"QWERTYUIOP","homeserverURL":"https:\/\/matrix.example.org","oauthData":"{\"client_id\":\"01JINVENTEDCLIENT0000000000\"}","slidingSyncVersion":"native","storeID":"6F1C2D3E-4A5B-4C6D-8E7F-901234567890"}
    """#

    /// Password sign-in on the test server: no refresh token, no oauthData (left out, not null).
    static let storedByTheStoreVersionPassword = #"""
    {"accessToken":"syt_dGVzdGVy_Inv3nt3dT0k3nAbCdEf_0xYz12","userID":"@tester:localhost","deviceID":"ASDFGHJKLZ","homeserverURL":"http:\/\/127.0.0.1:8222","slidingSyncVersion":"native","storeID":"0A1B2C3D-4E5F-4A6B-8C7D-8E9F0A1B2C3D"}
    """#

    private func restored(_ json: String) throws -> (StoredSession, Session) {
        let stored = try JSONDecoder().decode(StoredSession.self, from: Data(json.utf8))
        return (stored, stored.sdkSession)
    }

    func testASessionStoredByTheStoreVersionRestores() throws {
        let (stored, session) = try restored(Self.storedByTheStoreVersionOAuth)
        XCTAssertEqual(session.accessToken, "mat_Inv3nt3dAcc3ssT0k3nF0rT3st_1a2b3c")
        XCTAssertEqual(session.refreshToken, "mar_Inv3nt3dR3fr3shT0k3n_4d5e6f")
        XCTAssertEqual(session.userId, "@tester:localhost")
        XCTAssertEqual(session.deviceId, "QWERTYUIOP")
        XCTAssertEqual(session.homeserverUrl, "https://matrix.example.org")
        // The SDK reads this string at restore; SDK 26.12 keeps the format (one field, client_id).
        XCTAssertEqual(session.oauthData, #"{"client_id":"01JINVENTEDCLIENT0000000000"}"#)
        XCTAssertEqual(session.slidingSyncVersion, .unstable, "1.1's \"native\" is the same endpoint")
        XCTAssertEqual(stored.storeID, "6F1C2D3E-4A5B-4C6D-8E7F-901234567890", "the store 1.1 filled stays the one opened")
    }

    func testAPasswordSessionStoredByTheStoreVersionRestores() throws {
        let (stored, session) = try restored(Self.storedByTheStoreVersionPassword)
        XCTAssertNil(session.refreshToken)
        XCTAssertNil(session.oauthData)
        XCTAssertEqual(session.homeserverUrl, "http://127.0.0.1:8222")
        XCTAssertEqual(session.slidingSyncVersion, .unstable)
        XCTAssertEqual(stored.storeID, "0A1B2C3D-4E5F-4A6B-8C7D-8E9F0A1B2C3D")
    }

    /// The other way: right after an update, an older notification extension may still read what
    /// the new app wrote. The new version writes only the fields 1.1 knows, in 1.1's words.
    func testTheNewVersionWritesWhatTheStoreVersionReads() throws {
        let (stored, _) = try restored(Self.storedByTheStoreVersionOAuth)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(stored)) as? [String: Any]
        let fields11: Set = ["accessToken", "refreshToken", "userID", "deviceID", "homeserverURL",
                             "oauthData", "slidingSyncVersion", "storeID"]
        XCTAssertEqual(Set(try XCTUnwrap(written).keys), fields11)
        XCTAssertEqual(written?["slidingSyncVersion"] as? String, "native")
        let again = StoredSession(stored.sdkSession, storeID: stored.storeID)
        XCTAssertEqual(again, stored, "a session read and written again by the new version is unchanged")
    }

    func testKeychainAccessibilityIsDeviceOnly() {
        XCTAssertEqual(SessionStore.accessibility, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }
}
