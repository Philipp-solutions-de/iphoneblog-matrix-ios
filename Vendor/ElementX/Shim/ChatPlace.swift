//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **The reader's place** (ios#555, ios#566, ios#604). Whoever has scrolled back reads the message at the
// top of the screen, and that one stays where it is, whatever happens to other rows: one gets its link
// preview or its thread card, one is measured only now and is not as tall as guessed, some come, some
// vanish. The table itself holds its visual bottom, so everything above a row that changes moved with it.
//
// There is no list of causes and no time limit. After each layout the table asks: do the rows below the
// reader take another height than before? If so the list goes back to its place in the same layout, before
// any frame shows it. A move without such a change is a move, whoever made it (a finger, VoiceOver, a
// keyboard, the app), and where the list rests after it is the new place.
//
// Nothing is held at the newest messages (that end stays by itself), while the list moves, and while a
// jump keeps its own message (ChatJump). Only the way to that end is seen through: rows measured in the
// layout after a glide's last frame move the list once more, and no frame of the glide puts that right.
//
// One message counts at that end too: the first new one, where the room opened on it (ios#632). Rows that
// grow there, as with late thread cards, push everything above them up. They may take it up to its place
// under the bar, and no further: then the list leaves its end instead. Messages that come in may.

import UIKit

/// The timeline's table: it lets the reader's place have a word in each of its layouts.
final class ChatTimelineTable: UITableView {
    private(set) lazy var place = ChatPlace(table: self)
    /// A jump holds its message in its place, and nothing glides (ChatJump).
    var refusesGlide: @MainActor () -> Bool = { false }
    /// VoiceOver turns a page: the reader moves the list, as with a finger.
    var turnsPage: @MainActor () -> Void = { }

    /// When rows come in, UIKit glides the list to where it takes the reader's place to be. While a jump holds
    /// its message that glide would go on after the last correction and carry the message off, by a few points
    /// or by more than a screen (ios#555). Every way of the reader's ends the hold before it moves the list.
    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        let glides = animated && !refusesGlide()
        if glides { place.glides(to: contentOffset.y) }
        super.setContentOffset(contentOffset, animated: glides)
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        turnsPage()
        return super.accessibilityScroll(direction)
    }

    override func layoutSubviews() {
        place.layOut { super.layoutSubviews() }
    }
}

@MainActor
final class ChatPlace {
    typealias Item = TimelineItemIdentifier.UniqueID
    private typealias Source = UITableViewDiffableDataSource<TimelineTableViewController.TimelineSection, Item>

    /// A message on screen: where its top edge lies in the table's content, and how far that is above the
    /// screen's bottom edge. (The table is upside down: `maxY` is the visual top.)
    private struct Row {
        let item: Item
        var edge: CGFloat
        var distance: CGFloat
    }

    private weak var table: ChatTimelineTable?
    /// What covers the timeline at the visual top.
    var top: @MainActor () -> CGFloat = { 0 }
    /// Only messages hold a place. The loading row, a date and the "Neu" line go elsewhere as others load.
    var isMessage: @MainActor (Item) -> Bool = { _ in true }
    /// Something else keeps the list where it is (ChatJump).
    var isTaken: @MainActor () -> Bool = { false }
    /// The first new message, as long as the room stands where it opened on it, and how far below the bar its
    /// place is (ChatVisit).
    var start: @MainActor () -> (item: Item, lead: CGFloat)? = { nil }

    /// The reader's message, then those below it, then those above it: when the first has vanished the
    /// next one still there holds the place. Empty: nothing is held.
    private var rows: [Row] = []
    /// The first new message while the list stands at its end, where nothing else is held. Nil also when it is
    /// out of sight: the keyboard, or messages that came in, have pushed it out.
    private var first: Row?
    /// The list has not moved since `rows` was looked for; it can be empty all the same, at the end.
    private var isKnown = false
    /// The table as it stood then.
    private var offset: CGFloat = 0, size = CGSize.zero, content: CGFloat = 0, inset = UIEdgeInsets.zero
    /// The rows did not come to rest within `limit` corrections; so many turns in a row.
    private var restless = 0
    private var isLayingOut = false
    /// The list was sent to the newest message and has not come to rest there yet.
    private var goesToEnd = false

    /// Putting the list back brings other rows on screen, which are measured in turn. So many times at
    /// most in one layout; then the frame is drawn as it is, and the next turn goes on.
    static let limit = 4
    /// So many turns in a row; then the list stays where it is.
    static let patience = 10
    /// Within this distance from its end the list stands at the end, as for "Zum Ende springen".
    private static let nearEnd: CGFloat = 80

    init(table: ChatTimelineTable) {
        self.table = table
        // Right before Core Animation lays out and commits (order 2,000,000): no frame shows what is put
        // back here, and what changes only in that commit is put back in the table's layout.
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue,
                                                          true, 1_999_999) { [weak self] observer, _ in
            MainActor.assumeIsolated {
                guard let self, self.table != nil else { return CFRunLoopObserverInvalidate(observer) }
                self.turnEnds()
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    /// The list goes elsewhere on purpose. Where it comes to rest is the next place.
    func letGo() {
        goesToEnd = false
        drop()
    }

    private func drop() { (rows, first, isKnown) = ([], nil, false) }

    /// The list glides to the newest message, until something else moves it (`letGo`, `glides`).
    func glidesToEnd() { (goesToEnd, restless) = (true, 0) }

    /// VoiceOver or UIKit can send the list elsewhere while it is on its way to the end. The reader's place is
    /// held all the same: such a glide can be the rows' doing (`hold`). When rows were measured, UIKit also "glides"
    /// to where the list stands already; that is no way elsewhere.
    func glides(to goal: CGFloat) {
        if let table, !isAtEnd(table, goal), abs(goal - table.contentOffset.y) > 0.5 { goesToEnd = false }
    }

    // MARK: In a layout

    func layOut(_ layOut: () -> Void) {
        if goesToEnd, !isLayingOut, let table { return arrive(table, layOut) }
        guard !isLayingOut, let table, !rows.isEmpty else { return keepFirst(layOut) }
        follow(table)
        hold(table, layOut)
    }

    /// At the end of the list: rows have grown below the first new message, and it does not leave the screen.
    private func keepFirst(_ layOut: () -> Void) {
        guard !isLayingOut, let table, let first else { return layOut() }
        // A move, whoever made it, or the inset's: the end of the turn looks where the message is now.
        guard table.contentOffset.y == offset, table.bounds.size == size, table.adjustedContentInset == inset, !isTaken(),
              !table.isTracking, !table.isDecelerating, !table.isScrollAnimating else {
            self.first = nil
            return layOut()
        }
        isLayingOut = true
        defer { isLayingOut = false }
        layOut()
        guard let edge = edge(of: first.item, table), edge != first.edge, let start = start(), start.item == first.item else { return }
        UIView.performWithoutAnimation {
            for _ in 0..<Self.limit {
                guard let goal = goal(first, lead: start.lead, table) else { break }
                table.contentOffset.y = goal
                layOut()
            }
        }
        offset = table.contentOffset.y
        isKnown = false
    }

    /// Where the table has to stand for the first new message to be no higher than its place, or than it was;
    /// nil when it stands there. The end, as soon as that is enough.
    private func goal(_ first: Row, lead: CGFloat, _ table: ChatTimelineTable) -> CGFloat? {
        guard let edge = edge(of: first.item, table) else { return nil }
        let limits = limits(table), highest = max(line(table) - lead, first.distance)
        let goal = min(max(edge - highest, limits.lowerBound), limits.upperBound)
        if goal == limits.lowerBound, isAtEnd(table, table.contentOffset.y) { return nil }
        return abs(goal - table.contentOffset.y) > 0.5 ? goal : nil
    }

    /// The timeline adds, removes or reloads rows. UIKit then shifts the list as it sees fit; that is no
    /// move of anybody's, so the list is back in its place before anything else can move it. What UIKit
    /// shifts later, in the layouts of an animated change, is put back in those.
    ///
    /// `change` learns whether the place is held; then it does not animate. The table slides a row that comes
    /// on screen in from where it was before the list was put back, over the rows that stand (ios#566).
    func rowsChange(_ change: (_ isHeld: Bool) -> Void) {
        if goesToEnd, !isLayingOut, let table, !table.isScrollAnimating {
            // It has just come to the end, and UIKit would keep the rows on screen that were there before.
            isLayingOut = true
            change(true)
            isLayingOut = false
            return arrive(table) { table.layoutIfNeeded() }
        }
        guard !isLayingOut, let table, !rows.isEmpty else {
            let before = first == nil ? nil : newest
            change(false)
            // A message came in: at the end it comes into view, also where that takes the first new one out.
            if first != nil, newest != before { first = nil }
            return
        }
        follow(table)
        isLayingOut = true
        change(!rows.isEmpty)
        isLayingOut = false
        hold(table) { table.layoutIfNeeded() }
    }

    /// The glide to the end is over, and rows are measured only now. UIKit moves the list by what they had been
    /// guessed wrong: past the end, or back from it.
    private func arrive(_ table: ChatTimelineTable, _ layOut: () -> Void) {
        isLayingOut = true
        defer { isLayingOut = false }
        layOut()
        guard !table.isTracking, !table.isDecelerating else { return letGo() }
        guard !table.isScrollAnimating else { return }
        UIView.performWithoutAnimation {
            for _ in 0..<Self.limit where !isAtEnd(table, table.contentOffset.y) {
                table.contentOffset.y = limits(table).lowerBound
                layOut()
            }
        }
    }

    /// At rest the timeline stands one point past the end, for the tap on the status bar.
    private func isAtEnd(_ table: ChatTimelineTable, _ offset: CGFloat) -> Bool { abs(offset - limits(table).lowerBound) <= 1.5 }

    /// The list needs no other help to stay where it is.
    var isHeld: Bool { !rows.isEmpty }

    private func hold(_ table: ChatTimelineTable, _ layOut: () -> Void) {
        guard !rows.isEmpty else { return layOut() }
        isLayingOut = true
        defer {
            isLayingOut = false
            // Where the list was put here is no move either.
            if table.contentOffset.y != offset { (offset, isKnown) = (table.contentOffset.y, false) }
        }
        UIView.performWithoutAnimation {
            layOut()
            for _ in 0..<Self.limit {
                guard let goal = goal(table) else { return settled(table) }
                // UIKit's own slide back to the oldest message, when what it now takes for the list's
                // end has come nearer: it would go on for 0.3 s and carry the message with it.
                if table.isScrollAnimating { table.stopScrollingAndZooming() }
                table.contentOffset.y = goal
                layOut()
            }
            if goal(table) == nil { settled(table) } else { restless += 1 }
        }
    }

    /// The reader's message is in its place, with the rows as tall as they are now. A move later in the
    /// same turn is again one of its own.
    private func settled(_ table: ChatTimelineTable) {
        restless = 0
        guard let row = rows.first(where: { edge(of: $0.item, table) != nil }), let edge = edge(of: row.item, table), edge != row.edge else { return }
        offset = table.contentOffset.y
        // Right to the pixel, not to the point: many small steps would add up.
        let exact = edge - row.distance, place = abs(exact - offset) <= 0.5 ? exact : offset
        rows = rows.compactMap { row in
            self.edge(of: row.item, table).map { Row(item: row.item, edge: $0, distance: $0 - place) }
        }
    }

    /// Before the rows are laid out: a move since the last layout is its own, whoever made it. The rows
    /// that come on screen with it are measured only in the layout.
    private func follow(_ table: ChatTimelineTable) {
        guard !table.isTracking, !table.isDecelerating, !isTaken(), table.bounds.width == size.width else { return letGo() }
        guard let row = rows.first(where: { edge(of: $0.item, table) != nil }), let edge = edge(of: row.item, table) else { return }
        // Rows were measured since. If the list's end has come nearer than the reader's place, UIKit puts
        // the list back to it by itself, and that is the rows' doing.
        if edge != row.edge, !limits(table).contains(offset) { return }
        // On its way somewhere, and no row's doing.
        if table.isScrollAnimating { return letGo() }
        let moved = table.contentOffset.y - offset
        guard moved != 0 else { return }
        offset = table.contentOffset.y
        if edge == row.edge {
            for index in rows.indices { rows[index].distance -= moved }
        } else {
            // Whoever sent it there knows the rows as they are now (VoiceOver asks for them first).
            rows = rows.compactMap { row in self.edge(of: row.item, table).map { Row(item: row.item, edge: $0, distance: $0 - offset) } }
        }
        // From here on a message on screen counts, not one the move has taken away.
        rows = rows.filter { (0...line(table)).contains($0.distance) }
        if rows.isEmpty { rows = messages(at: table.indexPathsForRows(in: table.bounds) ?? [], table) }
        if rows.isEmpty { letGo() }
    }

    /// Where the table has to stand; nil when it stands there.
    private func goal(_ table: ChatTimelineTable) -> CGFloat? {
        guard let row = rows.first(where: { edge(of: $0.item, table) != nil }), let edge = edge(of: row.item, table) else {
            letGo()
            return nil
        }
        let limits = limits(table), goal = min(max(edge - row.distance, limits.lowerBound), limits.upperBound)
        return abs(goal - table.contentOffset.y) > 0.5 ? goal : nil
    }

    /// Where the list can rest.
    private func limits(_ table: ChatTimelineTable) -> ClosedRange<CGFloat> {
        let inset = table.adjustedContentInset
        return -inset.top...max(-inset.top, table.contentSize.height - table.bounds.height + inset.bottom)
    }

    /// The bar's lower edge, from the screen's bottom.
    private func line(_ table: ChatTimelineTable) -> CGFloat { table.bounds.height - top() + 1 }

    /// The timeline's last row, also a message of the reader's own that is still on its way.
    private var newest: Item? {
        guard let snapshot = (table?.dataSource as? Source)?.snapshot(), snapshot.sectionIdentifiers.contains(.main) else { return nil }
        return snapshot.itemIdentifiers(inSection: .main).first
    }

    private func edge(of item: Item, _ table: ChatTimelineTable) -> CGFloat? {
        guard let path = (table.dataSource as? Source)?.indexPath(for: item), path.section < table.numberOfSections,
              path.row < table.numberOfRows(inSection: path.section) else { return nil }
        return table.rectForRow(at: path).maxY
    }

    // MARK: At the end of a turn

    private func turnEnds() {
        guard let table else { return }
        guard table.window != nil, !table.isTracking, !table.isDecelerating, !isTaken() else { return letGo() }
        guard !table.isScrollAnimating else { return drop() }
        if goesToEnd {
            // It has arrived when it stands at the end after a turn in which no row was measured.
            let height = content
            layOut { table.layoutIfNeeded() }
            content = table.contentSize.height
            if content != height || !isAtEnd(table, table.contentOffset.y), restless < Self.patience {
                restless += 1
                return DispatchQueue.main.async { [weak table] in table?.setNeedsLayout() }
            }
            (goesToEnd, restless) = (false, 0)
        }
        if restless > 0, restless < Self.patience, !rows.isEmpty {
            // Asks for the next turn, and in it for a layout; nothing waits for it.
            return DispatchQueue.main.async { [weak table] in table?.setNeedsLayout() }
        }
        restless = 0
        let first = rows.first
        guard !isKnown || table.contentOffset.y != offset || table.contentSize.height != content || table.bounds.size != size
            // The end, and the bar at the top, can come nearer or go further away under a list at rest.
            || table.adjustedContentInset != inset
            || first.map({ edge(of: $0.item, table) != $0.edge }) ?? false else { return }
        // Rows can come, vanish or be measured without a layout of the table's.
        layOut { table.layoutIfNeeded() }
        guard restless == 0 else { return }
        remember()
    }

    /// The timeline has put the list somewhere on purpose, in the same turn in which a row may change: what
    /// is on screen now is the reader's place.
    func take() {
        guard let table, !rows.isEmpty else { return remember() }
        layOut { table.layoutIfNeeded() } // a move of its own (`follow`)
    }

    private func remember() {
        guard let table else { return letGo() }
        let old = rows.first
        (rows, first) = ([], nil)
        let paths = table.indexPathsForVisibleRows ?? [] // which can measure
        (offset, size, content, inset) = (table.contentOffset.y, table.bounds.size, table.contentSize.height, table.adjustedContentInset)
        isKnown = true
        guard table.window != nil else { return }
        rows = messages(at: paths, table)
        // The same place as before, to the pixel (`settled`).
        if let old, let first = rows.first, old.item == first.item, abs(old.distance - first.distance) <= 0.5 {
            for index in rows.indices { rows[index].distance += old.distance - first.distance }
        }
        if rows.isEmpty, let item = start()?.item, let edge = edge(of: item, table) {
            let row = Row(item: item, edge: edge, distance: edge - offset)
            if (0...line(table)).contains(row.distance) { first = row }
        }
    }

    /// The messages among these rows, the reader's first; none at the end of the list.
    private func messages(at paths: [IndexPath], _ table: ChatTimelineTable) -> [Row] {
        guard let source = table.dataSource as? Source, table.contentOffset.y > -table.adjustedContentInset.top + Self.nearEnd else { return [] }
        let shown = paths.sorted().compactMap { path -> Row? in
            guard let item = source.itemIdentifier(for: path), isMessage(item) else { return nil }
            let edge = table.rectForRow(at: path).maxY
            return Row(item: item, edge: edge, distance: edge - table.contentOffset.y)
        }
        // The topmost that starts below the bar; of one taller than the screen its top edge, wherever that is.
        guard let first = shown.lastIndex(where: { $0.distance <= line(table) }) ?? shown.indices.last else { return [] }
        return shown[...first].reversed() + shown[(first + 1)...]
    }
}
