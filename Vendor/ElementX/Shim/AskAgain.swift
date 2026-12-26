//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The app's one way to ask the server again after a request that got no answer (ios#578,
// ios#607), in ChatKit and in the app (project.yml lists it there too, like MatrixREST.swift).
// Several reads and writes at the start were asked once: after a failed answer the phone had no
// notifications, a new account rang for every message, and Ich showed no name or picture, all
// until the next start. The caller passes its own wait (the app: ChatSession.waitToAskAgain).

import Foundation

@MainActor
enum AskAgain {
    /// Asks until `ask` says it was answered, or `isOver` says the asking has ended (sign-out),
    /// or the task is cancelled. The pause after a failure starts at `first` and doubles up to
    /// `longest`, so a server that is down gets few requests; `wait` decides how a pause passes
    /// (`ChatSession.waitToAskAgain`: not in the background, not while the app's requests pause).
    /// `afterFailure`: the first try failed already, so the first ask waits a pause too.
    /// True when an answer came.
    @discardableResult
    static func until(first: Duration = .seconds(1), longest: Duration = AskAgain.longest, afterFailure: Bool = false,
                      wait: (Duration) async -> Void, isOver: () -> Bool = { false },
                      _ ask: () async -> Bool) async -> Bool {
        var pause = first
        if afterFailure {
            await wait(pause)
            pause = min(pause * 2, longest)
        }
        while !isOver(), !Task.isCancelled {
            if await ask() { return true }
            guard !isOver(), !Task.isCancelled else { break }
            await wait(pause)
            pause = min(pause * 2, longest)
        }
        return false
    }

    /// The longest pause between two tries of something the reader does not wait for.
    static let longest = Duration.seconds(300)
}
