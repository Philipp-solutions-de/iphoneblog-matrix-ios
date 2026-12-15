import XCTest
@testable import iphoneblog

/// The short-lived clients of the share sheet and a push's buttons, without a stored session
/// (ios#403): each says "signed out" in its own words and opens nothing.
final class ExtensionClientTests: XCTestCase {
    /// A keychain item nobody wrote: no session.
    private let empty = SessionStore(service: "extension-client-tests.\(UUID().uuidString)", accessGroup: nil)

    func testShareWithoutSessionIsSignedOut() async {
        do {
            try await ShareSender(store: empty).send(roomID: "!r:x", text: "Hallo", pictures: [])
            XCTFail("sent without a session")
        } catch ShareError.signedOut {
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    func testPushActionWithoutSessionHasNone() async {
        do {
            _ = try await StandalonePort.open(roomID: "!r:x", store: empty)
            XCTFail("opened without a session")
        } catch SessionStoreError.noSession {
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }
}
