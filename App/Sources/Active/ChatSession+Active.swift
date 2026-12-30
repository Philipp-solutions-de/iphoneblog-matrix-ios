//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only

import UIKit

extension ChatSession {
    /// The green dot (hub#237), once the screens have what they need.
    func startActivePeople() {
        activePeople.attach(.init(
            server: ActivePeopleServer(userID: userID) { [weak self] method, path, body in
                guard let self else { throw CancellationError() }
                return try await call(method, path, body: body)
            },
            isMember: { [weak self] in
                guard let self, router.membershipKnown else { return nil }
                return router.isMember
            },
            inBackground: { work in
                let task = UIApplication.shared.beginBackgroundTask(withName: "not-active")
                return Task {
                    await work()
                    UIApplication.shared.endBackgroundTask(task)
                }
            }))
        ActiveUse.shared.start { [weak activePeople] in activePeople?.used() }
    }
}
