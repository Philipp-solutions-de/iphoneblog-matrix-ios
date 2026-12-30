@testable import IBChatKit
import XCTest

/// When a post counts as "only a link" (hub#252). The same cases as the web chat's (test/onlylink.test.ts).
@MainActor
final class ChatOnlyLinkTests: XCTestCase {
    private let page = "https://a.example/ein-artikel?x=1&y=2"
    private var inHTML: String { page.replacingOccurrences(of: "&", with: "&amp;") }
    private let builder = AttributedStringBuilder(mentionBuilder: MentionBuilder())

    private func link(_ body: String, html: String? = nil) -> ChatOnlyLink? {
        let shown = html.map { builder.fromHTML($0) } ?? builder.fromPlain(body)
        let item = TextRoomTimelineItem(id: .randomEvent, timestamp: .now, isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                        sender: .init(id: "@a:example.org"),
                                        content: .init(body: body, formattedBody: shown, formattedBodyHTMLString: html))
        return ChatOnlyLink(item.content, links: item.links) { $0.host() == "ipho.fi" }
    }

    private func link(html: String) -> ChatOnlyLink? { link(page, html: html) }

    func testOneAddressAndWhiteSpaceAroundIt() {
        XCTAssertEqual(link(page)?.url.absoluteString, page)
        XCTAssertEqual(link("\n  \(page) \n\n")?.text, page)
        XCTAssertEqual(link(html: "<p><a href=\"\(inHTML)\">\(inHTML)</a></p>\n")?.url.absoluteString, page)
        XCTAssertEqual(link(html: "<a href=\"\(inHTML)\">\(inHTML)</a><br>")?.url.absoluteString, page)
        XCTAssertNotNil(link(html: inHTML))
        XCTAssertNotNil(link("http://a.example"))
        XCTAssertNotNil(link("HTTPS://A.example/x"))
    }

    func testWWWWithoutASchemeAndUmlauts() {
        XCTAssertNotNil(link("www.a.example/x"))
        // The line opens and names the address itself, not the app's question before it.
        XCTAssertEqual(link("www.a.example/x", html: "<a href=\"http://www.a.example/x\">www.a.example/x</a>")?.url.absoluteString, "http://www.a.example/x")
        XCTAssertNil(link("www.a.example/x", html: "<a href=\"http://www.b.example/x\">www.a.example/x</a>"))
        XCTAssertNotNil(link("https://a.example/wiki/Köln"))
        XCTAssertNotNil(link("x", html: "<a href=\"https://a.example/wiki/K%C3%B6ln\">https://a.example/wiki/Köln</a>"))
    }

    /// The reply's own words count, not the quote in front.
    func testAReply() {
        XCTAssertNotNil(link(html: "<mx-reply><blockquote>Was meinst du?</blockquote></mx-reply><a href=\"\(inHTML)\">\(inHTML)</a>"))
    }

    func testAnythingBesideTheLink() {
        for body in ["Schau: \(page)", "\(page) 👍", "(\(page))", "\(page)!", "\(page)\n\(page)", "\(page) https://b.example/", "nur Text", ""] {
            XCTAssertNil(link(body), body)
        }
        XCTAssertNil(link(html: "<a href=\"https://matrix.to/#/@b:example.org\">Ben</a> <a href=\"\(inHTML)\">\(inHTML)</a>"))
        XCTAssertNil(link(html: "<a href=\"\(inHTML)\">\(inHTML)</a><a href=\"\(inHTML)\">\(inHTML)</a>"))
    }

    func testALinkWithWordsOfItsOwn() {
        XCTAssertNil(link(html: "<a href=\"\(inHTML)\">Der Artikel</a>"))
        XCTAssertNil(link(html: "<a href=\"\(inHTML)\">a.example</a>"))
        XCTAssertNil(link(html: "<a href=\"https://boese.example/\">https://bank.example/</a>"))
        XCTAssertNil(link(html: "<a href=\"http://a.example/\">https://a.example/</a>"))
    }

    func testInCodeAQuoteAListAHeadingBoldOrASpoiler() {
        let link = "<a href=\"\(inHTML)\">\(inHTML)</a>"
        for html in ["<code>\(inHTML)</code>", "<blockquote>\(link)</blockquote>", "<ul><li>\(link)</li></ul>", "<h1>\(link)</h1>",
                     "<strong>\(link)</strong>", "<span data-mx-spoiler>\(link)</span>"] {
            XCTAssertNil(self.link(html: html), html)
        }
    }

    func testAPlaceInThisChatAndAMailAddress() {
        for body in ["https://ipho.fi/r/foyer", "https://ipho.fi/r/foyer/$abc", "https://matrix.to/#/#foyer:example.org",
                     "https://matrix.to/#/@b:example.org", "a@example.org"] {
            XCTAssertNil(link(body), body)
        }
    }

    func testTheSiteIsTheHostOfTheAddress() {
        XCTAssertEqual(link("https://www.a.example/x")?.site, "a.example")
        XCTAssertEqual(link("https://m.a.example/x")?.site, "m.a.example")
    }

    func testAYouTubeVideosAddress() throws {
        for address in ["https://www.youtube.com/watch?v=abc", "https://m.youtube.com/watch?t=5&v=abc", "https://youtu.be/abc?t=5",
                        "https://youtube.com/shorts/abc", "https://www.youtube.com/live/abc"] {
            XCTAssertTrue(ChatOnlyLink.isYouTubeVideo(try XCTUnwrap(URL(string: address))), address)
        }
        for address in ["https://www.youtube.com/@kanal", "https://www.youtube.com/watch", "https://youtu.be/", "https://notyoutube.com/watch?v=abc",
                        "https://youtube.com.example/watch?v=abc", "https://www.youtube.com/playlist?list=abc"] {
            XCTAssertFalse(ChatOnlyLink.isYouTubeVideo(try XCTUnwrap(URL(string: address))), address)
        }
    }

    func testThePlayersAddress() throws {
        func page(_ address: String, _ startsPlaying: Bool = true) throws -> String? {
            ChatVideoPlayer.page(try XCTUnwrap(URL(string: address)), startsPlaying: startsPlaying)?.absoluteString
        }
        let player = "https://www.youtube-nocookie.com/embed/abc-_1?playsinline=1&rel=0"
        XCTAssertEqual(try page("https://www.youtube.com/watch?v=abc-_1"), player + "&autoplay=1")
        XCTAssertEqual(try page("https://youtu.be/abc-_1?si=x&t=90", false), player + "&start=90")
        XCTAssertEqual(try page("https://www.youtube.com/watch?v=abc-_1&t=1m30s", false), player + "&start=90")
        XCTAssertEqual(try page("https://www.youtube.com/watch?v=abc-_1&t=1h2s", false), player + "&start=3602")
        XCTAssertEqual(try page("https://www.youtube.com/watch?v=abc-_1&t=bald", false), player)
        XCTAssertNil(try page("https://www.youtube.com/watch?v=../x"))
        XCTAssertNil(try page("https://a.example/watch?v=abc"))
    }

    /// As YouTube answered on 2026-12-30.
    func testAVideosTitleInYouTubesDescription() {
        for (description, title) in [
            ("20M likes, 10M comments. \"Me at the zoo\"", "Me at the zoo"),
            ("111K likes, 5.2K comments. \"Big Buck Bunny 60fps 4K - Official Blen...", "Big Buck Bunny 60fps 4K - Official Blen…"),
            ("1 like. \"Er sagt \"Hallo\" zu mir\"", "Er sagt \"Hallo\" zu mir"),
            ("YouTube", nil), ("Teile deine Videos mit \"Freunden\" und Familie", nil), ("12 likes. \"\"", nil), ("", nil),
        ] as [(String, String?)] {
            XCTAssertEqual(ChatOnlyLink.quotedTitle(description), title, description)
        }
    }

    /// The page left its own title out, and only the site's name follows.
    func testATitleThatIsNone() {
        for title in [nil, "", " ", "- YouTube", " - YouTube", "| Example", "– Example"] { XCTAssertNil(ChatOnlyLink.title(title), title ?? "nil") }
        for title in ["YouTube", "Ein Video - YouTube", "-5 Grad in Berlin", "—", "Rune & Quill — PDF"] { XCTAssertEqual(ChatOnlyLink.title(title), title) }
    }
}
