//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **The live timeline takes over** (ios#569, ios#612). A room that opens at its first unread message shows a
// timeline around that message. Once it has nothing newer left and the reader stands at its end, the live
// timeline takes its place, which also shows what comes in from now on. After a start that one holds the
// newest 20 messages; a large iPad shows more, and the ones above were gone until they had been loaded.
//
// So the live timeline first loads as far back as the oldest message on screen, out of sight, and the table
// asks again. Where the reader stands by then is looked at anew. The reader's own ways to the end ("Zum Ende
// springen", a message they send) do not wait.

import Foundation

@MainActor
final class ChatLiveTakeover {
    private var loading: Task<Void, Never>?
    /// It does not get as far back as the screen shows. Better with a gap than without the new messages.
    private var hasGivenUp = false
    private let patience: Duration

    init(patience: Duration = .seconds(10)) { self.patience = patience }

    /// Whether the live timeline can take over now; if not, it loads, and `lookAgain` says when to ask again.
    /// - Parameters:
    ///   - oldest: the oldest message on screen; nil: there is none to lose.
    ///   - holds: whether the live timeline has a message.
    ///   - load: loads older ones until it has that message; false: it does not get there.
    func isReady(from oldest: String?, holds: @MainActor (String) -> Bool,
                 load: @escaping @MainActor (String) async -> Bool, lookAgain: @escaping @MainActor () -> Void) -> Bool {
        guard let oldest, !hasGivenUp, !holds(oldest) else { return true }
        guard loading == nil else { return false }
        loading = Task { [weak self, patience] in
            let isThere = await ChatOpeningWait.answer(within: patience) { await load(oldest) } ?? false
            guard let self else { return }
            hasGivenUp = !isThere
            loading = nil
            lookAgain()
        }
        return false
    }

    /// Another timeline shows now.
    func timelineChanged() { hasGivenUp = false }

    /// Loads older pages until `holds`. A page that fails is asked for once more.
    /// - Parameters:
    ///   - isAtStart: nothing older is left.
    ///   - page: loads the next page; false: it failed.
    static func load(pages: Int = 5, pause: Duration = .seconds(1), holds: @MainActor () -> Bool, isAtStart: @MainActor () -> Bool,
                     page: @MainActor () async -> Bool) async -> Bool {
        var hasFailed = false
        for _ in 0..<pages where !holds() {
            guard !Task.isCancelled else { return false }
            guard await page() else {
                guard !hasFailed else { return false }
                hasFailed = true
                try? await Task.sleep(for: pause)
                continue
            }
            // The messages come a moment after the answer (`TimelineItemProvider`).
            for _ in 0..<10 where !holds() { try? await Task.sleep(for: .milliseconds(50)) }
            if isAtStart() { break }
        }
        return holds()
    }
}
