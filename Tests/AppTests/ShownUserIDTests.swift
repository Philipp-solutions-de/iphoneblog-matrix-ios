import IBChatKit
@testable import iphoneblog
import XCTest

/// #356: the app shows a user ID without its server part, as ＠name; a mention still sends the
/// full ID.
final class ShownUserIDTests: XCTestCase {
    func testAppShowsTheLocalpartWithItsAtSign() {
        XCTAssertEqual(MentionsModel.shownID("@tester:iphoneblog.de"), "@tester")
        XCTAssertEqual(MentionsModel.shownID("@test.user-2:localhost:8448"), "@test.user-2")
    }

    func testMentionListShowsTheSameForm() {
        XCTAssertEqual(ChatMentionScope.shownID("@tester:iphoneblog.de"), "@tester")
        XCTAssertEqual(ChatMentionScope.shownID("@test.user-2:localhost:8448"), "@test.user-2")
        XCTAssertEqual(ChatMentionScope.shownID("tester:iphoneblog.de"), "@tester")
    }

    /// The name picked from the list goes out as a link to the full ID, in the body's HTML and in
    /// m.mentions.
    func testSentMentionKeepsTheFullID() throws {
        let id = "@tester:iphoneblog.de"
        let typed = ChatMentionScope.sentText(name: "Tester", link: "https://matrix.to/#/\(id)", allowed: true)
        let caption = try XCTUnwrap(ComposerText.caption("Hallo \(typed)"))
        XCTAssertEqual(caption.userIDs, [id])
        XCTAssertEqual(caption.html?.contains(#"href="https://matrix.to/#/@tester:iphoneblog.de""#), true)
        XCTAssertEqual(caption.body, "Hallo Tester")
    }
}
