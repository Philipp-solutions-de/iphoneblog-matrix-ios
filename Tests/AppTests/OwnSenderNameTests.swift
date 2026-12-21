@testable import IBChatKit
import MatrixRustSDK
import XCTest

/// The first comment of a discussion is drawn at once, before any profile of its writer is known
/// in that room. It must show the writer's own display name, not the short ID ("@lena"), which
/// flashed until the name arrived (ios#456, reported again on build 964).
final class OwnSenderNameTests: XCTestCase {
    private let me = "@lena:example.org"

    override func setUp() { ChatKitOwnProfile.set(userID: me, displayName: "Lena Hoffmann") }
    override func tearDown() { ChatKitOwnProfile.set(userID: nil, displayName: nil) }

    /// The pending first comment: no earlier own row to take the name from.
    func testOwnPendingRowShowsTheOwnName() {
        let sender = TimelineItemSender.own(me)
        XCTAssertEqual(sender.displayName, "Lena Hoffmann")
    }

    /// The SDK's echo of the same comment, while the room has no member event for the writer yet.
    func testOwnEchoWithoutProfileShowsTheOwnName() {
        for profile in [ProfileDetails.pending, .unavailable] {
            let sender = TimelineItemSender(senderID: me, senderProfile: profile)
            XCTAssertEqual(sender.displayName, "Lena Hoffmann")
        }
    }

    /// Anyone else without a profile keeps the short ID; a loaded profile always wins.
    func testOthersAndLoadedProfilesAreUnchanged() {
        let other = TimelineItemSender(senderID: "@max:example.org", senderProfile: .pending)
        XCTAssertNil(other.displayName)
        let ready = TimelineItemSender(senderID: me, senderProfile: .ready(displayName: "Lena H.",
                                                                          displayNameAmbiguous: false,
                                                                          avatarUrl: nil, status: nil, call: nil))
        XCTAssertEqual(ready.displayName, "Lena H.")
    }

    /// Signed out: nothing of the last account is shown.
    func testSignedOutShowsNoName() {
        ChatKitOwnProfile.set(userID: nil, displayName: nil)
        XCTAssertNil(TimelineItemSender.own(me).displayName)
    }
}
