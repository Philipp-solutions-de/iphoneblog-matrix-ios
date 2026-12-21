//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The signed-in account's own display name, for the rows that have no profile for it yet
// (ios#456). The first comment of a discussion is drawn at once as a pending reply, before the
// room has a member event or an earlier own row to take the writer's name from: it showed the
// short ID ("@anna") until the name arrived. The app sets the name when it has loaded it.

import Foundation
import os

public nonisolated enum ChatKitOwnProfile {
    private struct Own { var userID: String?; var displayName: String? }
    private static let storage = OSAllocatedUnfairLock(initialState: Own())

    /// The account and its display name; the app sets them after sync starts, nil on sign-out.
    public static func set(userID: String?, displayName: String?) {
        storage.withLock { $0 = Own(userID: userID, displayName: displayName) }
    }

    /// The own display name for `userID`, nil for anyone else or while it is not known.
    static func name(for userID: String) -> String? {
        storage.withLock { own in
            guard own.userID == userID, let name = own.displayName,
                  !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return name
        }
    }
}

extension TimelineItemSender {
    /// The writer of an own row when no earlier row and no profile names them: the account's own
    /// display name, else the ID.
    nonisolated static func own(_ userID: String) -> TimelineItemSender {
        TimelineItemSender(id: userID, displayName: ChatKitOwnProfile.name(for: userID))
    }
}
