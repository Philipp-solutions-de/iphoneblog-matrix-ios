import XCTest
@testable import IBChatKit

/// The composer and imported Slack authors (hub#52): the hint's wording, when the text names one,
/// and how such a name goes out (plain text, no link, no m.mentions entry).
final class ImportedAuthorMentionTests: XCTestCase {
    func testOneSharedHint() {
        XCTAssertEqual(ImportedAuthor.mentionHint,
                       "Importierte Slack-Autoren kann man nicht erwähnen – sie bekommen keine Nachricht.")
    }

    func testTypedOrPastedNamesCount() {
        XCTAssertTrue(ImportedAuthor.isMentioned(in: "hallo @slack_u1:example.org"))
        XCTAssertTrue(ImportedAuthor.isMentioned(in: "@slack_u1"), "typed without the server")
        XCTAssertTrue(ImportedAuthor.isMentioned(in: "(@slack_u1)"))
        XCTAssertTrue(ImportedAuthor.isMentioned(in: "siehe https://matrix.to/#/@slack_u1:example.org"))
        XCTAssertTrue(ImportedAuthor.isMentioned(in: "https://matrix.to/#/%40slack_u1%3Aexample.org"))
    }

    func testOtherTextDoesNotCount() {
        XCTAssertFalse(ImportedAuthor.isMentioned(in: "hallo @member:example.org"))
        XCTAssertFalse(ImportedAuthor.isMentioned(in: "@slackfan war hier"))
        XCTAssertFalse(ImportedAuthor.isMentioned(in: "mail an team@slack_x.example"), "an email address is no mention")
        XCTAssertFalse(ImportedAuthor.isMentioned(in: "slack_u1 ohne @"))
        XCTAssertFalse(ImportedAuthor.isMentioned(in: ""))
    }

    func testTypedNameStaysAsWritten() {
        let text = "danke @slack_u1:example.org!"
        XCTAssertEqual(ImportedAuthor.plainMentions(markdown: text), text)
    }

    func testNamedLinkKeepsOnlyTheName() {
        XCTAssertEqual(ImportedAuthor.plainMentions(markdown: "danke [Jana M.](https://matrix.to/#/@slack_u1:example.org)!"),
                       "danke Jana M.!")
    }

    func testBareLinkBecomesTheUserID() {
        XCTAssertEqual(ImportedAuthor.plainMentions(markdown: "an https://matrix.to/#/%40slack_u1%3Aexample.org?via=example.org bitte"),
                       "an @slack_u1:example.org bitte")
        XCTAssertEqual(ImportedAuthor.plainMentions(markdown: "<https://matrix.to/#/@slack_u2:example.org>"),
                       "@slack_u2:example.org")
    }

    func testOtherLinksStay() {
        let text = "[Mia K.](https://matrix.to/#/@member:example.org) und https://matrix.to/#/!room:example.org"
        XCTAssertEqual(ImportedAuthor.plainMentions(markdown: text), text)
    }

    func testSeveralLinksInOneMessage() {
        let text = "[A](https://matrix.to/#/@slack_a:example.org), [Mia](https://matrix.to/#/@member:example.org), [B](https://matrix.to/#/@slack_b:example.org)"
        XCTAssertEqual(ImportedAuthor.plainMentions(markdown: text),
                       "A, [Mia](https://matrix.to/#/@member:example.org), B")
    }

    func testHTMLLinkBecomesItsName() {
        let html = #"Hallo <a href="https://matrix.to/#/@slack_u1:example.org">Jana M.</a> und <a href="https://matrix.to/#/@member:example.org">Mia</a>"#
        XCTAssertEqual(ImportedAuthor.plainMentions(html: html),
                       #"Hallo Jana M. und <a href="https://matrix.to/#/@member:example.org">Mia</a>"#)
    }

    func testImportedAuthorsAreNeverNotified() {
        XCTAssertEqual(ImportedAuthor.notified(["@slack_u1:example.org", "@member:example.org"]), ["@member:example.org"])
        XCTAssertEqual(ImportedAuthor.notified([]), [])
    }
}
