//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// The app icon's number in a push (ios#373).
///
/// Sygnal's event-id-only payload carries the server's count as `unread_count`, not as
/// `aps.badge`, so a message push left the icon as it was until the app was opened. The
/// notification extension now puts it on the icon. Once the app is open it writes its own count
/// again (IconBadge), as before: the server counts rooms with notifications, the app its tabs.
enum PushBadge {
    /// The icon's number in a message push: the server's `unread_count` without `blockedUnread`, which
    /// only the server counts (SharedStorage); nil when the push has none.
    static func badge(from userInfo: [AnyHashable: Any], blockedUnread: Int = 0) -> NSNumber? {
        let count: Int? = switch userInfo["unread_count"] {
        case let number as NSNumber: number.intValue
        case let text as String: Int(text)
        default: nil
        }
        guard let count, count >= 0 else { return nil }
        return NSNumber(value: max(0, count - blockedUnread))
    }
}
