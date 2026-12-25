//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// **When the server is asked for its counts** (ReadPushCounts), for Für dich's number and for the
/// numbers in places on Folgen: one request, a moment later, for everything that moved meanwhile.
///
/// A reading starts the moment over, so its receipt gets there first, and an answer from before it
/// is not used. A new post does not: a busy chat would never get its number.
@MainActor
final class CountsAsk {
    private let wait: @MainActor () async -> Void
    /// Nil without an answer: the last counts stay.
    private let ask: @MainActor () async -> [String: Any]?
    private let show: @MainActor ([String: Any]) -> Void
    /// The new posts in places on Folgen, as this device knows them.
    private let posts: @MainActor () -> Set<String>

    private var task: Task<Void, Never>?
    private var isWaiting = false
    /// Known when the request on its way went out; nil without one.
    private var asking: Set<String>?
    /// Known when the last answer's request went out: it counts them.
    private var counted: Set<String> = []
    /// Something came in after the request went out.
    private var isOvertaken = false
    private var heldBack = false

    init(wait: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(1)) },
         posts: @escaping @MainActor () -> Set<String>, ask: @escaping @MainActor () async -> [String: Any]?,
         show: @escaping @MainActor ([String: Any]) -> Void) {
        self.wait = wait
        self.posts = posts
        self.ask = ask
        self.show = show
    }

    /// Something was read, or the counts may be old.
    func moved() { start() }

    /// Für dich's unread notifications were `old` and are `new`. The list hears of a post after its
    /// room does, so the counts may have it already.
    func listMoved(from old: Set<String>?, to new: Set<String>) {
        guard let old, old.isStrictSubset(of: new) else { return moved() }
        arrived(new.subtracting(old))
    }

    /// These posts are new, here or in places on Folgen.
    func arrived(_ new: Set<String>) {
        if !new.isSubset(of: asking ?? counted) { arrived() }
    }

    /// Something newer came in somewhere.
    func arrived() {
        if isWaiting { return }
        if asking != nil { isOvertaken = true } else { start() }
    }

    private func start() {
        task?.cancel()
        isWaiting = true
        asking = nil
        isOvertaken = false
        task = Task { [weak self] in
            await self?.wait()
            guard !Task.isCancelled else { return }
            await self?.request()
        }
    }

    private func request() async {
        let known = posts()
        isWaiting = false
        asking = known
        let answer = await ask()
        guard !Task.isCancelled else { return }
        asking = nil
        // An overtaken answer could turn a number back into a dot. Never two in a row: a busy chat
        // would show none.
        heldBack = answer != nil && isOvertaken && !heldBack
        if let answer, !heldBack {
            counted = known
            show(answer)
        }
        if isOvertaken { start() }
    }
}
