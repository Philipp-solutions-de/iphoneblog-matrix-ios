@testable import IBChatKit
import SwiftUI
import XCTest

/// The pool of message text views (Shim/MessageTextViewPool.swift, #171): a row that leaves
/// gives its text view back, the next row takes it, and nothing of the old message comes along.
@MainActor
final class MessageTextViewPoolTests: XCTestCase {
    override func setUp() {
        MessageTextViewPool.removeAll()
    }

    override func tearDown() {
        MessageTextViewPool.removeAll()
    }

    func testAGivenBackViewLosesItsRowsDelegateAndClosure() {
        let view = MessageTextView(usingTextLayoutManager: false)
        let delegate = Delegate()
        view.delegate = delegate
        view.updateClosure = {}
        MessageTextViewPool.giveBack(view)
        let taken = MessageTextViewPool.take()
        XCTAssertTrue(taken === view)
        XCTAssertNil(taken?.delegate)
        XCTAssertNil(taken?.updateClosure)
        XCTAssertNil(MessageTextViewPool.take(), "a view is handed out once")
    }

    func testAViewStillInAViewTreeIsNotHandedOut() {
        let view = MessageTextView(usingTextLayoutManager: false)
        let oldRow = UIView()
        oldRow.addSubview(view)
        MessageTextViewPool.giveBack(view)
        XCTAssertNil(MessageTextViewPool.take(), "SwiftUI has not taken it out of the old row yet")
        view.removeFromSuperview()
        XCTAssertTrue(MessageTextViewPool.take() === view)
    }

    func testThePoolKeepsAtMostItsCapacity() {
        for _ in 0..<(MessageTextViewPool.capacity + 5) {
            MessageTextViewPool.giveBack(MessageTextView(usingTextLayoutManager: false))
        }
        XCTAssertEqual(MessageTextViewPool.count, MessageTextViewPool.capacity)
    }

    func testTheSameViewIsKeptOnce() {
        let view = MessageTextView(usingTextLayoutManager: false)
        MessageTextViewPool.giveBack(view)
        MessageTextViewPool.giveBack(view)
        XCTAssertEqual(MessageTextViewPool.count, 1)
    }

    /// A row that is replaced by another message (the timeline's `.id` per item) gives its text
    /// view to the new row, which shows the new message's text, not the old one's.
    func testANewRowShowsItsOwnTextInAReusedView() throws {
        // A window in the app's scene: without one SwiftUI never draws the new rows.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        let host = UIHostingController(rootView: Row(text: "Erste Nachricht"))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        func settle() {
            for _ in 0..<5 {
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                CATransaction.flush()
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
        }
        settle()
        let first = try XCTUnwrap(textViews(in: host.view).first)
        XCTAssertEqual(first.text, "Erste Nachricht")

        host.rootView = Row(text: "Zweite Nachricht")
        settle()
        let second = textViews(in: host.view)
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(second.first?.text, "Zweite Nachricht")
        XCTAssertNotNil(second.first?.delegate, "the new row's coordinator is the delegate")

        // Every row shows its own message, whichever text view it got.
        for text in ["Dritte Nachricht", "Vierte Nachricht", "Fünfte Nachricht"] {
            host.rootView = Row(text: text)
            settle()
            let shown = textViews(in: host.view)
            XCTAssertEqual(shown.count, 1)
            XCTAssertEqual(shown.first?.text, text)
            XCTAssertNotNil(shown.first?.delegate)
        }
        // A view taken down earlier was handed to a later row.
        let views = Set([first, second.first].compactMap { $0 }.map(ObjectIdentifier.init))
        XCTAssertTrue(views.contains(ObjectIdentifier(try XCTUnwrap(textViews(in: host.view).first)))
                      || MessageTextViewPool.count > 0, "the pool takes the old rows' views")
    }

    /// The same text measured for one row is not measured again for the next row with it, and
    /// takes the same size there (MessageText's shared sizes, #171).
    func testASecondRowWithTheSameTextGetsTheSameSize() throws {
        MessageText.forgetSharedSizes()
        let text = "Eine längere Nachricht, die in der schmalen Zeile umbricht, damit die Höhe zählt."
        let first = UIHostingController(rootView: Row(text: text).frame(width: 200))
        let firstSize = first.sizeThatFits(in: CGSize(width: 200, height: 1000))
        XCTAssertGreaterThan(MessageText.sharedSizeCount, 0)
        let count = MessageText.sharedSizeCount
        let second = UIHostingController(rootView: Row(text: text).frame(width: 200))
        let secondSize = second.sizeThatFits(in: CGSize(width: 200, height: 1000))
        XCTAssertEqual(secondSize, firstSize)
        XCTAssertGreaterThan(firstSize.height, 30, "wraps onto more than one line")
        XCTAssertEqual(MessageText.sharedSizeCount, count, "nothing new was measured")
    }

    private struct Row: View {
        let text: String
        var body: some View {
            MessageText(attributedString: AttributedString(text)).id(text)
        }
    }

    private func textViews(in view: UIView) -> [MessageTextView] {
        (view as? MessageTextView).map { [$0] } ?? view.subviews.flatMap(textViews)
    }

    private final class Delegate: NSObject, UITextViewDelegate {}
}
