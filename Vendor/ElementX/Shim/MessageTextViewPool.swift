//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Text views of messages that left the screen, for the next rows (#171).
//
// Every message row draws its text in a UITextView (MessageText). The timeline gives each row
// its own identity, so a reused cell throws its text view away and builds a new one, and a new
// UITextView with its text interactions (links, the long-press menu, no drag) was the largest
// piece of building a row: about a fifth of it while scrolling #one (docs/performance.md, "What
// made it fast"). The pool keeps the views a row gave back and hands them to the next row,
// which sets only what belongs to its message: the text, the delegate, the context.

import UIKit

@MainActor
enum MessageTextViewPool {
    /// Enough for the rows of two screens of a long thread on an iPad.
    static let capacity = 40
    private static var views: [MessageTextView] = []

    /// A text view no row uses any more, or nil. Only one that has left its old row's view
    /// tree: SwiftUI takes a dismantled view out of it after `dismantleUIView`, and a view taken
    /// before that would be pulled out of its new row.
    static func take() -> MessageTextView? {
        guard let index = views.firstIndex(where: { $0.superview == nil }) else { return nil }
        return views.remove(at: index)
    }

    /// Back from a row that SwiftUI took down. The row's message stays out of the view: no
    /// delegate, closure or context of the old row.
    static func giveBack(_ view: MessageTextView) {
        view.delegate = nil
        view.updateClosure = nil
        view.timelineContext = nil
        view.selectedTextRange = nil
        guard views.count < capacity, !views.contains(where: { $0 === view }) else { return }
        views.append(view)
    }

    /// For tests.
    static var count: Int { views.count }
    static func removeAll() { views.removeAll() }
}
