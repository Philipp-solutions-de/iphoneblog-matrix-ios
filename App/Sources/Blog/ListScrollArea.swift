import SwiftUI
import UIKit

/// Lies over a part of a fixed header: a drag that starts on it scrolls the list below the header,
/// a tap calls `tap`. The touch goes to the list itself, so its own pan moves it, with its own
/// speed and stops (hub#267: the teaser over the comments). With no list below, touches go to what
/// lies under this view.
struct ListScrollArea: UIViewRepresentable {
    let tap: () -> Void

    func makeUIView(context: Context) -> Area { Area() }
    func updateUIView(_ area: Area, context: Context) { area.tap = tap }
    static func dismantleUIView(_ area: Area, coordinator: ()) { area.leave() }

    final class Area: UIView, UIGestureRecognizerDelegate {
        var tap: () -> Void = {}
        private weak var list: UIScrollView?
        private lazy var tapped: UITapGestureRecognizer = {
            let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap))
            recognizer.delegate = self
            return recognizer
        }()

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard super.hitTest(point, with: event) != nil, let found = listBelow() else { return nil }
            if found !== list {
                leave()
                found.addGestureRecognizer(tapped)
                list = found
            }
            return found
        }

        func leave() {
            list?.removeGestureRecognizer(tapped)
            list = nil
        }

        /// The page's largest scroll view that begins below this view: never a text field's, never
        /// one of another page.
        private func listBelow() -> UIScrollView? {
            guard let page = sequence(first: self as UIResponder, next: \.next).lazy.compactMap({ $0 as? UIViewController }).first?.view
            else { return nil }
            let middle = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: page).y
            func lists(in view: UIView) -> [UIScrollView] {
                if let list = view as? UIScrollView, !(list is UITextView) { return [list] }
                return view.subviews.filter { !$0.isHidden }.flatMap(lists)
            }
            func frame(_ list: UIScrollView) -> CGRect { list.convert(list.bounds, to: page) }
            return lists(in: page).filter { frame($0).minY >= middle }
                .max { frame($0).width * frame($0).height < frame($1).width * frame($1).height }
        }

        @objc private func handleTap() { tap() }

        /// Only a touch that began here; the list's own taps stay its own.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            bounds.contains(touch.location(in: self))
        }
    }
}
