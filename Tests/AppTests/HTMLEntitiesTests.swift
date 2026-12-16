import XCTest
@testable import iphoneblog

/// One decoder for the character references in HTML (ios#394, on top of ios#384). The search
/// snippets, the captions and the lock screen's text decoded a short list each; the cases they
/// knew are pinned here, so they read as before, and they now know the rest too.
final class HTMLEntitiesTests: XCTestCase {
    // MARK: What each decoded before (pinned)

    func testSearchSnippet() {
        XCTAssertEqual(SearchMarkup.plain("&lt;b&gt; &amp; &quot;q&quot; it&#39;s it&#x27;s it&#039;s a&nbsp;b &amp;lt;"),
                       "<b> & \"q\" it's it's it's a b &lt;")
        XCTAssertEqual(SearchMarkup.plain("Fish & Chips &unknown;"), "Fish & Chips &unknown;")
    }

    func testCaption() {
        let vtt = WebVTT("""
        WEBVTT

        00:00:01.000 --> 00:00:03.000
        <i>a</i> &amp; b &lt;3 &gt; c&nbsp;d
        """)
        XCTAssertEqual(vtt.cues.first?.text, "a & b <3 > c d")
    }

    func testLockScreen() {
        XCTAssertEqual(PushText.fromHTML("&lt;b&gt; &amp; &quot;q&quot; it&#39;s it&apos;s a&nbsp;b &amp;lt;"),
                       "<b> & \"q\" it's it's a b &lt;")
    }

    // MARK: What they know now

    /// WordPress's typographic characters, which stood raw before.
    func testMoreEntities() {
        XCTAssertEqual(SearchMarkup.plain("Mehr&#8230; &#8220;x&#8221; &hellip; &ndash; &uuml;"), "Mehr… “x” … – ü")
        let vtt = WebVTT("""
        WEBVTT

        00:00:01.000 --> 00:00:03.000
        Na&#8230; &quot;so&quot;
        """)
        XCTAssertEqual(vtt.cues.first?.text, "Na… \"so\"")
        XCTAssertEqual(PushText.fromHTML("Na&#8230; &ndash; gut"), "Na… – gut")
    }

    /// The captions decoded `&amp;` first and then the rest, so `&amp;lt;` (a written "&lt;")
    /// became "<". One pass now, as everywhere else.
    func testCaptionDecodesOnce() {
        let vtt = WebVTT("""
        WEBVTT

        00:00:01.000 --> 00:00:03.000
        x &amp;lt; y
        """)
        XCTAssertEqual(vtt.cues.first?.text, "x &lt; y")
    }

    /// A non-breaking space: kept as one in rich text, a plain space in plain text.
    func testNonBreakingSpace() {
        XCTAssertEqual(HTMLEntities.decode("a&nbsp;b"), "a\u{00A0}b")
        XCTAssertEqual(HTMLEntities.decode("a&nbsp;b", nbsp: " "), "a b")
        XCTAssertEqual(HTMLEntities.decode("a&#160;b", nbsp: " "), "a\u{00A0}b", "only the named one, as before")
    }
}
