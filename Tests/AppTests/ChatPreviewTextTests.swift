import IBChatKit
import XCTest

/// The Threads list's previews (phlp, #bugs 2026-11-30 22:15): mentions as names, never a bare
/// Matrix ID, and marked so the row draws them as pills.
@MainActor
final class ChatPreviewTextTests: XCTestCase {
    private let me = "@alex:iphoneblog.de"

    func testLinkWithTheIDAsTextShowsTheName() {
        let html = #"<a href="https://matrix.to/#/@dominic:iphoneblog.de">@dominic:iphoneblog.de</a> Die Buttons in den Einstellungen"#
        let preview = ChatPreviewText.make(body: "@dominic:iphoneblog.de Die Buttons in den Einstellungen", html: html, ownUserID: me) {
            $0 == "@dominic:iphoneblog.de" ? "Dominic" : nil
        }
        XCTAssertEqual(preview.text, "@Dominic Die Buttons in den Einstellungen")
        XCTAssertEqual(preview.mentions, [.init(name: "@Dominic", userID: "@dominic:iphoneblog.de", isMe: false)])
    }

    func testBareIDInBodyShowsTheNameOrLocalPart() {
        let known = ChatPreviewText.make(body: "@dominic:iphoneblog.de Die Buttons", html: nil, ownUserID: me) { _ in "Dominic" }
        XCTAssertEqual(known.text, "@Dominic Die Buttons")
        let unknown = ChatPreviewText.make(body: "@dominic:iphoneblog.de Die Buttons", html: nil, ownUserID: me) { _ in nil }
        XCTAssertEqual(unknown.text, "@dominic Die Buttons")
        XCTAssertEqual(unknown.mentions.map(\.name), ["@dominic"])
    }

    func testLinkTextIsKeptUntilTheNameIsKnownAndMyMentionIsMine() {
        let html = #"<a href="https://matrix.to/#/@alex:iphoneblog.de">Alex O.</a>, der Fix ist in Build 379"#
        let preview = ChatPreviewText.make(body: "Alex O., der Fix ist in Build 379", html: html, ownUserID: me) { _ in nil }
        XCTAssertEqual(preview.text, "@Alex O., der Fix ist in Build 379")
        XCTAssertEqual(preview.mentions, [.init(name: "@Alex O.", userID: me, isMe: true)])
    }

    func testMarkdownLinkAndPlainText() {
        let preview = ChatPreviewText.make(body: "[Kyrios](https://matrix.to/#/@kyrios:iphoneblog.de) schau mal", html: nil, ownUserID: me) { _ in nil }
        XCTAssertEqual(preview.text, "@Kyrios schau mal")
        let plain = ChatPreviewText.make(body: "Dominic wieso fehlen da 2 Folgen?", html: nil, ownUserID: me) { _ in nil }
        XCTAssertEqual(plain.text, "Dominic wieso fehlen da 2 Folgen?")
        XCTAssertTrue(plain.mentions.isEmpty)
    }

    func testMailAddressIsNoMention() {
        let preview = ChatPreviewText.make(body: "schreib an info@iphoneblog.de", html: nil, ownUserID: me) { _ in nil }
        XCTAssertEqual(preview.text, "schreib an info@iphoneblog.de")
    }

    /// Numeric references as the web chat writes them (ios#595): the row showed "&#38;".
    func testCharacterReferencesBecomeCharacters() {
        func text(_ html: String) -> String { ChatPreviewText.make(body: "", html: html, ownUserID: me) { _ in nil }.text }
        XCTAssertEqual(text("Rock &#38; Roll"), "Rock & Roll")
        XCTAssertEqual(text("&#34;so&#34; &#60;3"), "\"so\" <3")
        XCTAssertEqual(text("geht&#x27;s&#8230;"), "geht's…")
        XCTAssertEqual(text("a&nbsp;b &amp; c"), "a b & c", "&nbsp; is a plain space in a row")
        XCTAssertEqual(text("&amp;#38; &amp;lt;"), "&#38; &lt;", "decoded once: what somebody wrote stays")
    }

    /// A mention's name goes through the same text and is decoded once, not twice.
    func testAMentionsNameIsDecodedOnce() {
        func preview(_ label: String, name: String? = nil) -> ChatPreviewText {
            ChatPreviewText.make(body: "", html: #"Hi <a href="https://matrix.to/#/@tj:x">\#(label)</a>, da?"#, ownUserID: me) { _ in name }
        }
        XCTAssertEqual(preview("Tom &#38; Jerry").text, "Hi @Tom & Jerry, da?")
        XCTAssertEqual(preview("Tom &#38; Jerry").mentions.map(\.name), ["@Tom & Jerry"])
        XCTAssertEqual(preview("&amp;#38;").text, "Hi @&#38;, da?")
        XCTAssertEqual(preview("tj", name: "T&lt;J <3 <b>").text, "Hi @T&lt;J <3 <b>, da?", "a display name is plain text, no HTML")
        XCTAssertEqual(preview("tj", name: "T&lt;J <3 <b>").mentions.map(\.name), ["@T&lt;J <3 <b>"])
    }
}
