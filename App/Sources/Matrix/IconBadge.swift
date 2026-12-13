//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

/// The app icon's number, as the app last wrote it (ios#366).
///
/// The app writes the icon only when its count changes. A push sets the icon too, to the server's
/// count, which the app never sees. So once a push may have touched the icon (the app comes back
/// to the front), the app forgets what it wrote and writes its count again. Without that, an
/// icon raised by a push while the app sat at 0 kept its number after everything was read.
struct IconBadge {
    /// The number the app last wrote; nil when the icon may show something else.
    private(set) var written: Int?
    /// The app's own count, the last one it was given.
    private(set) var count = 0

    /// The number to write for `count`, or nil when the icon already shows it.
    mutating func update(_ count: Int) -> Int? {
        self.count = count
        guard count != written else { return nil }
        written = count
        return count
    }

    /// A push may have changed the icon: the app's count, to write now whatever it was before.
    mutating func iconMayHaveChanged() -> Int? {
        written = nil
        return update(count)
    }
}
