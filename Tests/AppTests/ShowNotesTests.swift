import XCTest
@testable import iphoneblog

/// An episode's description shows the characters WordPress writes as entities (ios#384).
final class ShowNotesTests: XCTestCase {
    private func plain(_ html: String) -> String? {
        ShowNotes.text(html).map { String($0.characters) }
    }

    func testNumericEntities() {
        XCTAssertEqual(plain("<p>Mehr dazu&#8230; &#8220;Zitat&#8221; &#x2013; it&#039;s</p>"),
                       "Mehr dazu… “Zitat” – it's")
    }

    func testNamedEntities() {
        XCTAssertEqual(plain("<p>A &amp; B &lt;3 &quot;q&quot; &gt; a&nbsp;b &hellip; &ndash; &uuml;</p>"),
                       "A & B <3 \"q\" > a\u{00A0}b … – ü")
        XCTAssertEqual(plain("&amp;#8230; stays as written"), "&#8230; stays as written")
        XCTAssertEqual(plain("Fish & Chips &unknown; & more"), "Fish & Chips &unknown; & more")
    }

    func testALinksAddress() {
        let notes = ShowNotes.text(#"<a href="https://example.org/?a=1&#038;b=2">Link</a>"#)
        let link = notes?.runs.compactMap(\.link).first
        XCTAssertEqual(link?.absoluteString, "https://example.org/?a=1&b=2")
    }
}
