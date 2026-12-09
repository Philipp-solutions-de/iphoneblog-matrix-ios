import XCTest
@testable import IBChatKit

/// Authors imported from Slack (hub#51): told by the `@slack_` namespace alone, never offered in the
/// ＠ list, and a pill of one goes out without a mention.
final class ImportedAuthorTests: XCTestCase {
    func testNamespaceDecides() {
        XCTAssertTrue(ImportedAuthor.isImported("@slack_u024bfr:example.org"))
        XCTAssertTrue(ImportedAuthor.isImported("@slack_:example.org"))
        XCTAssertFalse(ImportedAuthor.isImported("@member:example.org"))
        XCTAssertFalse(ImportedAuthor.isImported("@slackfan:example.org"), "only the importer's prefix counts")
        XCTAssertFalse(ImportedAuthor.isImported("@someone_slack_x:example.org"))
        XCTAssertFalse(ImportedAuthor.isImported("!slack_room:example.org"), "a room is no author")
        XCTAssertFalse(ImportedAuthor.isImported(""))
    }

    func testNeverOfferedOutsideADiscussion() {
        XCTAssertTrue(ChatMentionScope.mayMention("@member:example.org", participants: nil, team: []))
        XCTAssertFalse(ChatMentionScope.mayMention("@slack_u1:example.org", participants: nil, team: []))
    }

    func testNeverOfferedInADiscussionEvenAsParticipantOrTeam() {
        let imported = "@slack_u1:example.org"
        XCTAssertFalse(ChatMentionScope.mayMention(imported, participants: [imported], team: [imported]))
    }

    func testAPillOfAnImportedAuthorGoesOutAsPlainText() {
        let allowed = ChatMentionScope.mayMention("@slack_u1:example.org", participants: nil, team: [])
        XCTAssertEqual(ChatMentionScope.sentText(name: "Jana M.", link: "https://matrix.to/#/@slack_u1:example.org",
                                                 allowed: allowed), "Jana M.")
    }
}
