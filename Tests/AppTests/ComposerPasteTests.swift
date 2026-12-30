@testable import IBChatKit
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest

/// A GIF on the pasteboard, a still JPEG beside it as Gboard and Safari put it: the message field
/// offers to paste it and hands it over as a GIF, every time. ⌘V and "Einsetzen" both call
/// `paste(_:)`; RichMessagesUITests.testPastedGifIsSentAsAGif goes on from there to the server.
@MainActor
final class ComposerPasteTests: XCTestCase {
    private struct Field: View {
        @State private var text = NSAttributedString()
        @State private var callback: (() -> Void)?
        @State private var range = NSRange(location: 0, length: 0)
        let pasted: ([NSItemProvider]) -> Void

        var body: some View {
            MessageComposerTextField(placeholder: "Nachricht", text: $text, presendCallback: $callback,
                                     selectedRange: $range, maxHeight: 200, keyHandler: { _ in }, pasteHandler: pasted)
        }
    }

    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        UIPasteboard.general.items = []
    }

    func testAPastedGifIsHandedOverEveryTime() async throws {
        var pastes = [[NSItemProvider]]()
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        self.window = window
        window.rootViewController = UIHostingController(rootView: Field { pastes.append($0) })
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        let field = try XCTUnwrap(textView(in: window), "no message field")
        XCTAssertTrue(field.becomeFirstResponder(), "the field takes no focus")

        let gif = try gifData()
        let jpeg = try XCTUnwrap(square(.systemTeal).jpegData(compressionQuality: 0.8))
        for round in 1...20 {
            UIPasteboard.general.items = [[UTType.gif.identifier: gif, UTType.jpeg.identifier: jpeg]]
            XCTAssertTrue(field.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil), "round \(round): no paste offered")
            field.paste(nil)
            XCTAssertEqual(pastes.count, round, "round \(round): the paste was dropped")
            let provider = try XCTUnwrap(pastes.last?.first, "round \(round): nothing in the paste")
            let stored = await provider.storeData()
            let file = try XCTUnwrap(stored, "round \(round): the GIF was not stored")
            XCTAssertEqual(file.pathExtension, "gif", "round \(round)")
            XCTAssertEqual(try Data(contentsOf: file), gif, "round \(round): not the GIF's bytes")
        }
        XCTAssertEqual(field.text, "", "the paste left text in the field")
    }

    private func textView(in view: UIView) -> UITextView? {
        if let found = view as? UITextView { return found }
        for child in view.subviews {
            if let found = textView(in: child) { return found }
        }
        return nil
    }

    private func square(_ colour: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            colour.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
    }

    private func gifData() throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 2, nil))
        for colour in [UIColor.red, .blue] {
            CGImageDestinationAddImage(destination, try XCTUnwrap(square(colour).cgImage), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination), "GIF not written")
        return data as Data
    }
}
