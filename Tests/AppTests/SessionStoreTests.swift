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

    func testKeychainAccessibilityIsDeviceOnly() {
        XCTAssertEqual(SessionStore.accessibility, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }
}
