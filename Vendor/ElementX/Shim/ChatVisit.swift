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
        /// The post to go to instead of reading: more came than fits on the screen.
        public var goesTo: String?

        public init(seen: [String] = [], reads: String? = nil, goesTo: String? = nil) {
            self.seen = seen
            self.reads = reads
            self.goesTo = goesTo
        }
    }

    public private(set) var arrival: ChatNews.Arrival
    /// The post the screen is on its way to. Nothing is read until it stands there.
    public private(set) var target: String?
    /// The timeline was swapped and the list has no place in it yet.
    private var isSwapped = false
    private var hasScrolled = false
    public private(set) var isAtEnd = false
    /// The list stands where it opened: nobody moved it.
    public var isWhereItOpened: Bool { target == nil && !isSwapped && !hasScrolled }

    /// The posts on screen at the last look.
    private var lastSeen: Set<String> = []

    public init(arrival: ChatNews.Arrival = .readPosition, target: String? = nil) {
        self.arrival = arrival
        self.target = target
    }

    /// The screen is asked to show this post.
    public mutating func goes(to post: String, as arrival: ChatNews.Arrival) {
        self.arrival = arrival
        target = post
        hasScrolled = false
    }

    /// The list stands at this post.
    public mutating func landed(on post: String) {
        guard target == nil || target == post else { return }
        target = nil
        isSwapped = false
    }

    /// The post cannot be found: the list stays at the end, where the reader did not go.
    public mutating func gaveUp() {
        guard target != nil else { return }
        target = nil
        isSwapped = false
        hasScrolled = false
        arrival = .fallback
    }

    /// The reader moved the list: where it rests now is where they look, unless it still loads
    /// towards its place.
    public mutating func scrolled() {
        hasScrolled = true
        if target == nil { isSwapped = false }
    }

    /// The posts changed; to be told before the next look. After a swap (`isSwapping`), or a gap
    /// that took away everything on screen, the list has no place until it lands somewhere.
    public mutating func timeline(holds posts: Set<String>, isSwapping: Bool) {
        let isGone = !lastSeen.isEmpty && !isAtEnd && lastSeen.isDisjoint(with: posts)
        if isSwapping || isGone { isSwapped = true }
    }

    /// - Parameters:
    ///   - rows: the posts with a row on screen, newest first.
    ///   - visible: what the bars leave of the screen.
    ///   - newest: the newest post there is; nil while the timeline does not reach the end.
    ///   - firstNew: the oldest new post there is, on screen or not.
    public mutating func look(rows: [Row], visible: ClosedRange<CGFloat>, newest: String?, firstNew: String? = nil) -> Look {
        guard target == nil else { return Look() }
        let seen = rows.filter { visible.contains($0.bottom) }.map(\.id)
        let atEnd = newest != nil && seen.contains { $0 == newest }
        if isSwapped {
            guard atEnd else { return Look() }
            isSwapped = false
        }
        lastSeen = Set(seen)
        isAtEnd = atEnd
        guard ChatNews.reads(after: arrival, isAtEnd: atEnd, hasScrolled: hasScrolled) else { return Look(seen: seen) }
        if atEnd { arrival = .readPosition }
        return Look(seen: seen, reads: seen.first)
    }
}

/// How long a screen waits before it opens.
public enum ChatOpeningWait {
    /// Where it opens: what is known after a short look at the receipts, else what the server says.
    /// Nil: no answer in time.
    public static func start<Start: Sendable>(quick: Duration = .seconds(1), limit: Duration = .seconds(5),
                                              refresh: @escaping @MainActor () async -> Void, known: @MainActor () -> Start?,
                                              ask: @escaping @MainActor () async -> Start) async -> Start? {
        await refresh()
        if let known = known() { return known }
        return await ask()
    }

    /// Until the next try to look at a list that is not in sight: nil once its screen is gone, whose
    /// return starts a new look.
    public static func pause(round: Int, isInWindow: Bool) -> Duration? {
        round < 150 ? .milliseconds(200) : nil
    }
}

// MARK: - The table

/// The open rooms' and threads' visits: how each was opened, and its "Neu" line.
@MainActor
public final class ChatVisits: ObservableObject {
    public static let shared = ChatVisits()

    public struct Visit: Equatable {
        public var rule: ChatVisitRule
        /// The first new post when the screen opened: the "Neu" line stands above it for the whole visit.
        public var firstNew: String?
        /// The post that could not be shown: the table no longer waits for it.
        var lost: String?
        var asked = ContinuousClock.now
    }

    /// The table changes these while SwiftUI updates it, so the views hear of it a turn later.
    public private(set) var visits: [ChatNewsStore.Place: Visit] = [:] {
        didSet {
            guard !isTelling, visits != oldValue else { return }
            isTelling = true
            DispatchQueue.main.async { [self] in
                isTelling = false
                objectWillChange.send()
            }
        }
    }

    private var isTelling = false
    /// How an open screen goes to one of its posts.
    var ways: [ChatNewsStore.Place: @MainActor (String) -> Void] = [:]

    /// - Parameter request: the post a search hit, a link or a notification is about to show.
    func open(_ place: ChatNewsStore.Place, start: ChatReadStart.Start, request: ChatFocusRequests.Request? = nil) {
        var rule = switch start {
        case .at(let eventID): ChatVisitRule(target: eventID)
        case .end: ChatVisitRule()
        case .notFound: ChatVisitRule(arrival: .fallback)
        }
        if let request { rule = ChatVisitRule(arrival: request.arrival, target: request.eventID) }
        visits[place] = Visit(rule: rule, firstNew: start.eventID)
    }

    func close(_ place: ChatNewsStore.Place) {
        visits[place] = nil
        ways[place] = nil
    }

    func goes(_ place: ChatNewsStore.Place, to eventID: String, as arrival: ChatNews.Arrival) {
        guard var visit = visits[place] else { return }
        visit.rule.goes(to: eventID, as: arrival)
        visit.lost = nil
        visit.asked = .now
        if arrival == .readPosition { visit.firstNew = eventID }
        visits[place] = visit
    }

    /// Still loading towards it: it is not lost yet.
    func isLoading(_ place: ChatNewsStore.Place) { visits[place]?.asked = .now }

    func gaveUp(_ place: ChatNewsStore.Place, on eventID: String) {
        guard var visit = visits[place], visit.rule.target == eventID else { return }
        visit.rule.gaveUp()
        visit.lost = eventID
        visits[place] = visit
    }

    /// Changes the rule.
    func change<T>(_ place: ChatNewsStore.Place, _ change: (inout ChatVisitRule) -> T) -> T? {
        guard var rule = visits[place]?.rule else { return nil }
        let old = rule, result = change(&rule)
        if rule != old { visits[place]?.rule = rule }
        return result
    }

    /// The post the "Neu" line stands above; nil: none. `visits[place] == nil`: nobody decided.
    func line(in place: ChatNewsStore.Place) -> String? {
        // Out of sight, news belongs to the next look at it.
        if ChatKitReads.isOnScreen?(place.roomID, place.root) == false,
           case .firstNew(let eventID) = ChatNewsStore.shared.opening(roomID: place.roomID, root: place.root) {
            visits[place]?.firstNew = eventID
        }
        return visits[place]?.firstNew
    }
}

extension ChatReadStart.Start {
    var eventID: String? {
        if case .at(let eventID) = self { eventID } else { nil }
    }
}

/// The table's side of a visit: looks once the list rests, lights up what is new, and says what
/// to read.
@MainActor
final class ChatVisit {
    private weak var tableView: UITableView?
    private weak var controller: TimelineTableViewController?
    private let coordinator: TimelineViewRepresentable.Coordinator
    private let item: @MainActor (IndexPath) -> RoomTimelineItemViewState?
    private let bars: @MainActor () -> (top: CGFloat, bottom: CGFloat)

    private var looking: Task<Void, Never>?
    private var again = false
    private var flash = ChatNewsFlash()
    /// The message the last timeline had been put at: no landing in the next one.
    private var oldFocus: String?
    private var growth: AnyCancellable?

    /// How long the list must stand still before what it shows counts as seen.
    private static let rest = Duration.milliseconds(200)
    /// Without a sign of loading, a post asked for is lost after this.
    private static let patience = Duration.seconds(20)

    init(tableView: UITableView, controller: TimelineTableViewController, coordinator: TimelineViewRepresentable.Coordinator,
         item: @escaping @MainActor (IndexPath) -> RoomTimelineItemViewState?,
         bars: @escaping @MainActor () -> (top: CGFloat, bottom: CGFloat)) {
        self.tableView = tableView
        self.controller = controller
        self.coordinator = coordinator
        self.item = item
        self.bars = bars
        // Told before the rows follow: a thread's card that appears now makes its row taller.
        growth = ChatNewsStore.shared.objectWillChange.sink { [weak self] in self?.holdStart() }
    }

    /// The first new message stays where the room opened on it until the reader moves the list.
    private func holdStart() {
        guard let place, let visit = ChatVisits.shared.visits[place], visit.rule.isWhereItOpened, let first = visit.firstNew,
              let delta = controller?.startDelta(eventID: first), abs(delta) < 1 else { return }
        Task { [weak self] in
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, ChatVisits.shared.visits[place]?.rule.isWhereItOpened == true else { return }
                controller?.settleStart(eventID: first)
            }
        }
    }

    /// Media and pinned timelines are no visit: they read nothing.
    private var place: ChatNewsStore.Place? {
        let state = coordinator.context.viewState
        return switch state.timelineKind {
        case .live, .detached: .init(roomID: state.roomID, root: nil)
        case .thread(let root): .init(roomID: state.roomID, root: root)
        default: nil
        }
    }

    // MARK: What the table tells

    func scrolled() {
        guard let place else { return }
        _ = ChatVisits.shared.change(place) { $0.scrolled() }
    }

    /// Something moved. A timeline just swapped loses its place here, at once; the look comes later.
    func look() {
        guard let place, let controller else { return }
        let posts = Set(controller.timelineItemsDictionary.values.compactMap(\.identifier.eventID))
        if controller.isSwitchingTimelines {
            oldFocus = controller.focussedEvent.flatMap { $0.appearance == .hasAppeared ? $0.eventID : nil }
        }
        _ = ChatVisits.shared.change(place) { $0.timeline(holds: posts, isSwapping: controller.isSwitchingTimelines) }
        again = true
        guard looking == nil else { return }
        looking = Task { [weak self] in
            while let self, again {
                again = false
                await waitAndLook()
            }
            self?.looking = nil
        }
    }

    private func waitAndLook() async {
        // The screen may still slide in, and a place may still load.
        for _ in 0..<150 {
            guard let before = tableView?.contentOffset.y else { return }
            try? await Task.sleep(for: Self.rest)
            guard let tableView, let controller, let place, let visit = ChatVisits.shared.visits[place] else { return }
            guard tableView.contentOffset.y == before, !tableView.isTracking, !tableView.isDecelerating else { continue }
            guard UIApplication.shared.applicationState == .active else { return } // looked at again when it is
            guard ChatKitReads.isOnScreen?(place.roomID, place.root) ?? true, tableView.window != nil else { continue }

            if let focus = controller.focussedEvent, focus.eventID != visit.lost {
                guard focus.appearance == .hasAppeared else { giveUpIfLost(place, visit); continue }
                if focus.eventID != oldFocus || visit.rule.target == focus.eventID { land(on: focus.eventID, place: place) }
            }
            guard ChatVisits.shared.visits[place]?.rule.target == nil else { giveUpIfLost(place, visit); continue }
            return look(at: tableView, controller, place)
        }
    }

    private func giveUpIfLost(_ place: ChatNewsStore.Place, _ visit: ChatVisits.Visit) {
        guard let target = visit.rule.target, visit.asked.duration(to: .now) > Self.patience else { return }
        ChatVisits.shared.gaveUp(place, on: target)
    }

    private func land(on eventID: String, place: ChatNewsStore.Place) {
        guard let visit = ChatVisits.shared.visits[place] else { return }
        // A jump lights its message up itself (ChatJump).
        if visit.rule.target == eventID, visit.rule.arrival != .readPosition { _ = flash.lights(seen: [eventID], new: [eventID]) }
        oldFocus = eventID
        _ = ChatVisits.shared.change(place) { $0.landed(on: eventID) }
    }

    private func look(at tableView: UITableView, _ controller: TimelineTableViewController, _ place: ChatNewsStore.Place) {
        let shown = (tableView.indexPathsForVisibleRows ?? []).sorted().compactMap { path -> (item: RoomTimelineItemViewState, id: String, bottom: CGFloat)? in
            guard let item = item(path), let id = item.identifier.eventID else { return nil }
            return (item, id, tableView.convert(tableView.rectForRow(at: path), to: controller.view).maxY)
        }
        let covered = bars()
        // A row ends a few points under its text.
        let visible = covered.top...max(covered.top, controller.view.bounds.height - covered.bottom + 6)
        let newest = controller.isLive ? controller.timelineItemsDictionary.values.last { $0.identifier.eventID != nil }?.identifier.eventID : nil
        guard let look = ChatVisits.shared.change(place, {
            $0.look(rows: shown.map { .init(id: $0.id, bottom: $0.bottom) }, visible: visible, newest: newest)
        }) else { return }

        let new = Set(shown.filter { look.seen.contains($0.id) && isNew($0.item, place) }.map(\.id))
        for eventID in flash.lights(seen: look.seen, new: new) { ChatJumpLight.shared.land(on: eventID) }
        if let row = shown.first(where: { $0.id == look.reads }) {
            coordinator.send(viewAction: .sendReadReceiptIfNeeded(row.item.identifier))
        }
    }

    private func isNew(_ item: RoomTimelineItemViewState, _ place: ChatNewsStore.Place) -> Bool {
        guard let id = item.identifier.eventID, let post = item.type.post else { return false }
        let known = ChatNews.Post(id: id, sender: post.sender.id, date: post.timestamp, root: place.root,
                                  isImported: ChatImported.origin(eventID: id) != nil)
        return ChatNewsStore.shared.isNew(known, roomID: place.roomID)
            ?? (!post.isOutgoing && ChatReads.isUnread(roomID: place.roomID, root: place.root, date: post.timestamp))
    }

    // MARK: Where the first new message stands

    /// How far below the top the first new message goes: the last read one stands above it (C19),
    /// or its end when it is tall.
    func lead(above path: IndexPath) -> CGFloat {
        guard let tableView, let controller, path.section < tableView.numberOfSections else { return 0 }
        var height: CGFloat = 0
        for row in (path.row + 1)..<max(path.row + 1, tableView.numberOfRows(inSection: path.section)) {
            let above = IndexPath(row: row, section: path.section)
            height += tableView.rectForRow(at: above).height
            guard item(above)?.identifier.eventID != nil else { continue }
            let covered = bars()
            return min(height, (controller.view.bounds.height - covered.top - covered.bottom) / 3)
        }
        return 0
    }
}

extension RoomTimelineItemType {
    /// The message this row shows; nil for lines, markers and state.
    var post: (any EventBasedTimelineItemProtocol)? {
        switch self {
        case .text(let item): item
        case .image(let item): item
        case .video(let item): item
        case .audio(let item): item
        case .file(let item): item
        case .gallery(let item): item
        case .emote(let item): item
        case .notice(let item): item
        case .encrypted(let item): item
        case .sticker(let item): item
        case .location(let item): item
        case .poll(let item): item
        case .voice(let item): item
        default: nil
        }
    }
}

/// A thread's timeline loads backwards from its end; its first new reply can lie further back
/// than the first page. Nothing is read on the way (C22).
@MainActor
enum ChatThreadPlace {
    static func load(_ eventID: String, of place: ChatNewsStore.Place, in controller: TimelineControllerProtocol,
                     then: (@MainActor () -> Void)? = nil) {
        Task {
            for _ in 0..<80 {
                guard ChatVisits.shared.visits[place]?.rule.target == eventID else { return }
                if controller.timelineItems.contains(where: { $0.id.eventID == eventID }) { then?(); return }
                if !controller.timelineItems.isEmpty, controller.paginationState.backward == .endReached { break }
                if case .success = await controller.paginateBackwards(requestSize: 50) { ChatVisits.shared.isLoading(place) }
                try? await Task.sleep(for: .milliseconds(250))
            }
            ChatVisits.shared.gaveUp(place, on: eventID)
        }
    }
}

// MARK: - The buttons over the composer

/// "Zum Ende springen" with the number of new posts; "Zum ersten Neuen" where the first new post
/// could not be found (C23); at the room's end the way to its threads with news (C12). These two
/// stand at the top: at the end, the newest message is right above the composer.
struct ChatTimelineButtons: View {
    @ObservedObject var context: TimelineViewModel.Context
    @ObservedObject private var visits = ChatVisits.shared
    @ObservedObject private var news = ChatNewsStore.shared
    @State private var isSearching = false

    var body: some View {
        if let place {
            let isAtEnd = !context.viewState.shouldShowScrollToBottomButton
            let count = news.newCount(roomID: place.roomID, root: place.root) ?? 0
            VStack {
                if visits.visits[place]?.rule.arrival == .fallback,
                   news.opening(roomID: place.roomID, root: place.root) != .end {
                    pill("Zum ersten Neuen", icon: "arrow.up", id: "room.firstNew") { goToFirstNew(place) }
                        .disabled(isSearching)
                } else if isAtEnd, place.root == nil, count == 0, case let threads = news.threadsWithNews(roomID: place.roomID),
                          let first = threads.first {
                    pill(threads.count == 1 ? "1 Thread mit Neuem" : "\(threads.count) Threads mit Neuem", icon: "bubble.left.and.bubble.right",
                         id: "room.threadsWithNews") {
                        ChatKitAccount.host?.openThread(roomID: place.roomID, rootEventID: first)
                    }
                }
                Spacer(minLength: 0)
                ChatJumpToEndButton(isHidden: isAtEnd, newCount: count) { context.send(viewAction: .scrollToBottom) }
            }
            .padding(.top, 52) // under the floating date
            .padding(.bottom, 12)
        }
    }

    private var place: ChatNewsStore.Place? {
        switch context.viewState.timelineKind {
        case .live, .detached: .init(roomID: context.viewState.roomID, root: nil)
        case .thread(let root): .init(roomID: context.viewState.roomID, root: root)
        default: nil
        }
    }

    private func pill(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ChatKitStyle.current.colors.news)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .modifier(PillGlass())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
        .transition(.opacity)
    }

    private func goToFirstNew(_ place: ChatNewsStore.Place) {
        guard !isSearching else { return }
        isSearching = true
        Task {
            defer { isSearching = false }
            guard let start = await ChatKitAccount.session?.start(of: place) else { return }
            switch start {
            case .at(let eventID):
                _ = ChatReadStart.shared.start(eventID)
                ChatVisits.shared.goes(place, to: eventID, as: .readPosition)
                visits.ways[place]?(eventID)
            case .end: context.send(viewAction: .scrollToBottom)
            case .notFound: break // the button stays
            }
        }
    }

    private struct PillGlass: ViewModifier {
        func body(content: Content) -> some View {
            if #available(iOS 26, *) {
                content.glassEffect(.regular.interactive(), in: .capsule)
            } else {
                content.background(.regularMaterial, in: Capsule())
            }
        }
    }
}
