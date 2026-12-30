//
// Copyright 2026 Philipp Solutions. All rights reserved.
//

import Combine
import Foundation

/// **The people this account blocked** (Matrix's ignore list), for the chat views. The app's one
/// list (BlockedPeople, ios#609) sets it on every change, from this device or another one; the
/// dots and numbers (ChatNewsStore), a thread's faces and the Threads list follow it. Empty and
/// not `isKnown` while signed out.
public final class ChatKitBlocked: ObservableObject {
    public static let shared = ChatKitBlocked()

    /// Changes redraw what shows at once.
    @Published public private(set) var ids: Set<String> = []
    /// Set once the app has said its list; before, the dots go by the sync's own (ChatNewsFeed).
    public private(set) var isKnown = false

    public func set(_ ids: Set<String>) {
        let first = !isKnown
        isKnown = true
        guard first || ids != self.ids else { return }
        self.ids = ids
        // The server counts and lists a thread's replies without them: what it said before is old.
        ChatThreadActivity.shared.blockedChanged()
        ChatNewsStore.shared.refresh()
    }

    /// Signed out.
    public func forget() {
        isKnown = false
        if !ids.isEmpty { ids = [] }
    }
}
