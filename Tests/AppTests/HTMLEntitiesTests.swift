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
}
