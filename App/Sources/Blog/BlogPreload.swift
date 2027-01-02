//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// When the Blog tab's page loads in an app that opened on another tab: after the first messages are
/// on screen, so that the first tap on Blog finds it there and the start does not wait for it. Making
/// the web view takes the main thread for about 0.15 s; as part of the start it held the room back.
///
/// Without a room (the #one page, Ich, no connection) it loads after `limit`. The Blog tab itself never
/// waits for this: it asks for its page when it is shown (`AppModel.blogWeb`), and then nothing is left here.
@MainActor
final class BlogPreload {
    private let limit: Duration
    private let settle: Duration
    private let load: () -> Void
    private var waiting: Task<Void, Never>?
    private var hasBegun = false
    private var hasMessages = false

    /// `settle`: the first messages are built, not drawn yet, when the app hears of them.
    init(limit: Duration = .seconds(5), settle: Duration = .milliseconds(500), load: @escaping () -> Void) {
        self.limit = limit
        self.settle = settle
        self.load = load
    }

    /// The app shows its tabs. Once: a sign-in builds them again.
    func begin() {
        guard !hasBegun else { return }
        hasBegun = true
        if !hasMessages { wait(limit) }
    }

    func messagesShown() {
        guard !hasMessages else { return }
        hasMessages = true
        wait(settle)
    }

    private var isOver = false

    private func wait(_ time: Duration) {
        guard !isOver else { return }
        waiting?.cancel()
        waiting = Task { [weak self] in
            guard (try? await Task.sleep(for: time)) != nil else { return }
            // Not while a finger moves the list: the main thread stands still for a moment.
            RunLoop.main.perform(inModes: [.default]) {
                MainActor.assumeIsolated { self?.finish() }
            }
        }
    }

    private func finish() {
        guard !isOver else { return }
        isOver = true
        load()
    }
}
