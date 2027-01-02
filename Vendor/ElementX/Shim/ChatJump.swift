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
    /// The message the list was last sent to, until the reader goes elsewhere: longer than the hold.
    private var stand: (eventID: String, isStart: Bool)?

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

    // MARK: Is a list moving?

    /// Every open timeline: each one makes its jump when it opens.
    private static let timelines = NSHashTable<ChatJump>.weakObjects()

    /// Under a finger, running out, or on its way somewhere ("Zum Ende springen").
    static var isScrolling: Bool {
        timelines.allObjects.contains { $0.tableView.map { $0.isTracking || $0.isDecelerating || $0.isScrollAnimating } ?? false }
    }

    /// The reader opened something in a message that made it taller (a video in a link's line, hub#252): the list
    /// glides as far as it takes to show all of it between the bars, and not at all when it shows.
    static func reveal(_ view: UIView) {
        guard let jump = timelines.allObjects.first(where: { $0.tableView.map(view.isDescendant(of:)) ?? false }), let table = jump.tableView,
              !table.isTracking, !table.isDecelerating else { return }
        let shown = table.convert(view.bounds, from: view), covered = jump.bars(), inset = table.adjustedContentInset
        let goal = revealed(shown.minY...shown.maxY, from: table.contentOffset.y, height: table.bounds.height, top: covered.top, bottom: covered.bottom,
                            limits: -inset.top...max(-inset.top, table.contentSize.height - table.bounds.height + inset.bottom))
        guard abs(goal - table.contentOffset.y) > 1 else { return }
        jump.cancel()
        table.setContentOffset(CGPoint(x: table.contentOffset.x, y: goal), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    /// The nearest offset of a flipped table that shows `part` with a little air; one taller than the free part shows its top.
    nonisolated static func revealed(_ part: ClosedRange<CGFloat>, from offset: CGFloat, height: CGFloat, top: CGFloat, bottom: CGFloat,
                                     limits: ClosedRange<CGFloat>) -> CGFloat {
        let air: CGFloat = 8
        var goal = min(offset, part.lowerBound - bottom - air)
        goal = max(goal, part.upperBound - height + top + air)
        return min(max(goal, limits.lowerBound), limits.upperBound)
    }

    // MARK: Jumping

    /// On its way to a message, or keeping it in its place for a moment.
    var isHolding: Bool { target != nil }

    func go(to eventID: String, animated: Bool) {
        // The table asks twice when the timeline changes in between; the second is no new jump.
        if target == eventID, asked.map({ $0.duration(to: .now) < .seconds(1) }) ?? false { return }
        cancel()
        guard let tableView, indexPath(eventID) != nil else { return }
        stand = (eventID, false)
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

    /// The table opened on this message, its first unread one: no jump, but the reader's place too.
    func opened(at eventID: String) { stand = (eventID, true) }

    /// The list was sent to this message, and the reader has not gone elsewhere since.
    func stands(at eventID: String) -> Bool { stand?.eventID == eventID }

    /// The timeline around the message came only now, or was emptied and filled again: the table has
    /// new rows and stands anywhere. Back to the message, unless the reader has gone elsewhere
    /// (ios#555). No second light. Without the message the table stays, also when it comes later.
    /// - Parameter start: puts the first unread message in its place.
    /// - Returns: whether the table stands at the message again.
    func goBack(to eventID: String, start: @MainActor (String) -> Void) -> Bool {
        guard let stand, stand.eventID == eventID else { return false }
        guard indexPath(eventID) != nil else {
            cancel()
            return false
        }
        letGo()
        if stand.isStart {
            start(eventID)
        } else {
            target = eventID
            hold()
        }
        return true
    }

    /// The reader scrolls, or the table goes elsewhere.
    func cancel() {
        stand = nil
        letGo()
    }

    /// The hold ends.
    private func letGo() {
        if let target, !hasLanded, isOnScreen(target) { ChatJumpLight.shared.land(on: target) }
        target = nil
        holdEnd?.cancel()
        holdEnd = nil
        sizeChanges = nil
        // Wherever the list goes from here, its old place is the reader's no more.
        (tableView as? ChatTimelineTable)?.place.letGo()
    }

    /// At least half of the message, or half of what the bars leave free, shows. One the glide did
    /// not reach stays dark: scrolled to seconds later, it would still light up.
    private func isOnScreen(_ eventID: String) -> Bool {
        guard let tableView, let indexPath = indexPath(eventID) else { return false }
        let row = tableView.rectForRow(at: indexPath), covered = bars()
        let bottom = tableView.contentOffset.y + covered.bottom
        let top = tableView.contentOffset.y + tableView.bounds.height - covered.top
        return min(row.maxY, top) - max(row.minY, bottom) >= min(row.height, top - bottom) / 2
    }

    private func land() {
        guard let target else { return }
        hold()
        ChatJumpLight.shared.land(on: target)
    }

    /// UIKit wants to glide the list. While the message is held there is none; what it wrote instead is put right
    /// as soon as its layout is over.
    func refusesGlide() -> Bool {
        guard let held = target, hasLanded else { return false }
        DispatchQueue.main.async { [weak self] in
            // Another jump can have begun meanwhile, and glides to its own message.
            if let self, target == held, hasLanded { settle() }
        }
        return true
    }

    /// The message is in its place and stays there while rows around it still change.
    private func hold() {
        guard let tableView else { return }
        settle()
        hasLanded = true
        sizeChanges = tableView.publisher(for: \.contentSize)
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.settle() }
        holdEnd?.cancel()
        holdEnd = Task { [weak self] in
            try? await Task.sleep(for: Self.hold)
            guard !Task.isCancelled else { return }
            self?.letGo()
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
    /// Each lit message's last landing: several new ones light up together (C21).
    private var landings: [String: Landing] = [:]
    /// When the light of a landing began, by its number, in each list that shows the message.
    @ObservationIgnored private var begun: [Int: [ObjectIdentifier: Date]] = [:]

    /// How long a light lasts: it comes, stays and goes.
    private nonisolated static let rises = 0.15, stays = 0.6, fades = 1.0
    nonisolated static let length = rises + stays + fades
    /// A row can be drawn late: a busy device took 1.4 s (ios#584). After this the reader is elsewhere.
    private static let patience = 10.0

    #if DEBUG
    /// UI tests: how often each message has lit up on screen, since the light itself is gone
    /// before a test can look (MainView, C21).
    public private(set) var lit: [String: Int] = [:]
    private func didLight(_ eventID: String) { lit[eventID, default: 0] += 1 }
    #else
    /// The app can be built with DEBUG and this package without it (the Perf configuration).
    public var lit: [String: Int] { [:] }
    #endif

    public init() { }

    public func land(on eventID: String, at date: Date = .now) {
        let new = Landing(eventID: eventID, number: (landing?.number ?? 0) + 1, date: date)
        landing = new
        landings = landings.filter { isOpen($0.value, at: date) }
        landings[eventID] = new
        let numbers = Set(landings.values.map(\.number))
        begun = begun.filter { numbers.contains($0.key) }
    }

    public func landing(on eventID: String) -> Landing? { landings[eventID] }

    /// When the light of this message began in this list; nil when its row stays dark. The first row
    /// that asks begins it, however late it is drawn. Another cell that shows the same message
    /// meanwhile goes on with that light, it does not begin one of its own (ios#584).
    func begins(on eventID: String, in list: ObjectIdentifier, at now: Date = .now) -> Date? {
        guard let landing = landings[eventID], isOpen(landing, at: now) else { return nil }
        if let date = begun[landing.number]?[list] { return date }
        begun[landing.number, default: [:]][list] = now
        #if DEBUG
        didLight(eventID)
        #endif
        return now
    }

    /// A light that has begun is over with its fading: scrolled back to later, the row stays dark.
    private func isOpen(_ landing: Landing, at now: Date) -> Bool {
        if let first = begun[landing.number]?.values.min() { return now.timeIntervalSince(first) < Self.length }
        return now.timeIntervalSince(landing.date) < Self.patience
    }

    nonisolated static func strength(after time: TimeInterval) -> Double {
        min(max(0, time / rises), 1, max(0, (length - time) / fades))
    }
}

/// The light behind a message the reader jumped to: the soft teal, once, fading by itself.
/// Reduce Motion keeps it; a fade is no motion. Every row can light, so a dark one has nothing
/// behind it, also after the light has faded: even a clear background made the elements in the
/// row, a quote's for example, as wide as the row for VoiceOver (JumpUITests). The row itself stays
/// the same view.
struct ChatJumpFlash: ViewModifier {
    let eventID: String?
    /// The list the row stands in: on iPad a room and its thread can show the same message.
    let list: ObjectIdentifier
    /// The cell shows one message after another; the light belongs to one of them.
    @State private var light: (eventID: String, began: Date)?

    func body(content: Content) -> some View {
        content
            .background {
                if let light, light.eventID == eventID {
                    ChatJumpGlow(began: light.began) { self.light = nil }
                        .id(light.began)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear(perform: lightUp)
            .onChange(of: eventID.flatMap { ChatJumpLight.shared.landing(on: $0) }) { lightUp() }
    }

    private func lightUp() {
        guard let eventID, let began = ChatJumpLight.shared.begins(on: eventID, in: list) else { return }
        light = (eventID, began)
    }
}

private struct ChatJumpGlow: View {
    let began: Date
    let hasFaded: () -> Void

    var body: some View {
        SwiftUI.TimelineView(.animation) { timeline in // Element X has one of its own
            ChatKitStyle.current.colors.accentSoft
                .opacity(ChatJumpLight.strength(after: timeline.date.timeIntervalSince(began)))
        }
        .task {
            try? await Task.sleep(for: .seconds(ChatJumpLight.length - Date.now.timeIntervalSince(began)))
            if !Task.isCancelled { hasFaded() }
        }
    }
}
