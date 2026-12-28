//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The session's way to ask again (ios#607): AskAgain (Vendor/ElementX/Shim/AskAgain.swift) with
// this session's wait, ending at sign-out.

import Foundation

extension ChatSession {
    /// Asks until answered or signed out (`AskAgain.until` with this session's wait).
    @discardableResult
    func askUntilAnswered(first: Duration = .seconds(1), longest: Duration = AskAgain.longest, afterFailure: Bool = false,
                          _ ask: () async -> Bool) async -> Bool {
        await AskAgain.until(first: first, longest: longest, afterFailure: afterFailure,
                             wait: { await waitToAskAgain($0) }, isOver: { stopped }, ask)
    }

    /// The same, beside whatever starts it: nobody waits for the answer.
    func keepAsking(first: Duration = .seconds(1), afterFailure: Bool = false, _ ask: @escaping @MainActor () async -> Bool) {
        Task { [weak self] in await self?.askUntilAnswered(first: first, afterFailure: afterFailure, ask) }
    }
}
