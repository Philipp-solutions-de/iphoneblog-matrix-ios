import IBChatKit
import XCTest

final class ComposerTextTests: XCTestCase {
    /// Thorsten's message (2026-11-16): the mention went out as a markdown link in `body`.
    func testMentionIsPlainInBodyAndALinkInHTML() {
        let typed = "Hey [Dominic](https://matrix.to/#/@dominic:iphoneblog.de) schau mal"
        XCTAssertTrue(ComposerText.hasMention(typed))
        XCTAssertEqual(ComposerText.plainBody(typed), "Hey Dominic schau mal")
        XCTAssertEqual(ComposerText.html(typed),
                       #"Hey <a href="https://matrix.to/#/@dominic:iphoneblog.de">Dominic</a> schau mal"#)
    }

    func testInlineMarkdownAndEscaping() {
        let typed = "**fett** & *schräg* `a<b` [Link](https://example.org)\nZeile 2"
        XCTAssertFalse(ComposerText.hasMention(typed))
        XCTAssertEqual(ComposerText.html(typed),
                       #"<strong>fett</strong> &amp; <em>schräg</em> <code>a&lt;b</code> <a href="https://example.org">Link</a><br>Zeile 2"#)
    }

    /// A mention picked from the list, then text (Alex's message, 2026-11-17): the composer's
    /// markdown, as Element X hands it over, becomes a plain body and a link in HTML.
    func testPickedMentionThenText() {
        let markdown = "[Kyrios](https://matrix.to/#/@kyrios:iphoneblog.de) Wir könnten das so machen"
        XCTAssertTrue(ComposerText.hasMention(markdown))
        XCTAssertEqual(ComposerText.plainBody(markdown), "Kyrios Wir könnten das so machen")
        XCTAssertEqual(ComposerText.html(markdown),
                       #"<a href="https://matrix.to/#/@kyrios:iphoneblog.de">Kyrios</a> Wir könnten das so machen"#)
    }

    /// A picture's caption with a mention (Philip, 2026-11-18): plain body, a link in HTML, and
    /// the person in m.mentions; a caption without one stays as typed.
    func testCaptionWithAMention() throws {
        let caption = try XCTUnwrap(ComposerText.caption("Bild für [Anna K.](https://matrix.to/#/@anna:localhost) und [Anna K.](https://matrix.to/#/@anna:localhost)"))
        XCTAssertEqual(caption.body, "Bild für Anna K. und Anna K.")
        XCTAssertEqual(caption.userIDs, ["@anna:localhost"])
        XCTAssertEqual(caption.html?.contains(#"<a href="https://matrix.to/#/@anna:localhost">Anna K.</a>"#), true)
        let plain = try XCTUnwrap(ComposerText.caption("Nur ein **Bild**"))
        XCTAssertEqual(plain.body, "Nur ein **Bild**")
        XCTAssertNil(plain.html)
        XCTAssertEqual(plain.userIDs, [])
        XCTAssertNil(ComposerText.caption(nil))
        XCTAssertNil(ComposerText.caption(""))
    }

    /// An edit starts from `body`, which holds a mention only as its name: the link comes back
    /// from `formatted_body`, so the composer shows the pill again (Alex O., 2026-12-04).
    func testAnEditGetsItsMentionsBack() {
        let body = "Hey Dominic und @Kyrios, schaut mal"
        let html = #"Hey <a href="https://matrix.to/#/@dominic:iphoneblog.de">Dominic</a> und "#
            + #"<a href="https://matrix.to/#/@kyrios:iphoneblog.de">@Kyrios</a>, schaut mal"#
        let editable = ComposerText.editable(body: body, html: html)
        XCTAssertEqual(editable, "Hey [Dominic](https://matrix.to/#/@dominic:iphoneblog.de) und "
                       + "[@Kyrios](https://matrix.to/#/@kyrios:iphoneblog.de), schaut mal")
        // Sent again, it is the same message.
        XCTAssertEqual(ComposerText.plainBody(editable), body)
        XCTAssertEqual(ComposerText.mentionedUserIDs(editable), ["@dominic:iphoneblog.de", "@kyrios:iphoneblog.de"])
    }

    func testAnEditOfTheSameNameTwiceLinksEachInTurn() {
        let body = "Anna fragt Anna"
        let html = #"<a href="https://matrix.to/#/@anna:x">Anna</a> fragt Anna"#
        XCTAssertEqual(ComposerText.editable(body: body, html: html), "[Anna](https://matrix.to/#/@anna:x) fragt Anna")
    }

    func testAnEditWithoutMentionsOrHTMLIsTheBody() {
        XCTAssertEqual(ComposerText.editable(body: "Nur Text", html: nil), "Nur Text")
        XCTAssertEqual(ComposerText.editable(body: "**fett**", html: "<strong>fett</strong>"), "**fett**")
        // An older message kept the link in its body already.
        let old = "Hey [Dominic](https://matrix.to/#/@dominic:x)"
        XCTAssertEqual(ComposerText.editable(body: old, html: #"Hey <a href="https://matrix.to/#/@dominic:x">Dominic</a>"#), old)
        // A name in the HTML that the body lacks is left out, not invented.
        XCTAssertEqual(ComposerText.editable(body: "Hallo", html: #"<a href="https://matrix.to/#/@x:y">X</a>"#), "Hallo")
        // A link to a room is not a person's mention.
        XCTAssertEqual(ComposerText.editable(body: "Siehe Raum", html: #"Siehe <a href="https://matrix.to/#/#raum:x">Raum</a>"#),
                       "Siehe Raum")
    }

    func testAnEditUnescapesTheName() {
        let body = "Hi Tom & Jerry"
        let html = #"Hi <a href="https://matrix.to/#/@tj:x">Tom &amp; Jerry</a>"#
        XCTAssertEqual(ComposerText.editable(body: body, html: html), "Hi [Tom & Jerry](https://matrix.to/#/@tj:x)")
    }

    /// The web chat writes numeric references (ios#595): the name was not found, and the edit
    /// lost the mention.
    func testAnEditKeepsAMentionWithNumericReferences() {
        func edit(_ name: String, _ label: String) -> String {
            ComposerText.editable(body: "Hi \(name), da?", html: #"Hi <a href="https://matrix.to/#/@tj:x">\#(label)</a>, da?"#)
        }
        XCTAssertEqual(edit("Tom & Jerry", "Tom &#38; Jerry"), "Hi [Tom & Jerry](https://matrix.to/#/@tj:x), da?")
        XCTAssertEqual(edit("\"TJ\" O'Neil…", "&#34;TJ&#34; O&#x27;Neil&#8230;"), "Hi [\"TJ\" O'Neil…](https://matrix.to/#/@tj:x), da?")
        XCTAssertEqual(edit("&#38;", "&amp;#38;"), "Hi [&#38;](https://matrix.to/#/@tj:x), da?")
    }
}
