@testable import IBChatKit
import SwiftUI
import UIKit
import XCTest

/// The input field and the text it writes to (ios#672). The send button is off while the composer's model
/// holds no text, so what is typed has to reach the model the field is drawn with now. Element X's field keeps
/// the binding it got when it was made (`makeCoordinator`); these tests show where its typing goes. No server.
@MainActor
final class ComposerBindingTests: XCTestCase {
    private final class Texts: ObservableObject {
        @Published var a = NSAttributedString()
        @Published var b = NSAttributedString()
        @Published var useB = false
        @Published var redraws = 0
    }

    private struct Host: View {
        @ObservedObject var texts: Texts
        @State private var range = NSRange(location: 0, length: 0)
        @State private var presend: (() -> Void)?

        var body: some View {
            let _ = texts.redraws
            MessageComposerTextField(placeholder: "Nachricht",
                                     text: texts.useB ? $texts.b : $texts.a,
                                     presendCallback: $presend,
                                     selectedRange: $range,
                                     maxHeight: 100,
                                     keyHandler: { _ in },
                                     pasteHandler: { _ in })
        }
    }

    private var window: UIWindow!

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    private func show(_ texts: Texts) throws -> UITextView {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 200))
        window.rootViewController = UIHostingController(rootView: Host(texts: texts))
        window.makeKeyAndVisible()
        settle()
        return try XCTUnwrap(textView(in: window), "no text view")
    }

    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.layoutIfNeeded()
    }

    private func textView(in view: UIView) -> UITextView? {
        if let field = view as? UITextView { return field }
        return view.subviews.lazy.compactMap { self.textView(in: $0) }.first
    }

    /// As in a room: one model; the screen is drawn again (the banner comes, the field moves), the field stays.
    /// What is typed after that must be in the model, or the send button stays off.
    func testTypingAfterARedrawReachesTheSameModel() throws {
        let texts = Texts()
        let field = try show(texts)
        field.insertText("Schnell 5")
        XCTAssertEqual(texts.a.string, "Schnell 5", "typing does not reach the model at all")
        for _ in 0..<3 { texts.redraws += 1; settle() }
        field.insertText(" weak")
        settle()
        XCTAssertEqual(texts.a.string, "Schnell 5 weak", "after a redraw, typing no longer reaches the model")
    }

    /// The field is given a new text to write to (model B) while it stays on screen: typing must go to B.
    /// Red before ios#672: the field kept the binding it was made with, and "B" went to A.
    func testTypingAfterANewBindingReachesTheNewModel() throws {
        let texts = Texts()
        let field = try show(texts)
        field.insertText("A")
        XCTAssertEqual(texts.a.string, "A")
        texts.useB = true
        settle()
        XCTAssertTrue(textView(in: window) === field, "the field was made again; this test needs the same field")
        XCTAssertEqual(field.text, "", "the field does not show model B's text")
        field.insertText("B")
        settle()
        XCTAssertEqual(texts.b.string, "B", "typing went to the old model A, which now says \"\(texts.a.string)\"")
    }
}
