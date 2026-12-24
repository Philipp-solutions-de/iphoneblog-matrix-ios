//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// A jump to one message (hub#164): a search hit, a tap on a quote, a link, a notification, a
// mention from "Für dich". The message stands in the middle of what the reader sees, one taller
// than that from its top edge, and lights up once, as in the web chat. Opening a room or a thread
// on its first unread message is not a jump: that one goes to the top (ChatReadStart).
//
// Element X puts the message at the bottom edge, because the middle gave "a small bump": the rows
// on the way get their real heights only when they appear, and the target moves with them. So the
// table first goes to the message in one step, which measures the rows around it, and then glides
// only a way it has measured, all before the next frame.

import Combine
import SwiftUI
import UIKit

@MainActor
public final class ChatJump {
    private weak var tableView: UITableView?
    private let indexPath: @MainActor (String) -> IndexPath?
    private let bars: @MainActor () -> (top: CGFloat, bottom: CGFloat)

    /// The message the table is on its way to, or holds in the middle.
    private var target: String?
    private var asked: ContinuousClock.Instant?
    private var hasLanded = false
    private var holdEnd: Task<Void, Never>?
    private var sizeChanges: AnyCancellable?

    /// How long the message is kept in the middle while rows around it still change their height
    /// (a picture, a link preview, the keyboard going away).
    private static let hold = Duration.seconds(1.5)

    /// - Parameters:
    ///   - indexPath: the row of an event, if the table has it.
    ///   - bars: what covers the timeline at the visual top and bottom (the room bar, the composer).
    init(tableView: UITableView, indexPath: @escaping @MainActor (String) -> IndexPath?,
         bars: @escaping @MainActor () -> (top: CGFloat, bottom: CGFloat)) {
        self.tableView = tableView
        self.indexPath = indexPath
        self.bars = bars
        Self.timelines.add(self)
    }

    // MARK: The maths

    /// The content offset that shows a row in the middle of the visible part of a flipped table
    /// (offset = the visual bottom edge, y grows upwards on screen), or from its top edge when it
    /// is taller than that part.
    /// - Parameters:
    ///   - row: the row's vertical range in the table's content.
    ///   - height: the table's height.
    ///   - top: covered at the visual top; `bottom`: at the visual bottom.
    ///   - limits: the offsets the table can rest at; near either end of the timeline a row
    ///     stands as close to the middle as it can.
    public nonisolated static func offset(row: ClosedRange<CGFloat>, height: CGFloat, top: CGFloat, bottom: CGFloat, limits: ClosedRange<CGFloat>) -> CGFloat {
        let visible = height - top - bottom
        let offset = if row.upperBound - row.lowerBound > visible {
            row.upperBound - height + top
        } else {
            (row.lowerBound + row.upperBound) / 2 - bottom - visible / 2
        }
        return min(max(offset, limits.lowerBound), limits.upperBound)
    }

    /// Where the glide to `goal` starts: at the reader's place when that is at most one screen
    /// away, else half a screen before the goal. Rows further away are not measured yet.
    public nonisolated static func glideStart(from start: CGFloat, to goal: CGFloat, height: CGFloat) -> CGFloat {
        guard abs(goal - start) > height else { return start }
        return goal + (start < goal ? -height : height) / 2
    }

    // MARK: Keeping the reader's place

    /// Every open timeline: each one makes its jump when it opens.
    private static let timelines = NSHashTable<ChatJump>.weakObjects()

    static var isScrolling: Bool {
        timelines.allObjects.contains { $0.tableView.map { $0.isTracking || $0.isDecelerating } ?? false }
    }

    /// Many rows are about to grow at once: thread cards that came late (ChatThreadRoots). The top
    /// message on screen stays where it is, instead of moving up by all that grows below it.
    static func keepPlaces(while change: () -> Void) {
        let kept = timelines.allObjects.compactMap { $0.keepPlace() }
        change()
        kept.forEach { $0(true) }
    }

    /// Holds the top message for a moment. What it returns puts it back at once; with `true` the
    /// rows on screen take their new height first, so nothing is drawn in between.
    private func keepPlace() -> ((Bool) -> Void)? {
        guard target == nil, let tableView, tableView.window != nil,
              let source = tableView.dataSource as? UITableViewDiffableDataSource<TimelineTableViewController.TimelineSection, TimelineItemIdentifier.UniqueID>
        else { return nil }
        let offset = tableView.contentOffset.y
        // At the newest message, or as good as (TimelineTableViewController): that one stays.
        guard offset > -tableView.adjustedContentInset.top + 80 else { return nil }
        let top = offset + tableView.bounds.height - bars().top
        let rows = tableView.indexPathsForVisibleRows ?? []
        guard let row = rows.last(where: { tableView.rectForRow(at: $0).maxY <= top + 1 }) ?? rows.last,
              let item = source.itemIdentifier(for: row) else { return nil }
        let distance = tableView.rectForRow(at: row).maxY - offset
        let restore: (Bool) -> Void = { [weak tableView, weak source] growing in
            guard let tableView, !tableView.isTracking, !tableView.isDecelerating else { return }
            UIView.performWithoutAnimation {
                if growing {
                    for view in tableView.visibleCells.flatMap({ [$0, $0.contentView] + $0.contentView.subviews }) {
                        view.setNeedsLayout()
                        view.layoutIfNeeded()
                    }
                }
                tableView.layoutIfNeeded()
                // By its item: all rows grow at once, and the row may be off the screen by now, its cell gone.
                guard let row = source?.indexPath(for: item) else { return }
                let goal = tableView.rectForRow(at: row).maxY - distance
                guard abs(goal - tableView.contentOffset.y) > 0.5 else { return }
                tableView.contentOffset.y = goal
                tableView.layoutIfNeeded()
                // The table lets the rows grow in an animation from where they were; with the
                // offset already at its goal, everything would drop and slide back up.
                tableView.layer.removeAllAnimations()
                for cell in tableView.visibleCells {
                    for view in [cell, cell.contentView] + cell.contentView.subviews { view.layer.removeAllAnimations() }
                }
            }
        }
        // Rows that grow a little later: names and faces that load, rows that come on screen.
        sizeChanges = tableView.publisher(for: \.contentSize)
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { _ in restore(false) }
        holdEnd?.cancel()
        holdEnd = Task { [weak self] in
            try? await Task.sleep(for: Self.hold)
            guard !Task.isCancelled else { return }
            self?.cancel()
        }
        return restore
    }

    // MARK: Jumping

    func go(to eventID: String, animated: Bool) {
        // The table asks twice when the timeline changes in between; the second is no new jump.
        if target == eventID, asked.map({ $0.duration(to: .now) < .seconds(1) }) ?? false { return }
        cancel()
        guard let tableView, indexPath(eventID) != nil else { return }
        target = eventID
        asked = .now
        hasLanded = false

        let anchor = tableView.indexPathsForVisibleRows?.first
        let place = tableView.contentOffset.y - (anchor.map { tableView.rectForRow(at: $0).minY } ?? 0)
        settle()
        guard animated, !UIAccessibility.isReduceMotionEnabled else { return land() }

        let goal = tableView.contentOffset.y
        let start = Self.glideStart(from: place + (anchor.map { tableView.rectForRow(at: $0).minY } ?? 0),
                                    to: goal, height: tableView.bounds.height)
        guard abs(goal - start) > 1 else { return land() }
        tableView.contentOffset.y = start
        tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x, y: goal), animated: true)
        // UIKit reports no end when something else stops the animation.
        holdEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.land()
        }
    }

    /// The table's scroll animation ended.
    func scrollingEnded() {
        guard target != nil, !hasLanded else { return }
        land()
    }

    /// The reader scrolls, or the table goes elsewhere: the message is let go.
    func cancel() {
        if let target, !hasLanded { ChatJumpLight.shared.land(on: target) }
        target = nil
        holdEnd?.cancel()
        holdEnd = nil
        sizeChanges = nil
    }

    private func land() {
        guard let target, let tableView else { return }
        settle()
        hasLanded = true
        ChatJumpLight.shared.land(on: target)
        sizeChanges = tableView.publisher(for: \.contentSize)
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.settle() }
        holdEnd?.cancel()
        holdEnd = Task { [weak self] in
            try? await Task.sleep(for: Self.hold)
            guard !Task.isCancelled else { return }
            self?.cancel()
        }
    }

    /// Puts the message where it belongs, without animation. More than once: laying the rows out
    /// there gives them their real heights, which moves the goal.
    private func settle() {
        guard let tableView, let target else { return }
        for _ in 0..<4 {
            tableView.layoutIfNeeded()
            guard let indexPath = indexPath(target) else { return }
            let row = tableView.rectForRow(at: indexPath)
            let inset = tableView.adjustedContentInset
            let highest = max(-inset.top, tableView.contentSize.height - tableView.bounds.height + inset.bottom)
            let covered = bars()
            let goal = Self.offset(row: row.minY...row.maxY, height: tableView.bounds.height,
                                   top: covered.top, bottom: covered.bottom, limits: -inset.top...highest)
            guard abs(goal - tableView.contentOffset.y) > 0.5 else { return }
            tableView.contentOffset.y = goal
        }
    }
}

// MARK: - The light

/// Tells the message's row that the table has arrived. The row alone cannot know: it is drawn
/// while the table still scrolls, and again each time the reader scrolls back to it.
@MainActor @Observable
public final class ChatJumpLight {
    public static let shared = ChatJumpLight()

    public struct Landing: Equatable, Sendable {
        public let eventID: String
        public let number: Int
        public let date: Date
    }

    public private(set) var landing: Landing?

    public init() { }

    public func land(on eventID: String, at date: Date = .now) {
        landing = Landing(eventID: eventID, number: (landing?.number ?? 0) + 1, date: date)
    }

    /// Whether the row of this event lights up now: only for a jump that has just arrived. `seen`
    /// is the last landing the row lit up for.
    public nonisolated static func lights(_ landing: Landing?, eventID: String, seen: Int?, now: Date = .now) -> Bool {
        guard let landing, landing.eventID == eventID, landing.number != seen else { return false }
        return now.timeIntervalSince(landing.date) < 1
    }
}

/// The light behind a message the reader jumped to: the soft teal, once, fading by itself.
/// Reduce Motion keeps it; a fade is no motion.
struct ChatJumpFlash: View {
    let eventID: String
    @State private var seen: Int?
    @State private var flashes = 0

    var body: some View {
        ChatKitStyle.current.colors.accentSoft
            .keyframeAnimator(initialValue: 0.0, trigger: flashes) { view, strength in
                view.opacity(strength)
            } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(1, duration: 0.15)
                    LinearKeyframe(1, duration: 0.6)
                    LinearKeyframe(0, duration: 1)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear(perform: lightUp)
            .onChange(of: ChatJumpLight.shared.landing) { lightUp() }
    }

    private func lightUp() {
        let landing = ChatJumpLight.shared.landing
        guard ChatJumpLight.lights(landing, eventID: eventID, seen: seen) else { return }
        seen = landing?.number
        flashes += 1
    }
}
