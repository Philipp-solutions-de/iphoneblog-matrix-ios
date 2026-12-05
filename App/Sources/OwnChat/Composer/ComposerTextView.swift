// The composer's text field: a UITextView, so a mention can be a pill (a teal run that holds the
// user ID and goes as a whole when the reader deletes into it). It grows up to six lines, then
// scrolls. The model (OwnComposerModel) owns the text; the view reports every change.

import SwiftUI
import UIKit

struct ComposerTextView: UIViewRepresentable {
    @ObservedObject var model: OwnComposerModel
    let placeholder: String
    @Binding var height: CGFloat

    static let mentionKey = NSAttributedString.Key("de.iphoneblog.mention")
    static let font = UIFont.preferredFont(forTextStyle: .body)
    static let maxLines: CGFloat = 6

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = Self.font
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        view.textContainer.lineFragmentPadding = 4
        view.isScrollEnabled = false
        view.accessibilityIdentifier = "two.composer"
        view.accessibilityLabel = placeholder
        view.typingAttributes = Self.plainAttributes
        let label = UILabel()
        label.text = placeholder
        label.font = Self.font
        label.textColor = UIColor(Theme.ink3)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.isAccessibilityElement = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            label.topAnchor.constraint(equalTo: view.topAnchor, constant: 9),
        ])
        context.coordinator.placeholder = label
        context.coordinator.load(into: view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.placeholder?.text = placeholder
        view.accessibilityLabel = placeholder
        if coordinator.seenReset != model.textReset {
            coordinator.seenReset = model.textReset
            coordinator.load(into: view)
        }
        if coordinator.seenFocus != model.focusRequest {
            coordinator.seenFocus = model.focusRequest
            DispatchQueue.main.async { view.becomeFirstResponder() }
        }
    }

    static var plainAttributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: UIColor(Theme.ink)]
    }

    static func pillAttributes(userID: String) -> [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: UIColor(Theme.teal), .backgroundColor: UIColor(Theme.teal).withAlphaComponent(0.12),
         mentionKey: userID]
    }

    /// The model's text and pills as attributed text.
    static func attributed(text: String, mentions: [ComposerMention]) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: plainAttributes)
        for mention in mentions where NSMaxRange(mention.range) <= result.length {
            result.setAttributes(pillAttributes(userID: mention.userID), range: mention.range)
        }
        return result
    }

    /// The pills in attributed text, with the names they show.
    static func mentions(in text: NSAttributedString) -> [ComposerMention] {
        var found: [ComposerMention] = []
        text.enumerateAttribute(mentionKey, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let userID = value as? String else { return }
            var name = (text.string as NSString).substring(with: range)
            if name.hasPrefix("@") { name.removeFirst() }
            found.append(ComposerMention(range: range, userID: userID, name: name))
        }
        return found
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        weak var placeholder: UILabel?
        var seenReset = -1
        var seenFocus = 0

        init(_ parent: ComposerTextView) {
            self.parent = parent
            seenFocus = parent.model.focusRequest
        }

        /// Puts the model's text into the view, the caret at the end.
        func load(into view: UITextView) {
            let model = parent.model
            view.attributedText = ComposerTextView.attributed(text: model.text, mentions: model.mentions)
            view.typingAttributes = ComposerTextView.plainAttributes
            view.selectedRange = NSRange(location: (model.text as NSString).length, length: 0)
            seenReset = model.textReset
            refresh(view)
        }

        /// Deleting into a pill takes the whole pill; typing inside one is not allowed.
        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            let storage = view.textStorage
            var widened = range
            storage.enumerateAttribute(ComposerTextView.mentionKey, in: NSRange(location: 0, length: storage.length)) { value, pill, _ in
                guard value != nil else { return }
                let touches = range.length > 0 ? NSIntersectionRange(pill, range).length > 0
                    : (range.location > pill.location && range.location < NSMaxRange(pill))
                if touches { widened = NSUnionRange(widened, pill) }
            }
            if widened != range {
                storage.replaceCharacters(in: widened, with: NSAttributedString(string: text, attributes: ComposerTextView.plainAttributes))
                view.selectedRange = NSRange(location: widened.location + (text as NSString).length, length: 0)
                textViewDidChange(view)
                return false
            }
            view.typingAttributes = ComposerTextView.plainAttributes
            return true
        }

        func textViewDidChange(_ view: UITextView) {
            report(view)
            refresh(view)
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            report(view)
        }

        private func report(_ view: UITextView) {
            let text = view.attributedText ?? NSAttributedString()
            parent.model.edited(text: text.string, mentions: ComposerTextView.mentions(in: text), caret: view.selectedRange.location)
        }

        /// The placeholder, and the height: grow to six lines, then scroll.
        private func refresh(_ view: UITextView) {
            placeholder?.isHidden = !view.text.isEmpty
            let width = max(view.bounds.width, 100)
            let fitting = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            let limit = ComposerTextView.font.lineHeight * ComposerTextView.maxLines + view.textContainerInset.top + view.textContainerInset.bottom
            let height = min(fitting, limit)
            view.isScrollEnabled = fitting > limit
            if abs(parent.height - height) > 0.5 {
                DispatchQueue.main.async { self.parent.height = height }
            }
        }
    }
}
