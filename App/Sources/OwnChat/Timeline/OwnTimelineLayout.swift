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

    /// Oldest first, like the items. In a thread (`threadRootEventID`), the first reply under the
    /// start post always names its sender, as in "one": otherwise it reads like a caption of
    /// the line above.
    static func rows(_ items: [OwnTimelineItem], highlighted: String? = nil,
                     threadRootEventID: String? = nil) -> [OwnTimelineRow] {
        var rows: [OwnTimelineRow] = []
        rows.reserveCapacity(items.count)
        var previous: OwnMessage?
        for item in items {
            switch item.kind {
            case .message(let message):
                let firstReply = threadRootEventID != nil && previous?.eventID == threadRootEventID
                let starts = firstReply || (previous.map { $0.senderID != message.senderID || message.date.timeIntervalSince($0.date) > runPause } ?? true)
                rows.append(OwnTimelineRow(id: item.id, item: item, startsGroup: starts,
                                           isHighlighted: highlighted != nil && message.eventID == highlighted))
                previous = message
            case .dateSeparator, .state:
                if case .state(let text) = item.kind, text.isEmpty { continue }
                rows.append(OwnTimelineRow(id: item.id, item: item, startsGroup: true, isHighlighted: false))
                previous = nil
            case .hidden, .readMarker, .timelineStart:
                // Left out as in "one": a hidden event does not break a sender's run.
                continue
            }
        }
        return rows
    }
}
