// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import Foundation

/// One cell of the timeline: an item and how it sits among its neighbours.
struct OwnTimelineRow: Identifiable, Equatable {
    let id: String
    let item: OwnTimelineItem
    /// The first message of a sender's run: name, avatar and time above it.
    let startsGroup: Bool
    /// A search hit or a link's target, marked for a moment (`OwnTimeline.focus`).
    let isHighlighted: Bool
}

/// Turns the timeline's items into rows: what to show and where a sender's run starts. Pure, so
/// it is tested without screens.
enum OwnTimelineLayout {
    /// A new run starts after this pause, even from the same sender.
    static let runPause: TimeInterval = 5 * 60

    /// Oldest first, like the items. `tombstones`: a thread's erased replies, placed among the
    /// messages by time (`merging`).
    static func rows(_ items: [OwnTimelineItem], highlighted: String? = nil,
                     tombstones: [DeletedAccounts.Tombstone] = []) -> [OwnTimelineRow] {
        let items = merging(items, tombstones: tombstones)
        var rows: [OwnTimelineRow] = []
        rows.reserveCapacity(items.count)
        var previous: OwnMessage?
        for item in items {
            switch item.kind {
            case .message(let message):
                let starts = previous.map { $0.senderID != message.senderID || message.date.timeIntervalSince($0.date) > runPause } ?? true
                rows.append(OwnTimelineRow(id: item.id, item: item, startsGroup: starts,
                                           isHighlighted: highlighted != nil && message.eventID == highlighted))
                previous = message
            case .tombstone:
                rows.append(OwnTimelineRow(id: item.id, item: item, startsGroup: true, isHighlighted: false))
                previous = nil
            case .dateSeparator, .state:
                if case .state(let text) = item.kind, text.isEmpty { continue }
                rows.append(OwnTimelineRow(id: item.id, item: item, startsGroup: true, isHighlighted: false))
                previous = nil
            case .readMarker, .timelineStart:
                // Not drawn yet: the "Neu" divider comes with two-rows.
                continue
            }
        }
        return rows
    }

    /// The items with a row for each erased reply, right after the last message at or before
    /// its time; none for an event the timeline shows, or one older than the oldest message
    /// loaded (DeletedAccounts.placements).
    static func merging(_ items: [OwnTimelineItem], tombstones: [DeletedAccounts.Tombstone]) -> [OwnTimelineItem] {
        guard !tombstones.isEmpty else { return items }
        var messageIndexes: [Int] = []
        var dates: [Date] = []
        var shown: Set<String> = []
        for (index, item) in items.enumerated() {
            guard let message = item.message else { continue }
            messageIndexes.append(index)
            dates.append(message.date)
            if let eventID = message.eventID { shown.insert(eventID) }
        }
        let placements = DeletedAccounts.placements(tombstones, dates: dates, shown: shown)
        guard !placements.isEmpty else { return items }
        var result: [OwnTimelineItem] = []
        result.reserveCapacity(items.count + placements.count)
        var next = 0
        for (index, item) in items.enumerated() {
            while next < placements.count, placements[next].index < messageIndexes.count,
                  messageIndexes[placements[next].index] == index {
                result.append(tombstoneItem(placements[next].tombstone))
                next += 1
            }
            result.append(item)
        }
        while next < placements.count {
            result.append(tombstoneItem(placements[next].tombstone))
            next += 1
        }
        return result
    }

    private static func tombstoneItem(_ stone: DeletedAccounts.Tombstone) -> OwnTimelineItem {
        OwnTimelineItem(id: "tombstone|" + stone.eventID, kind: .tombstone(stone))
    }
}

#endif
