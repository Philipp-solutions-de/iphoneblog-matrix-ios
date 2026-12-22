//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The line a renamed thread shows where its name changed: "Anna hat den Thread umbenannt in „GIFs“"
// (hub#143; Thorsten, 2026-12-22: "Ja, nur im Thread"). The rule and the words are the app's
// (ThreadNames, as in the web chat); this file places the lines among the thread's rows and draws
// them as the date separator. A line is such a separator, no event: grouping, read receipts, the
// unread count and the jump to the first new reply never see a message in it.

import Combine
import Foundation
import SwiftUI

/// One line, ready to show.
public nonisolated struct ChatThreadRename: Equatable, Sendable {
    /// The name event's ID.
    public let eventID: String
    public let date: Date
    public let text: String

    public init(eventID: String, date: Date, text: String) {
        self.eventID = eventID
        self.date = date
        self.text = text
    }
}

/// The lines of every thread whose name is known, set by the app (`ChatScreenProviding`).
@MainActor
public final class ChatThreadRenames {
    public static let shared = ChatThreadRenames()

    /// The key (`roomID|rootEventID`) of a thread whose lines changed.
    let changes = PassthroughSubject<String, Never>()

    /// The unique IDs of these rows start so, those of the day above a line, too.
    nonisolated static let prefix = "iphoneblog-renamed-"

    /// By `roomID|rootEventID`, oldest first.
    private var lines: [String: [ChatThreadRename]] = [:]
    private var texts: [String: String] = [:]

    public func set(_ new: [String: [ChatThreadRename]]) {
        let changed = Set(lines.keys).union(new.keys).filter { lines[$0] != new[$0] }
        lines = new
        for line in new.values.joined() { texts[Self.prefix + line.eventID] = line.text }
        for key in changed { changes.send(key) }
    }

    /// Signed out: nothing of the last account stays.
    public func reset() {
        lines = [:]
        texts = [:]
    }

    /// The words of a line's row; nil for a day's separator.
    func text(_ id: TimelineItemIdentifier.UniqueID) -> String? { texts[id.value] }

    nonisolated static func isRow(_ id: TimelineItemIdentifier.UniqueID) -> Bool { id.value.hasPrefix(prefix) }

    /// The thread's items with its lines, each where the name changed. Rows from an earlier call
    /// are replaced. Article discussions are never named and get none.
    func insert(into items: inout [RoomTimelineItemProtocol], roomID: String, rootEventID: String) {
        items.removeAll { Self.isRow($0.id.uniqueID) }
        guard let lines = lines["\(roomID)|\(rootEventID)"], !lines.isEmpty,
              !ChatHeaderRoots.shared.roots.contains(rootEventID) else { return }
        items = Self.place(lines, in: items)
    }

    /// Each line after the last message at or before its time, above a "Neu" divider there. It
    /// stands under its own day: the timeline's separator if one follows that message, else, on
    /// a day without messages, one of its own. A line older than the oldest message loaded waits
    /// for its page; the start post comes last, and no name is older than it.
    static func place(_ lines: [ChatThreadRename], in items: [RoomTimelineItemProtocol], calendar: Calendar = .current) -> [RoomTimelineItemProtocol] {
        let events = items.indices.compactMap { index in (items[index] as? EventBasedTimelineItemProtocol).map { (index: index, date: $0.timestamp) } }
        guard let oldest = events.first?.date else { return items }
        /// New rows by the index they go before.
        var rows: [Int: [RoomTimelineItemProtocol]] = [:]
        for line in lines.sorted(by: { $0.date < $1.date }) where line.date >= oldest {
            let next = events.firstIndex { $0.date > line.date } ?? events.endIndex
            guard next > 0 else { continue }
            let before = events[next - 1]
            let gap = (before.index + 1)..<(next < events.endIndex ? events[next].index : items.endIndex)
            var at = gap.lowerBound
            var day = (rows[at]?.last as? SeparatorRoomTimelineItem)?.timestamp ?? before.date
            if let separator = gap.first(where: { (items[$0] as? SeparatorRoomTimelineItem).map { calendar.isDate($0.timestamp, inSameDayAs: line.date) } ?? false }) {
                at = separator + 1
                day = line.date
            }
            if !calendar.isDate(day, inSameDayAs: line.date) {
                rows[at, default: []].append(SeparatorRoomTimelineItem(id: .virtual(uniqueID: .init(prefix + "day-" + line.eventID)), timestamp: line.date))
            }
            rows[at, default: []].append(SeparatorRoomTimelineItem(id: .virtual(uniqueID: .init(prefix + line.eventID)), timestamp: line.date))
        }
        guard !rows.isEmpty else { return items }
        return items.indices.flatMap { (rows[$0] ?? []) + [items[$0]] } + (rows[items.endIndex] ?? [])
    }
}

/// A separator's row: the day, or the line of a renamed thread in the same style. The line may
/// wrap, and VoiceOver reads its words as they stand.
struct ChatSeparatorRow: View {
    let timelineItem: SeparatorRoomTimelineItem

    var body: some View {
        if let text = ChatThreadRenames.shared.text(timelineItem.id.uniqueID) {
            Text(text)
                .font(.compound.bodySMSemibold)
                .foregroundColor(.compound.textPrimary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36.0)
                .padding(.vertical, 8.0)
                .accessibilityIdentifier("timeline.threadRenamed")
        } else {
            SeparatorRoomTimelineView(timelineItem: timelineItem)
        }
    }
}
