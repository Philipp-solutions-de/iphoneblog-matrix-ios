//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **One touch, two taps** (ios#551). A tap on a quote, a link or a mention also reaches the
// message's row, whose own tap opens the thread. The text view tells of a link up to a moment
// after the touch, so the row waits a little and then asks here whether the touch was a link's.

import Foundation

public nonisolated struct ChatRowTaps: Equatable, Sendable {
    /// How long the row waits for word of a link.
    public static let wait = Duration.milliseconds(200)
    /// Two taps this close are one touch: the word can come as late as the row waits.
    private static let touch = Duration.milliseconds(300)

    private var link: ContinuousClock.Instant?

    public init() { }

    /// A quote, a link or a mention was tapped.
    public mutating func linkTapped(at time: ContinuousClock.Instant = .now) { link = time }

    /// Whether the row's tap opens the thread. It compares the two taps, not the time of asking:
    /// a jump can keep the app busy for longer than any wait. A link takes one tap of the row with
    /// it, so a second tap right after it is the reader's own.
    public mutating func opensThread(tappedAt time: ContinuousClock.Instant) -> Bool {
        guard let link else { return true }
        let apart = max(link.duration(to: time), time.duration(to: link))
        guard apart < Self.touch else { return true }
        self.link = nil
        return false
    }
}
