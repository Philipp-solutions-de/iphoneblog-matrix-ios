@testable import IBChatKit
import XCTest

/// A picked mention is followed by a space, so the text typed next does not run into the
/// name ("Kyriosuff", #301).
final class MentionSpaceTests: XCTestCase {
    func testAPillAtTheEndGetsASpace() {
        let text = NSMutableAttributedString(string: "Hallo \u{FFFC}")
        XCTAssertEqual(ComposerToolbarViewModel.spaceAfterPill(in: text, at: 7), 1)
        XCTAssertEqual(text.string, "Hallo \u{FFFC} ")
    }

    func testAPillBeforeTextGetsASpace() {
        let text = NSMutableAttributedString(string: "\u{FFFC}uff")
        XCTAssertEqual(ComposerToolbarViewModel.spaceAfterPill(in: text, at: 1), 1)
        XCTAssertEqual(text.string, "\u{FFFC} uff")
    }

    func testAPillBeforeASpaceGetsNone() {
        let text = NSMutableAttributedString(string: "\u{FFFC} uff")
        XCTAssertEqual(ComposerToolbarViewModel.spaceAfterPill(in: text, at: 1), 0)
        XCTAssertEqual(text.string, "\u{FFFC} uff")
    }
}
