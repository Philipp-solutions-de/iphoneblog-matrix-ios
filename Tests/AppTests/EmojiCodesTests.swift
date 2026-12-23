import IBChatKit
import XCTest

/// An emoji by its code in the composer (hub#147): when the list opens, what it offers and what
/// stays as typed. The cases are those of the web chat (iphoneblog-chat-web,
/// test/emojicode.test.ts), so that both behave alike.
@MainActor
final class EmojiCodesTests: XCTestCase {
    /// The caret is at the end, or where "|" stands.
    private func at(_ marked: String) -> (text: String, caret: Int) {
        let text = marked.replacingOccurrences(of: "|", with: "")
        let caret = (marked as NSString).range(of: "|").location
        return (text, caret == NSNotFound ? (text as NSString).length : caret)
    }

    private func query(_ marked: String) -> String? {
        let (text, caret) = at(marked)
        return EmojiCodes.query(text, caret: caret)?.query
    }

    private func whole(_ marked: String, _ rows: [EmojiCodes.Row]) -> String? {
        let (text, caret) = at(marked)
        return EmojiCodes.wholeCode(rows, text, caret: caret)?.emoji.replacingOccurrences(of: "\u{FE0F}", with: "")
    }

    func testThePickersDataHoldsTheCodesMembersKnowFromSlack() async {
        let rows = await EmojiCodes.pickerRows()
        XCTAssertGreaterThan(rows.count, 1900)
        let codes = rows.flatMap(\.codes)
        XCTAssertEqual(Set(codes).count, codes.count, "a code names two emoji")
        let known = ["sweat_smile": "😅", "joy": "😂", "heart": "❤", "+1": "👍", "thumbsup": "👍", "tada": "🎉",
                     "thinking_face": "🤔", "white_check_mark": "✅", "pray": "🙏", "100": "💯", "de": "🇩🇪", "flag-at": "🇦🇹"]
        for (code, emoji) in known { XCTAssertEqual(whole(":\(code):", rows), emoji, code) }
    }

    func testTheListOpensAfterAColonAndTwoLetters() {
        XCTAssertNil(query(":s"))
        XCTAssertEqual(query(":sm"), "sm")
        XCTAssertEqual(query("Hallo :sweat_sm"), "sweat_sm")
        XCTAssertEqual(query("Hallo\n:sm"), "sm")
        XCTAssertEqual(query("(:sm"), "sm")
        XCTAssertEqual(query("😄:he"), "he", "right after an emoji")
        XCTAssertEqual(query("Hallo :sm| du"), "sm", "in the middle of a text")
        XCTAssertNil(query(":sm und"))
    }

    func testTimesWordsAddressesAndSmileysStayAsTyped() async {
        for text in ["10:30", "um 10:am", "Titel:so", "Größe:xl", "std::vector", "a_:sm", ":D", ":)", ":-)", ":DD", ":P", ";so", ":30",
                     "https://example.org/:id", "www.example.org/:id", "[Text](https:/x/:id", "[Text](:id"] {
            XCTAssertNil(query(text), text)
        }
        let rows = await EmojiCodes.pickerRows()
        for text in ["10:30:", "1:100:", "a:joy:", ":D:", ":gibtsnicht:", "::", ": joy:", "https://example.org/:joy:", ":joy::joy",
                     "https://example.org:joy:"] {
            XCTAssertNil(whole(text, rows), text)
        }
    }

    func testNothingInCodeAndAfterItAgain() async {
        for text in ["`:sm", "Text `a :sm", "``a ` :sm", "```\n:sm", "```js\nx\n\n:sm", "~~~\n:sm", "`:sm|`", "    :sm", "Text\n\n\t:sm"] {
            XCTAssertNil(query(text), text)
        }
        for text in ["`a` :sm", "```\nx\n```\n:sm", "ein ` allein\n\nneuer Absatz :sm", "\\` :sm", "- a\n    :sm", "- a\n\n    - :sm"] {
            XCTAssertEqual(query(text), "sm", text)
        }
        let rows = await EmojiCodes.pickerRows()
        XCTAssertNil(whole("`:joy:", rows))
        XCTAssertEqual(whole("`a` :joy:", rows), "😂")
    }

    /// The keyboard writes a sentence's first letter large by itself; elsewhere a capital is meant.
    func testACapitalFromTheKeyboardAtTheStartOfASentence() async {
        XCTAssertEqual(query(":Sm"), "sm")
        XCTAssertEqual(query("Gut.\n:Swe"), "swe")
        XCTAssertEqual(query("Gut! :Swe"), "swe")
        XCTAssertNil(query("Gut :Swe"))
        XCTAssertNil(query(":SM"))
        let rows = await EmojiCodes.pickerRows()
        XCTAssertEqual(whole(":Joy:", rows), "😂")
        XCTAssertNil(whole("Gut :Joy:", rows))
    }

    func testWhatIsOffered() async {
        let rows = await EmojiCodes.pickerRows()
        func codes(_ query: String) -> [String] { EmojiCodes.matches(rows, query).map(\.code) }
        // The web chat's order, codes of equal length included.
        XCTAssertEqual(codes("sm"), ["smile", "smirk", "smiley", "smoking", "smile_cat", "smirk_cat"])
        XCTAssertEqual(codes("fl"), ["fly", "flags", "flute", "flushed", "flipper", "flag-ac"])
        XCTAssertEqual(codes("sweat_sm").first, "sweat_smile")
        XCTAssertEqual(codes("jo").first, "joy")
        XCTAssertEqual(codes("de").first, "de")
        XCTAssertEqual(codes("horns"), ["the_horns"])
        for query in ["th", "sm", "fl"] {
            let shown = EmojiCodes.matches(rows, query, limit: 50).map(\.emoji)
            XCTAssertEqual(Set(shown).count, shown.count, query)
        }
        XCTAssertEqual(codes("pp"), [], "nothing from inside a word")
        XCTAssertEqual(codes("qx"), [])
    }

    func testTheReplacedPartIsTheCodeWithItsColons() async throws {
        let rows = await EmojiCodes.pickerRows()
        let found = try XCTUnwrap(EmojiCodes.wholeCode(rows, "😄 Haha :joy: ja", caret: 13))
        XCTAssertEqual(found.emoji, "😂")
        XCTAssertEqual(found.from, 8, "counted as the text view counts, an emoji as two")
        XCTAssertNil(EmojiCodes.query("", caret: 5))
        XCTAssertEqual(EmojiCodes.query(":smi", caret: 99)?.query, "smi", "a caret behind the text")
    }

    // MARK: - Typing, as the composer's text view passes it on

    private final class Typing: NSObject, UITextViewDelegate {
        let codes = EmojiCodeTyping()

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            codes.shouldChange(textView, range: range, replacement: text)
        }

        func textViewDidChange(_ textView: UITextView) {
            codes.didChange(textView)
        }
    }

    private func composer(_ typing: Typing, _ text: String) async -> UITextView {
        _ = await EmojiCodes.pickerRows()
        let view = UITextView()
        view.delegate = typing
        view.text = text
        return view
    }

    /// A keystroke or a paste as UIKit brings it: the delegate is asked first, then the text goes in.
    /// `insertText` called from code does not ask; that the keyboard does is EmojiCodeUITests' proof.
    private func enter(_ text: String, in view: UITextView, _ typing: Typing) async {
        guard typing.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: text) else { return }
        view.insertText(text)
        // A closed code is replaced right after the keystroke, which is an undo step of its own.
        try? await Task.sleep(for: .milliseconds(50))
    }

    func testATypedColonReplacesTheCodeAndTheCaretStandsBehindTheEmoji() async {
        let typing = Typing()
        let view = await composer(typing, "Haha :joy ja")
        view.selectedRange = NSRange(location: 9, length: 0)
        await enter(":", in: view, typing)
        XCTAssertEqual(view.text, "Haha 😂 ja")
        XCTAssertEqual(view.selectedRange, NSRange(location: 7, length: 0))
        await enter("!", in: view, typing)
        XCTAssertEqual(view.text, "Haha 😂! ja")
    }

    func testUndoBringsTheCodeBackAndItStays() async throws {
        let typing = Typing()
        let view = await composer(typing, "Haha :joy")
        view.selectedRange = NSRange(location: 9, length: 0)
        await enter(":", in: view, typing)
        XCTAssertEqual(view.text, "Haha 😂")
        let undo = try XCTUnwrap(view.undoManager)
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(view.text, "Haha :joy:")
        await enter(" ", in: view, typing)
        XCTAssertEqual(view.text, "Haha :joy: ", "the code stays when typing goes on after undo")
    }

    func testUndoAndRedoLeaveTheCaretBehindTheCodeOrTheEmoji() async throws {
        let typing = Typing()
        let view = await composer(typing, "Haha :joy ja")
        view.selectedRange = NSRange(location: 9, length: 0)
        await enter(":", in: view, typing)
        let undo = try XCTUnwrap(view.undoManager)
        undo.undo()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(view.text, "Haha :joy: ja")
        XCTAssertEqual(view.selectedRange, NSRange(location: 10, length: 0))
        undo.redo()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(view.text, "Haha 😂 ja")
        XCTAssertEqual(view.selectedRange, NSRange(location: 7, length: 0))
    }

    func testAPastedCodeStaysText() async {
        let typing = Typing()
        let view = await composer(typing, "")
        await enter("Haha :joy:", in: view, typing)
        XCTAssertEqual(view.text, "Haha :joy:")
        await enter(" ", in: view, typing)
        XCTAssertEqual(view.text, "Haha :joy: ")
    }

    func testAutocorrectionLeavesACodeAlone() async {
        let typing = Typing()
        let view = await composer(typing, "Haha :tada")
        XCTAssertFalse(typing.codes.shouldChange(view, range: NSRange(location: 6, length: 4), replacement: "Tafel"))
        XCTAssertTrue(typing.codes.shouldChange(view, range: NSRange(location: 9, length: 1), replacement: ""), "deleting")
        XCTAssertTrue(typing.codes.shouldChange(view, range: NSRange(location: 10, length: 0), replacement: "a"), "typing")
        view.text = "Haha tada"
        XCTAssertTrue(typing.codes.shouldChange(view, range: NSRange(location: 5, length: 4), replacement: "Tafel"), "a word")
    }
}
