import MatrixRustSDK
import SwiftUI
import XCTest
@testable import iphoneblog

/// Row building for #two: the text as drawn (HTML allow-list, links, pills), the menu's rules,
/// the composer intent and the layout's rules for hidden events and threads.
@MainActor
final class OwnRowBuildingTests: XCTestCase {
    private let me = "@tester:x"

    // MARK: Plain bodies and links

    func testPlainBodyMakesLinks() {
        let text = OwnRichText.plain("Siehe https://www.iphoneblog.de/a, www.apple.com und anna@example.de.")
        XCTAssertEqual(String(text.characters), "Siehe https://www.iphoneblog.de/a, www.apple.com und anna@example.de.")
        XCTAssertEqual(links(text), ["https://www.iphoneblog.de/a", "https://www.apple.com", "mailto:anna@example.de"])
    }

    func testClosingParenthesisOnlyWhenOpened() {
        XCTAssertEqual(links(OwnRichText.plain("(siehe https://x.de/a)")), ["https://x.de/a"])
        XCTAssertEqual(links(OwnRichText.plain("siehe https://x.de/a_(b)")), ["https://x.de/a_(b)"])
    }

    func testReplyFallbackAndBlankLinesGo() {
        let text = OwnRichText.plain("> <@anna:x> Frage\n> zweite Zeile\n\nAntwort\n\n\nNoch was")
        XCTAssertEqual(String(text.characters), "Antwort\nNoch was")
    }

    func testMaskedMailIsNoLink() {
        XCTAssertNil(OwnRichText.safeURL("mailto:a***@***.de"))
        XCTAssertNil(OwnRichText.safeURL("javascript:alert(1)"))
        XCTAssertEqual(OwnRichText.safeURL("https://x.de")?.absoluteString, "https://x.de")
    }

    // MARK: HTML

    func testHTMLKeepsFormatting() {
        let text = OwnRichText.html("<p><strong>fett</strong> und <em>schräg</em> und <code>www.x.de</code></p>", me: me)
        XCTAssertEqual(String(text.characters), "fett und schräg und www.x.de")
        XCTAssertEqual(intent(text, "fett"), .stronglyEmphasized)
        XCTAssertEqual(intent(text, "schräg"), .emphasized)
        XCTAssertEqual(intent(text, "www.x.de"), .code)
        XCTAssertTrue(links(text).isEmpty, "no link inside code")
    }

    func testMentionBecomesAPillWithItsName() {
        let html = #"Hallo <a href="https://matrix.to/#/%40anna%3Ax">Anna K.</a> und <a href="https://matrix.to/#/@tester:x">Tester</a>!"#
        let text = OwnRichText.html(html, me: me)
        XCTAssertEqual(String(text.characters), "Hallo @Anna K. und @Tester!")
        XCTAssertEqual(links(text), ["ownchat-user:@anna:x", "ownchat-user:@tester:x"])
    }

    func testDangerousAndReplyPartsGo() {
        let html = #"<mx-reply><blockquote>alt</blockquote></mx-reply><script>x()</script>Hi <a href="javascript:x()">da</a> <img alt="🙂" src="mxc://x"><font color="red">rot</font>"#
        let text = OwnRichText.html(html, me: me)
        XCTAssertEqual(String(text.characters), "Hi da 🙂rot")
        XCTAssertTrue(links(text).isEmpty)
    }

    func testListsQuotesAndBreaks() {
        let html = "<ul><li>eins</li><li>zwei</li></ul><ol start=\"3\"><li>drei</li></ol><blockquote>Zitat</blockquote>a<br>b"
        XCTAssertEqual(String(OwnRichText.html(html, me: me).characters), "• eins\n• zwei\n3. drei\n▎ Zitat\na\nb")
    }

    func testEntitiesAndWhitespace() {
        XCTAssertEqual(String(OwnRichText.html("a &amp; b &lt;3&#33;  \n  c&nbsp;d", me: me).characters), "a & b <3! c\u{00A0}d")
        XCTAssertEqual(String(OwnRichText.html("<pre><code>x  =\n  1</code></pre>", me: me).characters), "x  =\n  1")
    }

    func testFormattedBodyWinsOverPlain() {
        let text = OwnTimelineItem.text("**fett**", FormattedBody(format: .html, body: "<strong>fett</strong>"), me: me)
        XCTAssertEqual(String(text.rich.characters), "fett")
        XCTAssertEqual(text.plain, "**fett**")
        XCTAssertEqual(String(OwnTimelineItem.text("**fett**", nil, me: me).rich.characters), "**fett**")
    }

    func testMapsLink() {
        XCTAssertEqual(OwnTimelineItem.mapsURL("geo:52.52,13.40;u=10")?.absoluteString, "https://maps.apple.com/?ll=52.52,13.40")
        XCTAssertNil(OwnTimelineItem.mapsURL("https://x.de"))
    }

    // MARK: Menu and composer

    func testWhatTheMenuOffers() {
        let own = message(isOwn: true)
        XCTAssertTrue(own.canBeAnswered)
        XCTAssertTrue(own.canBeEdited)
        XCTAssertTrue(own.canBeDeleted)
        let other = message(isOwn: false)
        XCTAssertTrue(other.canBeAnswered)
        XCTAssertFalse(other.canBeEdited)
        XCTAssertFalse(other.canBeDeleted)
        var echo = message(isOwn: true)
        echo.eventID = nil
        echo.transactionID = "t1"
        XCTAssertFalse(echo.canBeAnswered, "a local echo cannot be answered yet")
        XCTAssertFalse(echo.canBeEdited)
        XCTAssertTrue(echo.canBeDeleted, "a message still sending can be taken back")
        var gone = message(isOwn: true)
        gone.content = .deleted
        XCTAssertFalse(gone.canBeAnswered)
        XCTAssertFalse(gone.canBeDeleted)
    }

    func testComposerIntent() {
        let reply = OwnComposerIntent(kind: .reply, message: message(isOwn: false, text: "Frage?"))
        XCTAssertEqual(reply.title, "Antwort an Anna K.")
        XCTAssertEqual(reply.preview, "Frage?")
        XCTAssertEqual(reply.text, "")
        XCTAssertEqual(reply.eventID, "$1")
        let edit = OwnComposerIntent(kind: .edit, message: message(isOwn: true, text: "Tipfehler"))
        XCTAssertEqual(edit.title, "Nachricht bearbeiten")
        XCTAssertEqual(edit.text, "Tipfehler")
        XCTAssertNotEqual(OwnComposerIntent(kind: .reply, message: message(isOwn: false)), reply, "each request is new")
    }

    func testPreviewLines() {
        XCTAssertEqual(OwnMessageContent.deleted.preview, "Nachricht gelöscht")
        XCTAssertEqual(OwnMessageContent.poll("Wann?").preview, "Umfrage: Wann?")
        XCTAssertEqual(OwnMessageContent.location(description: "", url: nil).preview, "Standort")
    }

    func testReactionPickerTakesOnlyOneEmoji() {
        XCTAssertTrue(OwnReactionPicker.isEmoji("👍"))
        XCTAssertTrue(OwnReactionPicker.isEmoji("❤️"))
        XCTAssertTrue(OwnReactionPicker.isEmoji("👍🏽"))
        XCTAssertFalse(OwnReactionPicker.isEmoji("a"))
        XCTAssertFalse(OwnReactionPicker.isEmoji("👍👍"))
        XCTAssertFalse(OwnReactionPicker.isEmoji("1"))
    }

    // MARK: Thread card

    func testThreadCardCountsTheServersNumber() {
        let line = OwnThreadLine(replies: 3)
        XCTAssertEqual(OwnThreadCardBody(line: line, name: nil, summary: nil, isUnread: false, open: {}).count, 3)
        let summary = OwnThreadSummary(replies: 3, lastReply: nil, latestIsOwn: false, repliers: 1, serverReplies: 90)
        XCTAssertEqual(OwnThreadCardBody(line: line, name: nil, summary: summary, isUnread: false, open: {}).count, 90)
        XCTAssertEqual(OwnThreadCardBody.replies(1), "1 Antwort")
        XCTAssertEqual(OwnThreadCardBody.replies(12), "12 Antworten")
    }

    // MARK: Layout

    func testHiddenEventsDoNotBreakARun() {
        let items = [
            item("1", message(isOwn: false)),
            OwnTimelineItem(id: "h", kind: .hidden),
            item("2", message(isOwn: false, event: "$2")),
        ]
        let rows = OwnTimelineLayout.rows(items)
        XCTAssertEqual(rows.map(\.id), ["1", "2"])
        XCTAssertEqual(rows.map(\.startsGroup), [true, false])
    }

    func testFirstThreadReplyNamesItsSender() {
        let items = [item("r", message(isOwn: false, event: "$root")), item("a", message(isOwn: false, event: "$a")),
                     item("b", message(isOwn: false, event: "$b"))]
        XCTAssertEqual(OwnTimelineLayout.rows(items, threadRootEventID: "$root").map(\.startsGroup), [true, true, false])
        XCTAssertEqual(OwnTimelineLayout.rows(items).map(\.startsGroup), [true, false, false])
    }

    // MARK: Helpers

    private func links(_ text: AttributedString) -> [String] {
        text.runs.compactMap { $0.link?.absoluteString }
    }

    private func intent(_ text: AttributedString, _ word: String) -> InlinePresentationIntent? {
        guard let range = text.range(of: word) else { return nil }
        return text[range].runs.first?.inlinePresentationIntent
    }

    private func message(isOwn: Bool, event: String = "$1", text: String = "Hallo") -> OwnMessage {
        OwnMessage(eventID: event, transactionID: nil, senderID: isOwn ? me : "@anna:x", senderName: isOwn ? "Tester" : "Anna K.",
                   isOwn: isOwn, date: Date(timeIntervalSince1970: 1_800_000_000),
                   content: .text(OwnText(rich: AttributedString(text), plain: text), style: .normal),
                   isEdited: false, reactions: [], sendState: .sent, threadRootEventID: nil, thread: nil, reply: nil)
    }

    private func item(_ id: String, _ message: OwnMessage) -> OwnTimelineItem {
        OwnTimelineItem(id: id, kind: .message(message))
    }
}
