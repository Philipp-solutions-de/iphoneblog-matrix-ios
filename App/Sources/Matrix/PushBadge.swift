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
    /// The icon's number in a message push: the server's `unread_count`, nil when the push has none.
    static func badge(from userInfo: [AnyHashable: Any]) -> NSNumber? {
        switch userInfo["unread_count"] {
        case let number as NSNumber: return number.intValue >= 0 ? NSNumber(value: number.intValue) : nil
        case let text as String: return Int(text).flatMap { $0 >= 0 ? NSNumber(value: $0) : nil }
        default: return nil
        }
    }
}
