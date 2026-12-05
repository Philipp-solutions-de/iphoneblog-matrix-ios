import MatrixRustSDK
import XCTest
@testable import iphoneblog

/// The composer of tab "two": what goes out for text, mentions, replies and edits, without the SDK.
final class OwnComposerTests: XCTestCase {
    private func mention(_ text: String, _ pill: String, userID: String) -> ComposerMention {
        let range = (text as NSString).range(of: pill)
        return ComposerMention(range: range, userID: userID, name: String(pill.dropFirst()))
    }

    // MARK: Mentions

    func testMentionGoesOutAsNameLinkAndMentions() throws {
        let text = "Hallo @Anna Beispiel, schau mal"
        let message = try XCTUnwrap(ComposerMessage(text: text, mentions: [mention(text, "@Anna Beispiel", userID: "@anna:localhost")]))
        XCTAssertEqual(message.body, "Hallo Anna Beispiel, schau mal")
        XCTAssertFalse(message.body.contains("matrix.to"))
        XCTAssertEqual(message.html, "Hallo <a href=\"https://matrix.to/#/@anna:localhost\">Anna Beispiel</a>, schau mal")
        XCTAssertEqual(message.mentionedUserIDs, ["@anna:localhost"])
        XCTAssertEqual(message.action, .send)
    }

    func testTwoMentionsOfTheSamePersonNameThemOnce() throws {
        let text = "@Ben und @Ben"
        let first = ComposerMention(range: NSRange(location: 0, length: 4), userID: "@ben:localhost", name: "Ben")
        let second = ComposerMention(range: NSRange(location: 9, length: 4), userID: "@ben:localhost", name: "Ben")
        let message = try XCTUnwrap(ComposerMessage(text: text, mentions: [second, first]))
        XCTAssertEqual(message.body, "Ben und Ben")
        XCTAssertEqual(message.mentionedUserIDs, ["@ben:localhost"])
        XCTAssertEqual(message.html?.components(separatedBy: "matrix.to").count, 3)
    }

    func testMentionNameIsEscapedAndMarkdownAroundItWorks() throws {
        let text = "**Achtung** @A<b> und `code`"
        let message = try XCTUnwrap(ComposerMessage(text: text, mentions: [mention(text, "@A<b>", userID: "@a:localhost")]))
        XCTAssertEqual(message.html,
                       "<strong>Achtung</strong> <a href=\"https://matrix.to/#/@a:localhost\">A&lt;b&gt;</a> und <code>code</code>")
        XCTAssertEqual(message.body, "**Achtung** A<b> und `code`")
    }

    func testTextWithoutMentionsGoesTheMarkdownWay() throws {
        let message = try XCTUnwrap(ComposerMessage(text: "  **fett**\nzweite Zeile  ", mentions: []))
        XCTAssertNil(message.html)
        XCTAssertEqual(message.markdown, "**fett**\nzweite Zeile")
        XCTAssertEqual(message.mentionedUserIDs, [])
    }

    func testEmptyTextSendsNothing() {
        XCTAssertNil(ComposerMessage(text: " \n ", mentions: []))
        XCTAssertNil(ComposerMessage(text: "", mentions: []))
    }

    // MARK: Markdown

    func testMarkdownBlocks() {
        XCTAssertEqual(ComposerMarkdown.html("eins\nzwei"), "eins<br>zwei")
        XCTAssertEqual(ComposerMarkdown.html("Liste:\n- a\n- b"), "<p>Liste:</p><ul><li>a</li><li>b</li></ul>")
        XCTAssertEqual(ComposerMarkdown.html("1. a\n2. b"), "<ol><li>a</li><li>b</li></ol>")
        XCTAssertEqual(ComposerMarkdown.html("> zitat\n\ndanach"), "<blockquote>zitat</blockquote><p>danach</p>")
        XCTAssertEqual(ComposerMarkdown.html("```\nlet a = 1 < 2\n```"), "<pre><code>let a = 1 &lt; 2</code></pre>")
        XCTAssertEqual(ComposerMarkdown.html("<script>x</script>"), "&lt;script&gt;x&lt;/script&gt;")
        XCTAssertEqual(ComposerMarkdown.html("[Seite](https://iphoneblog.de)"), "<a href=\"https://iphoneblog.de\">Seite</a>")
        XCTAssertEqual(ComposerMarkdown.html("[böse](javascript:alert(1))"), "böse")
    }

    // MARK: Reply and edit

    func testReplyKeepsTheContentAndNamesTheEvent() throws {
        let message = try XCTUnwrap(ComposerMessage(text: "Genau so", mentions: [], action: .reply(eventID: "$root")))
        XCTAssertEqual(message.action, .reply(eventID: "$root"))
        XCTAssertEqual(message.body, "Genau so")
        XCTAssertNil(message.html)
    }

    func testEditReplacesTheGivenMessage() throws {
        let text = "Korrigiert, danke @Ben"
        let message = try XCTUnwrap(ComposerMessage(text: text, mentions: [mention(text, "@Ben", userID: "@ben:localhost")],
                                                    action: .edit(.eventId(eventId: "$mine"))))
        XCTAssertEqual(message.action, .edit(.eventId(eventId: "$mine")))
        XCTAssertEqual(message.body, "Korrigiert, danke Ben")
        XCTAssertEqual(message.mentionedUserIDs, ["@ben:localhost"])
        // An unsent echo is edited by its transaction ID.
        let echo = try XCTUnwrap(ComposerMessage(text: "neu", mentions: [], action: .edit(.transactionId(transactionId: "t1"))))
        XCTAssertEqual(echo.action, .edit(.transactionId(transactionId: "t1")))
    }

    // MARK: The "@" query

    func testMentionQueryOnlyAtAWordStart() {
        XCTAssertEqual(MentionQuery(text: "@an", caret: 3)?.query, "an")
        XCTAssertEqual(MentionQuery(text: "Hallo @", caret: 7)?.query, "")
        XCTAssertEqual(MentionQuery(text: "Hallo @an", caret: 9)?.range, NSRange(location: 6, length: 3))
        XCTAssertNil(MentionQuery(text: "mail@an", caret: 7))
        XCTAssertNil(MentionQuery(text: "@an na", caret: 6))
        XCTAssertNil(MentionQuery(text: "Hallo", caret: 5))
    }

    func testMentionQueryFiltersByNameOrIDAndCaps() {
        let members = (1...8).map { ComposerMember(userID: "@user\($0):localhost", name: "Name \($0)") }
            + [ComposerMember(userID: "@anna:localhost", name: "Anna")]
        XCTAssertEqual(MentionQuery(text: "@ann", caret: 4)?.filter(members).map(\.userID), ["@anna:localhost"])
        XCTAssertEqual(MentionQuery(text: "@USER3", caret: 6)?.filter(members).map(\.userID), ["@user3:localhost"])
        XCTAssertEqual(MentionQuery(text: "@", caret: 1)?.filter(members).count, 6)
    }

    // MARK: Pills

    func testPillsSurviveTheTextView() {
        let text = "Hi @Anna und @Ben"
        let mentions = [mention(text, "@Anna", userID: "@anna:localhost"), mention(text, "@Ben", userID: "@ben:localhost")]
        let attributed = ComposerTextView.attributed(text: text, mentions: mentions)
        XCTAssertEqual(ComposerTextView.mentions(in: attributed), mentions)
    }
}
