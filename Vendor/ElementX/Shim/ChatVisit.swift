//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **One visit to a room or a thread** (ios#551): from which moment, and for which posts, being on
// screen means read. A receipt reads everything before it, so none goes out before the place the
// screen opens on is reached, and none for a post whose end nobody saw. The table only says what
// is on screen; which posts are new is ChatNews' business, sending is ReadSender's.

import Combine
import SwiftUI
import UIKit

/// The rule, apart from any view.
public nonisolated struct ChatVisitRule: Equatable, Sendable {
    /// A post's row in screen coordinates.
    public nonisolated struct Row: Equatable, Sendable {
        public let id: String
        public let bottom: CGFloat

        public init(id: String, bottom: CGFloat) {
            self.id = id
            self.bottom = bottom
        }
    }

    /// What one look at the resting list gives.
    public nonisolated struct Look: Equatable, Sendable {
        /// The posts seen, newest first: the new ones among them light up.
        public var seen: [String] = []
        /// The post to read up to.
        public var reads: String?

        public init(seen: [String] = [], reads: String? = nil) {
            self.seen = seen
            self.reads = reads
        }
    }

    public private(set) var arrival: ChatNews.Arrival
    /// The post the screen is on its way to. Nothing is read until it stands there.
    public private(set) var target: String?
    /// The timeline was swapped and the list has no place in it yet.
    private var isSwapped = false
    private var hasScrolled = false
    private var wasAtEnd = false
    /// The posts on screen at the last look.
    private var lastSeen: Set<String> = []

    public init(arrival: ChatNews.Arrival = .readPosition, target: String? = nil) {
        self.arrival = arrival
        self.target = target
    }

    public mutating func goes(to post: String, as arrival: ChatNews.Arrival) { self.arrival = arrival }
    public mutating func landed(on post: String) { }
    public mutating func gaveUp() { }
    public mutating func scrolled() { }
    public mutating func timeline(holds posts: Set<String>, isSwapping: Bool) { }

    /// - Parameters:
    ///   - rows: the posts with a row on screen, newest first.
    ///   - visible: what the bars leave of the screen.
    ///   - newest: the newest post there is; nil while the timeline does not reach the end.
    public mutating func look(rows: [Row], visible: ClosedRange<CGFloat>, newest: String?) -> Look {
        Look(seen: rows.map(\.id), reads: rows.first?.id)
    }
}
