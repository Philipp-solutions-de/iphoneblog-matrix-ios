//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Compound
import MatrixRustSDK
import OrderedCollections
import SwiftUI

/// A table view cell that displays a timeline item in a room. The cell is intended
/// to be configured to display a SwiftUI view and not use any UIKit.
class TimelineItemCell: UITableViewCell {
    static let reuseIdentifier = "TimelineItemCell"
    
    var item: RoomTimelineItemViewState?
    
    override func prepareForReuse() {
        item = nil
        contentView.alpha = 1 // iPhoneBlog: hidden as the loading row (updateFirstPageSign)
    }
}

/// A table view cell that displays member typing notifications. The cell is intended
/// to be configured to display a SwiftUI view and not use any UIKit.
class TimelineTypingIndicatorCell: UITableViewCell {
    static let reuseIdentifier = "TimelineTypingIndicatorCell"
}

class TypingMembersObservableObject: ObservableObject {
    @Published var members: [String] = []
    
    init(members: [String]) {
        self.members = members
    }
}

/// A table view controller that displays the timeline of a room.
///
/// This class subclasses `UIViewController` as `UITableViewController` adds some
/// extra keyboard handling magic that wasn't playing well with SwiftUI (as of iOS 16.1).
/// Also this TableViewController uses a **flipped tableview**
class TimelineTableViewController: UIViewController {
    private let coordinator: TimelineViewRepresentable.Coordinator
    private let tableView = ChatTimelineTable(frame: .zero, style: .plain) // iPhoneBlog: keeps the reader's place (ChatPlace)
    
    var timelineItemsDictionary = OrderedDictionary<TimelineItemIdentifier.UniqueID, RoomTimelineItemViewState>() {
        didSet {
            guard canApplySnapshot else {
                hasPendingItems = true
                return
            }
            
            applySnapshot()
            
            sendLastVisibleItemReadReceipt()
        }
    }
    
    /// Whether or not it is safe to update the data source with the latest items.
    private var canApplySnapshot: Bool {
        if isLive {
            // Backward pagination jumps if items are inserted whilst actively dragging.
            !isDraggingScrollView
        } else {
            // Forward pagination breaks inertial scrolling when fixing the offset.
            !scrollViewIsScrolling
        }
    }
    
    /// There are pending items in `timelineItemsDictionary` that haven't been applied to the data source.
    private var hasPendingItems = false
    
    /// The scroll view is scrolling either directly with a drag or indirectly with inertia.
    private var scrollViewIsScrolling = false {
        didSet {
            if !scrollViewIsScrolling, hasPendingItems, !isLive {
                hasPendingItems = false
                applySnapshot()
            }
            if !scrollViewIsScrolling, !isLive { paginatePublisher.send(()) } // iPhoneBlog: for goLiveAtEnd
        }
    }
    
    /// The scroll view is being dragged by the user (doesn't include scrolling with inertia)
    private var isDraggingScrollView = false {
        didSet {
            if !isDraggingScrollView, hasPendingItems, isLive {
                hasPendingItems = false
                applySnapshot()
            }
        }
    }
    
    /// Whether or not the current timeline is live or built around an event ID.
    var isLive = true {
        didSet {
            // Update isScrolledToBottom when switching back to a live timeline.
            if isLive {
                scrollViewDidScroll(tableView)
            }
        }
    }
    
    /// The state of pagination (in both directions) of the current timeline.
    var paginationState: TimelinePaginationState = .initial {
        didSet {
            // Paginate again if the threshold hasn't been satisfied.
            paginatePublisher.send(())
            hasPaginationState = true // iPhoneBlog
            updateFirstPageSign()
        }
    }
    
    /// iphoneblog: see `TimelineState.pageChecks`.
    var pageChecks = 0 {
        didSet { paginatePublisher.send(()) }
    }
    
    /// Whether the table view is about to load items from a new timeline or not.
    var isSwitchingTimelines = false
    
    /// The focussed event if navigating to an event permalink within the room.
    var focussedEvent: TimelineState.FocussedEvent? {
        didSet {
            guard let focussedEvent else { return }
            guard focussedEvent.appearance != .hasAppeared else {
                // iPhoneBlog: the room stands where it opened. After the asks still waiting in line.
                DispatchQueue.main.async { ChatReadStart.shared.settled(focussedEvent.eventID) }
                paginatePublisher.send(()) // for goLiveAtEnd
                return
            }
            scrollToItem(eventID: focussedEvent.eventID, animated: focussedEvent.appearance == .animated)
        }
    }
    
    var hideTimelineMedia = false {
        didSet {
            guard let snapshot = dataSource?.snapshot() else { return }
            tableView.place.rowsChange { _ in dataSource?.applySnapshotUsingReloadData(snapshot) } // iPhoneBlog
        }
    }
    
    /// Used to hold an observable object that the typing indicator can use
    let typingMembers = TypingMembersObservableObject(members: [])
    
    /// Updates the typing members but also updates table view items
    func setTypingMembers(_ members: [String]) {
        DispatchQueue.main.async {
            // Avoid `Publishing changes from within view update` warnings
            self.typingMembers.members = members
        }
    }
    
    @Binding private var isScrolledToBottom: Bool
    @Binding private var isReadMarkerVisible: Bool
    @Binding private var hasNewMessagesAtBottom: Bool
    @Binding private var floatingDate: Date?
    
    /// The unique ID of the read marker (NEW banner) currently in the timeline, if any.
    /// Updated by `TimelineViewRepresentable.updateUIViewController` whenever it changes.
    var readMarkerUniqueID: TimelineItemIdentifier.UniqueID?
    
    /// A work item used to auto-hide the floating date badge after scrolling stops.
    private var floatingDateHideWorkItem: DispatchWorkItem?
    
    private var timelineItemsIDs: [TimelineItemIdentifier.UniqueID] {
        timelineItemsDictionary.keys.elements.reversed()
    }
    
    /// The table's diffable data source.
    private var dataSource: UITableViewDiffableDataSource<TimelineSection, TimelineItemIdentifier.UniqueID>?
    private var cancellables = Set<AnyCancellable>()
    
    /// A publisher used to throttle back pagination requests.
    ///
    /// Our view actions get wrapped in a `Task` so it is possible that a second call in
    /// quick succession can execute before ``paginationState`` acknowledges that
    /// pagination is in progress.
    private let paginatePublisher = PassthroughSubject<Void, Never>()
    
    /// A value to determine the scroll velocity threshold to detect a change in direction of the scroll view
    private let scrollVelocityThreshold: CGFloat = 50.0
    /// A publisher used to throttle scroll direction changes
    private let scrollDirectionPublisher = PassthroughSubject<ScrollDirection, Never>()
    /// iPhoneBlog: whether the table last had messages, not only a loading row.
    private var hasMessages = false
    /// Whether or not the view has been shown on screen yet.
    private var hasAppearedOnce = false
    
    /// iPhoneBlog: a jump to one message, which stands in the middle and lights up (hub#164).
    private lazy var jump = ChatJump(tableView: tableView) { [weak self] eventID in
        guard let self, let key = timelineItemsDictionary.first(where: { $0.value.identifier.eventID == eventID })?.key else { return nil }
        return dataSource?.indexPath(for: key)
    } bars: { [weak self] in
        guard let self else { return (0, 0) }
        return (max(topOverlayInset, view.safeAreaInsets.top), max(tableView.contentInset.top, view.safeAreaInsets.bottom))
    }
    
    /// iPhoneBlog: what of this timeline the reader has seen (ios#551).
    private lazy var visit = ChatVisit(tableView: tableView, controller: self, coordinator: coordinator) { [weak self] indexPath in
        guard let self, let id = dataSource?.itemIdentifier(for: indexPath) else { return nil }
        return timelineItemsDictionary[id]
    } bars: { [weak self] in
        guard let self else { return (0, 0) }
        return (max(topOverlayInset, view.safeAreaInsets.top), max(tableView.contentInset.top, view.safeAreaInsets.bottom))
    }
    
    init(coordinator: TimelineViewRepresentable.Coordinator,
         isScrolledToBottom: Binding<Bool>,
         isReadMarkerVisible: Binding<Bool>,
         hasNewMessagesAtBottom: Binding<Bool>,
         floatingDate: Binding<Date?>,
         scrollToBottomPublisher: PassthroughSubject<Void, Never>,
         scrollToFirstItemForDatePublisher: PassthroughSubject<Void, Never>,
         scrollToReadMarkerPublisher: PassthroughSubject<TimelineItemIdentifier.UniqueID, Never>) {
        self.coordinator = coordinator
        _isScrolledToBottom = isScrolledToBottom
        _isReadMarkerVisible = isReadMarkerVisible
        _hasNewMessagesAtBottom = hasNewMessagesAtBottom
        _floatingDate = floatingDate
        
        super.init(nibName: nil, bundle: nil)
        
        tableView.register(TimelineItemCell.self, forCellReuseIdentifier: TimelineItemCell.reuseIdentifier)
        tableView.register(TimelineTypingIndicatorCell.self, forCellReuseIdentifier: TimelineTypingIndicatorCell.reuseIdentifier)
        tableView.separatorStyle = .none
        tableView.allowsSelection = false
        tableView.keyboardDismissMode = .onDrag
        tableView.backgroundColor = .compound.bgCanvasDefault
        // iPhoneBlog: no scroll bar in rooms and threads; scrolling is unchanged.
        tableView.showsVerticalScrollIndicator = false
        
        // The tableview is flipped to display the newest items at the bottom.
        tableView.transform = CGAffineTransform(scaleX: 1, y: -1)
        view.addSubview(tableView)
        // iPhoneBlog: no edge effect from iOS 26 on. With Reduce Transparency on, it is opaque and covers
        // every message of the flipped table. The bars over the table bring their own background.
        if #available(iOS 26, *) {
            tableView.topEdgeEffect.isHidden = true
            tableView.bottomEdgeEffect.isHidden = true
        }
        
        // iPhoneBlog: what the reader reads stays in its place (ChatPlace).
        tableView.place.top = { [weak self] in self.map { max($0.topOverlayInset, $0.view.safeAreaInsets.top) } ?? 0 }
        tableView.place.isMessage = { [weak self] in self?.timelineItemsDictionary[$0]?.identifier.eventID != nil }
        tableView.place.isTaken = { [weak self] in self?.jump.isHolding == true }
        tableView.place.start = { [weak self] in
            guard let self, let eventID = visit.standsAt,
                  let key = timelineItemsDictionary.first(where: { $0.value.identifier.eventID == eventID })?.key,
                  let indexPath = dataSource?.indexPath(for: key) else { return nil }
            _ = (key, indexPath)
            return nil // counter-check: nothing holds the first new message
        }
        tableView.refusesGlide = { [weak self] in self?.jump.refusesGlide() == true }
        tableView.turnsPage = { [weak self] in self?.jump.cancel() }
        
        // iPhoneBlog: the first messages' loading sign (updateFirstPageSign).
        firstPageSign.hidesWhenStopped = true
        firstPageSign.accessibilityIdentifier = "room.loading"
        view.addSubview(firstPageSign)
        tableView.publisher(for: \.contentSize)
            .removeDuplicates()
            .sink { [weak self] _ in self?.updateFirstPageSign() }
            .store(in: &cancellables)
        
        // Prevents XCUITest from invoking the diffable dataSource's cellProvider
        // for each possible cell, causing layout issues
        tableView.accessibilityElementsHidden = ProcessInfo.shouldDisableTimelineAccessibility
        
        scrollToBottomPublisher
            .sink { [weak self] _ in
                self?.scrollToNewestItem(animated: true)
            }
            .store(in: &cancellables)
        
        scrollToFirstItemForDatePublisher
            .sink { [weak self] _ in
                self?.scrollToFirstItemForCurrentDate()
            }
            .store(in: &cancellables)
        
        scrollToReadMarkerPublisher
            .sink { [weak self] uniqueID in
                self?.scrollToItem(uniqueID: uniqueID, animated: true)
            }
            .store(in: &cancellables)
        
        paginatePublisher
            .collect(.byTime(DispatchQueue.main, 0.1))
            .sink { [weak self] _ in
                self?.paginateIfNeeded()
            }
            .store(in: &cancellables)
        
        scrollDirectionPublisher
            .throttle(for: 0.5, scheduler: DispatchQueue.main, latest: true)
            .removeDuplicates()
            .sink { direction in
                coordinator.send(viewAction: .hasScrolled(direction: direction))
            }
            .store(in: &cancellables)
        
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.sendLastVisibleItemReadReceipt()
            }
            .store(in: &cancellables)
        
        configureDataSource()
    }
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not available.")
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        sendLastVisibleItemReadReceipt()
        
        guard !hasAppearedOnce else { return }
        // iPhoneBlog: at its end, with the inset that is there already. From -1 the composer's next
        // inset took it for scrolled up and left the newest messages under the composer (ios#580).
        restAtNewest()
        hasAppearedOnce = true
        paginatePublisher.send()
    }
    
    /// iPhoneBlog: a bar floating over the top of the timeline (`chatTimelineTopInset`). The table
    /// is flipped, so the visual top is its bottom inset. Not through the safe area: the flipped
    /// table would put that at the visual bottom, and its self-sizing cells there grow by it.
    var topOverlayInset: CGFloat = 0 {
        didSet {
            guard topOverlayInset != oldValue else { return }
            tableView.contentInset.bottom = topOverlayInset
            tableView.verticalScrollIndicatorInsets.bottom = topOverlayInset
        }
    }
    
    /// iPhoneBlog: the glass composer the timeline runs on under (`chatTimelineBottomInset`); the
    /// flipped table's visual bottom is its top inset.
    var bottomOverlayInset: CGFloat = 0 {
        didSet {
            guard bottomOverlayInset != oldValue else { return }
            applyBottomInset()
        }
    }
    
    /// iPhoneBlog: the composer's top edge in window coordinates (`chatComposerTop`). The table
    /// clears all of it from there down: on the iPhone the tab bar under the composer as well.
    var composerTop: CGFloat? {
        didSet {
            guard composerTop != oldValue else { return }
            applyBottomInset()
        }
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyBottomInset()
        updateFirstPageSign()
    }
    
    /// iPhoneBlog: a room's loading sign while its first messages load, in the middle of the part
    /// still empty instead of right above the composer (`ChatFirstPage`, hub#151).
    private let firstPageSign = UIActivityIndicatorView(style: .medium)
    /// The state before the first items is `.initial`, which reads as "the end is reached".
    private var hasPaginationState = false
    
    private func updateFirstPageSign() {
        let isRoom = switch coordinator.context.viewState.timelineKind {
        case .live, .detached: true
        default: false
        }
        // The loading row, if there is one: always the oldest.
        var rowHeight: CGFloat = 0
        if case .paginationIndicator = timelineItemsDictionary.values.first?.type,
           let id = timelineItemsDictionary.keys.first, let indexPath = dataSource?.indexPath(for: id),
           indexPath.section < tableView.numberOfSections, indexPath.row < tableView.numberOfRows(inSection: indexPath.section) {
            rowHeight = tableView.rectForRow(at: indexPath).height
        }
        let endReached = paginationState.backward == .endReached && (hasPaginationState || !timelineItemsDictionary.isEmpty)
        let center = !isRoom ? nil
            : ChatFirstPage.signCenter(top: max(topOverlayInset, view.safeAreaInsets.top),
                                       bottom: view.bounds.height - max(tableView.contentInset.top, view.safeAreaInsets.bottom),
                                       contentHeight: tableView.contentSize.height - rowHeight,
                                       endReached: endReached)
        if let center {
            firstPageSign.color = view.tintColor
            firstPageSign.center = CGPoint(x: view.bounds.midX, y: center)
            firstPageSign.startAnimating()
        } else {
            firstPageSign.stopAnimating()
        }
        for case let cell as TimelineItemCell in tableView.visibleCells { hideLoadingRowIfNeeded(cell) }
    }
    
    /// iPhoneBlog: one loading sign at a time: the row shows none while `firstPageSign` does.
    private func hideLoadingRowIfNeeded(_ cell: TimelineItemCell) {
        guard case .paginationIndicator = cell.item?.type else { return }
        cell.contentView.alpha = firstPageSign.isAnimating ? 0 : 1
    }
    
    /// iPhoneBlog: the inset arrives after the first layout (the composer is measured later). A
    /// table resting at the newest stays there, so the newest message is never left under the
    /// composer.
    private func applyBottomInset() {
        var inset = bottomOverlayInset
        if inset > 0, let composerTop, view.window != nil {
            inset = max(inset, view.convert(view.bounds, to: nil).maxY - composerTop)
        }
        let old = tableView.contentInset.top
        guard abs(inset - old) > 0.5 else { return }
        let atNewest = tableView.contentOffset.y <= -old + 1
        tableView.contentInset.top = inset
        tableView.verticalScrollIndicatorInsets.top = inset
        if atNewest { restAtNewest() }
    }
    
    /// iPhoneBlog: the newest message right above the composer.
    private func restAtNewest() {
        let inset = tableView.contentInset.top
        tableView.contentOffset.y = inset > 0 ? -inset : -1
    }
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        
        guard tableView.frame.size != view.frame.size else {
            return
        }
        
        tableView.frame = CGRect(origin: .zero, size: view.frame.size)
    }
    
    /// Configures a diffable data source for the timeline's table view.
    private func configureDataSource() {
        dataSource = .init(tableView: tableView) { [weak self] tableView, indexPath, id in
            switch id {
            case TimelineItemIdentifier.UniqueID(TimelineTypingIndicatorCell.reuseIdentifier):
                let cell = tableView.dequeueReusableCell(withIdentifier: TimelineTypingIndicatorCell.reuseIdentifier, for: indexPath)
                guard let self else {
                    return cell
                }
                
                cell.contentConfiguration = UIHostingConfiguration {
                    TypingIndicatorView(typingMembers: self.typingMembers)
                }
                .margins(.vertical, 0)
                .minSize(height: 0)
                .background(Color.clear)
                
                // Flipping the cell can create some issues with cell resizing, so flip the content View
                cell.contentView.transform = CGAffineTransform(scaleX: 1, y: -1)
                cell.accessibilityElements = [cell.contentView] // Ensure VoiceOver reads the content view only
                
                return cell
            default:
                let cell = tableView.dequeueReusableCell(withIdentifier: TimelineItemCell.reuseIdentifier, for: indexPath)
                guard let self, let cell = cell as? TimelineItemCell else { return cell }
                
                let viewState = timelineItemsDictionary[id]
                cell.item = viewState
                guard let viewState else {
                    return cell
                }
                
                cell.contentConfiguration = UIHostingConfiguration { [coordinator, hideTimelineMedia] in
                    // iphoneblog: no `.id(id)` here: a reused cell updates its row instead of
                    // building it again (ios#520, #171). Row state is per message (Shim/RowState.swift).
                    RoomTimelineItemView(viewState: viewState)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environmentObject(coordinator.context) // Attempted fix at a crash in TimelineItemContextMenu
                        .environment(\.timelineContext, coordinator.context)
                        .environment(\.shouldAutomaticallyLoadImages, !hideTimelineMedia)
                }
                .margins(.all, 0) // Margins are handled in the stylers
                .minSize(height: 1)
                .background(Color.clear)
                
                // Flipping the cell can create some issues with cell resizing, so flip the content View
                cell.contentView.transform = CGAffineTransform(scaleX: 1, y: -1)
                self.hideLoadingRowIfNeeded(cell) // iPhoneBlog
                return cell
            }
        }
        
        // We only animate when there's a new last message, so its safe
        // to animate from the bottom (which is the top as we're flipped).
        dataSource?.defaultRowAnimation = (UIAccessibility.isReduceMotionEnabled ? .none : .top)
        tableView.delegate = self
        
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(accessibilityReduceMotionDidChange),
                                               name: UIAccessibility.reduceMotionStatusDidChangeNotification,
                                               object: nil)
    }
    
    @objc private func accessibilityReduceMotionDidChange() {
        dataSource?.defaultRowAnimation = (UIAccessibility.isReduceMotionEnabled ? .none : .top)
    }
    
    /// Updates the table view with the latest items from the ``timelineItems`` array. After
    /// updating the data, the table will be scrolled to the bottom if it was visible otherwise
    /// the scroll position will be updated to maintain the position of the last visible item.
    private func applySnapshot() {
        guard let dataSource else { return }
        
        var snapshot = NSDiffableDataSourceSnapshot<TimelineSection, TimelineItemIdentifier.UniqueID>()
        
        // We don't want to display the typing notification in this timeline
        if coordinator.context.viewState.timelineKind != .pinned {
            snapshot.appendSections([.typingIndicator])
            snapshot.appendItems([TimelineItemIdentifier.UniqueID(TimelineTypingIndicatorCell.reuseIdentifier)])
        }
        snapshot.appendSections([.main])
        snapshot.appendItems(timelineItemsIDs)
        
        let currentSnapshot = dataSource.snapshot()
        
        // We only animate when new items come at the end of a live timeline, ignoring transitions through empty.
        let newestItemIdentifier = snapshot.mainItemIdentifiers.first
        let currentNewestItemIdentifier = currentSnapshot.mainItemIdentifiers.first
        let newestItemIDChanged = snapshot.numberOfMainItems > 0 && currentSnapshot.numberOfMainItems > 0 && newestItemIdentifier != currentNewestItemIdentifier
        let animated = isLive && !isSwitchingTimelines && newestItemIDChanged
        
        let layout: Layout? = if !isLive, newestItemIDChanged {
            snapshotLayout()
        } else {
            nil
        }
        
        tableView.place.rowsChange { isHeld in dataSource.apply(snapshot, animatingDifferences: animated && !isHeld) } // iPhoneBlog
        
        let isFilledAnew = isSwitchingTimelines || !hasMessages // iPhoneBlog
        let hadMessages = hasMessages // iPhoneBlog
        hasMessages = timelineItemsDictionary.values.contains { $0.identifier.eventID != nil }
        
        if let focussedEvent, focussedEvent.appearance != .hasAppeared {
            scrollToItem(eventID: focussedEvent.eventID, animated: focussedEvent.appearance == .animated)
        } else if isFilledAnew, goesBackToFocus() {
            // iPhoneBlog: it stands where the reader found it.
        } else if let layout {
            if !tableView.place.isHeld { restoreLayout(layout) } // iPhoneBlog
        } else if isSwitchingTimelines {
            // iPhoneBlog: with the room's first posts no way of the reader's; later, a message they
            // sent from around another post (ios#587).
            visit.putAtNewest(hadMessages: hadMessages, byReader: !coordinator.context.viewState.timelineState.takesOverByItself)
            scrollToNewestItem(animated: false, byReader: false)
        }
        
        if isSwitchingTimelines {
            coordinator.send(viewAction: .hasSwitchedTimeline)
        }
        
        // Re-evaluate after the snapshot has been applied so the new layout is reflected.
        DispatchQueue.main.async { [weak self] in
            self?.updateReadMarkerVisibility()
            // iPhoneBlog: and whether we are at the end. A snapshot moves the table without a
            // scroll event, and "Zum Ende springen" stayed after the jump back to the live
            // timeline (Thorsten, 2026-12-10).
            if let self { self.scrollViewDidScroll(self.tableView) }
            
            // Make sure we paginate with the final timeline geometry
            self?.paginatePublisher.send(())
        }
    }
    
    /// iPhoneBlog: a timeline built around a message that was swapped in after the jump had landed, or
    /// emptied and filled again, stands anywhere: back to the message (ios#555, ChatJump).
    private func goesBackToFocus() -> Bool {
        guard let eventID = focussedEvent?.eventID, jump.stands(at: eventID),
              !coordinator.context.viewState.timelineState.isLive else { return false }
        guard hasMessages else { return true } // they are still to come
        return jump.goBack(to: eventID) { settleStart(eventID: $0) }
    }
    
    /// Scrolls to the newest item in the timeline.
    private func scrollToNewestItem(animated: Bool, byReader: Bool = true) {
        guard !timelineItemsIDs.isEmpty else {
            return
        }
        jump.cancel()
        if byReader { visit.leaves() }
        tableView.scrollToRow(at: IndexPath(item: 0, section: 0), at: .top, animated: animated)
        if tableView.isScrollAnimating { tableView.place.glidesToEnd() } // iPhoneBlog
        scrollDirectionPublisher.send(.bottom)
    }
    
    /// Scrolls to the oldest item in the timeline.
    private func scrollToOldestItem(animated: Bool) {
        // The data source can lag behind timelineItemsIDs, so scroll against the table's actual
        // contents to avoid targeting a section or row that doesn't exist yet.
        guard tableView.numberOfSections > 1,
              tableView.numberOfRows(inSection: 1) > 0 else {
            return
        }
        jump.cancel()
        visit.leaves()
        tableView.scrollToRow(at: IndexPath(item: tableView.numberOfRows(inSection: 1) - 1, section: 1), at: .bottom, animated: animated)
        scrollDirectionPublisher.send(.top)
    }
    
    /// Scrolls to the item with the corresponding unique ID. Used to jump to virtual items like
    /// the read marker that have no event ID. Positions the item near the middle of the viewport
    /// so the user can see what's above and below the marker.
    private func scrollToItem(uniqueID: TimelineItemIdentifier.UniqueID, animated: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let indexPath = dataSource?.indexPath(for: uniqueID) else { return }
            jump.cancel()
            visit.leaves()
            tableView.scrollToRow(at: indexPath, at: .middle, animated: animated)
        }
    }
    
    /// Scrolls to the item with the corresponding event ID if loaded in the timeline.
    private func scrollToItem(eventID: String, animated: Bool) {
        DispatchQueue.main.async { [weak self] in // Fixes #2805
            guard let self else { return }
            guard !visit.isLate(eventID) else { return } // iPhoneBlog: the reader went to the end meanwhile
            if let kvPair = timelineItemsDictionary.first(where: { $0.value.identifier.eventID == eventID }),
               let indexPath = dataSource?.indexPath(for: kvPair.key) {
                // iPhoneBlog: the first unread message goes to the visual top (ChatReadStart), any
                // other to the middle (ChatJump, which also avoids the bump the middle gave here).
                if ChatReadStart.shared.didOpen(eventID) {
                    jump.cancel()
                    tableView.scrollToRow(at: indexPath, at: .bottom, animated: animated)
                    settleStart(eventID: eventID)
                    jump.opened(at: eventID)
                    visit.starts(at: eventID)
                } else {
                    visit.leaves()
                    jump.go(to: eventID, animated: animated)
                }
                coordinator.send(viewAction: .scrolledToFocussedItem)
                // Ensure VoiceOver focus happens after the scroll animation (if any)
                DispatchQueue.main.asyncAfter(deadline: .now() + (animated ? 0.5 : 0.0)) {
                    if let cell = self.tableView.cellForRow(at: indexPath) {
                        UIAccessibility.post(notification: .layoutChanged, argument: cell)
                    }
                }
            }
        }
    }
    
    /// iPhoneBlog: the last read message right under the bar floating over the timeline, the start
    /// message below it (ios#551).
    /// `scrollToRow` stops at the adjusted inset, and the flipped table adds the safe area at the
    /// screen's bottom (the tab bar) to it at the visual top: the message sat 83 pt, two or three
    /// rows, below the bar. Again on the next run loop, once the rows below it are laid out.
    func settleStart(eventID: String) {
        let settle = { [weak self] in
            guard let self else { return }
            tableView.layoutIfNeeded()
            guard let delta = startDelta(eventID: eventID), abs(delta) > 0.5 else { return }
            let inset = tableView.adjustedContentInset
            let highest = max(-inset.top, tableView.contentSize.height - tableView.bounds.height + inset.bottom)
            tableView.contentOffset.y = min(max(tableView.contentOffset.y - delta, -inset.top), highest)
            tableView.place.take()
        }
        settle()
        DispatchQueue.main.async { settle() }
    }
    
    /// How far below its place the start message stands.
    private func startDelta(eventID: String) -> CGFloat? {
        guard let key = timelineItemsDictionary.first(where: { $0.value.identifier.eventID == eventID })?.key,
              let indexPath = dataSource?.indexPath(for: key) else { return nil }
        let row = tableView.convert(tableView.rectForRow(at: indexPath), to: view)
        return row.minY - max(topOverlayInset, view.safeAreaInsets.top) - visit.lead(above: indexPath)
    }

    /// Checks whether or not pagination is needed in either direction and requests one if so.
    ///
    /// **Note:** Prefer not to call this directly, instead using ``paginatePublisher`` to throttle requests.
    private func paginateIfNeeded() {
        guard !hasPendingItems else { return }
        
        if paginationState.backward == .idle,
           tableView.contentOffset.y > tableView.contentSize.height - tableView.visibleSize.height * 2.0 {
            coordinator.send(viewAction: .paginateBackwards)
        }
        if !isLive,
           paginationState.forward == .idle,
           tableView.contentOffset.y < tableView.visibleSize.height {
            coordinator.send(viewAction: .paginateForwards)
        }
        goLiveAtEnd()
    }
    
    /// iPhoneBlog: a timeline built around a message (a link, the first unread message) has no newer
    /// page left and the reader stands at its end: the live timeline takes over, which also shows
    /// what comes in from now on. That one opens at its end, so for a reader further up it waits:
    /// they would lose their place, and the messages in between (ios#569).
    private func goLiveAtEnd() {
        guard !isLive, visit.emptyRoom.mayGoLive, !isSwitchingTimelines, paginationState.forward == .endReached, !scrollViewIsScrolling,
              focussedEvent.map({ $0.appearance == .hasAppeared }) ?? true,
              tableView.contentOffset.y <= -tableView.adjustedContentInset.top + 80 else { return }
        guard !jump.isHolding else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.paginatePublisher.send(()) }
            return
        }
        let oldest = (tableView.indexPathsForVisibleRows ?? []).sorted().last { eventID(at: $0) != nil }
        _ = oldest // counter-check: it takes over at once
        coordinator.send(viewAction: .focusLive(from: nil))
    }
    
    /// iPhoneBlog: the message in that row, as its cell shows it.
    private func eventID(at indexPath: IndexPath) -> String? {
        (tableView.cellForRow(at: indexPath) as? TimelineItemCell)?.item?.identifier.eventID
    }
    
    /// Updates the `isReadMarkerVisible` binding based on whether the read marker is currently
    /// on screen or below the viewport (already scrolled past).
    ///
    /// In the flipped table view, "above the viewport" means a higher index path. The marker is
    /// considered "visible or below" iff its index path ≤ the maximum visible index path.
    private func updateReadMarkerVisibility() {
        let isVisible: Bool = {
            guard let readMarkerUniqueID,
                  let readMarkerIndexPath = dataSource?.indexPath(for: readMarkerUniqueID),
                  let visibleIndexPaths = tableView.indexPathsForVisibleRows,
                  let maxVisibleIndexPath = visibleIndexPaths.max() else {
                return false
            }
            return readMarkerIndexPath <= maxVisibleIndexPath
        }()
        
        if isReadMarkerVisible != isVisible {
            isReadMarkerVisible = isVisible
        }
    }
    
    /// iPhoneBlog: the visit looks once the list rests, and reads only what was seen (ChatVisit).
    private func sendLastVisibleItemReadReceipt() {
        visit.look()
    }
}

// MARK: - UITableViewDelegate

extension TimelineTableViewController: UITableViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        paginatePublisher.send(())
        
        // Dispatch to fix runtime warning about making changes during a view update.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            
            // iPhoneBlog: near the newest message counts as the end, not only exactly there: the
            // newest row on screen, or within 80 points of the end. The table is upside down, so
            // the end sits at minus the inset. "Zum Ende springen" stayed at the end with an exact
            // check and with 24 points (Thorsten, 2026-12-10: "not pixel perfect").
            let newestVisible = self.tableView.indexPathsForVisibleRows?.contains(IndexPath(row: 0, section: 0)) ?? false
            let isScrolledToBottom = newestVisible || scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top + 80
            
            // Only update the binding on changes to avoid needlessly recomputing the hierarchy when scrolling.
            if self.isScrolledToBottom != isScrolledToBottom {
                self.isScrolledToBottom = isScrolledToBottom
                if isScrolledToBottom, self.hasNewMessagesAtBottom {
                    self.hasNewMessagesAtBottom = false
                }
            }
            
            if !isScrolledToBottom {
                updateFloatingDate()
            }
            
            updateReadMarkerVisibility()
        }
        
        // We never want the table view to be fully at the bottom to allow the status bar tap to work properly
        if scrollView.contentOffset.y == 0 {
            scrollView.contentOffset.y = -1
        }
        
        let velocity = scrollView.panGestureRecognizer.velocity(in: scrollView.superview).y
        if velocity > scrollVelocityThreshold {
            scrollDirectionPublisher.send(.top)
        } else if velocity < -scrollVelocityThreshold {
            scrollDirectionPublisher.send(.bottom)
        }
    }
    
    // iphoneblog: per cell, since a reused cell's row no longer appears again in SwiftUI (ios#520).
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard let item = (cell as? TimelineItemCell)?.item else { return }
        coordinator.send(viewAction: .itemAppeared(itemID: item.identifier))
    }
    
    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard let item = (cell as? TimelineItemCell)?.item else { return }
        coordinator.send(viewAction: .itemDisappeared(itemID: item.identifier))
    }
    
    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        scrollToOldestItem(animated: true)
        return false
    }
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        jump.cancel()
        visit.scrolled()
        // iPhoneBlog: a finger on the list ends the opening; a late change no longer moves it back.
        if let focussedEvent, ChatReadStart.shared.isSettling(focussedEvent.eventID) {
            self.focussedEvent?.appearance = .hasAppeared
        }
        isDraggingScrollView = true
        scrollViewIsScrolling = true
    }
    
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        sendLastVisibleItemReadReceipt()
        
        isDraggingScrollView = false
        if !decelerate {
            scrollViewIsScrolling = false
        }
    }
    
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        sendLastVisibleItemReadReceipt()
        scrollViewIsScrolling = false
    }
    
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        jump.scrollingEnded()
        scrollViewDidScroll(scrollView) // iPhoneBlog: settle "Zum Ende springen" where the jump ended
        sendLastVisibleItemReadReceipt()
    }
}

// MARK: - Floating Date Badge

extension TimelineTableViewController {
    /// Computes the timestamp for the topmost visible timeline item
    /// and updates the floating date binding.
    func updateFloatingDate() {
        guard let date = newestVisibleDate() else {
            return
        }
        
        // Before updating it already schedule it's removal or the future.
        // The schedule needs to happen regardless of a value change
        // to extend the display duration of the floating date.
        scheduleFloatingDateHide()
        
        // Only update when the calendar day changes to avoid needless SwiftUI recomputation.
        if floatingDate.map({ !Calendar.current.isDate($0, inSameDayAs: date) }) ?? true {
            floatingDate = date
        }
    }
    
    /// Schedules the floating date badge to be hidden after a delay.
    func scheduleFloatingDateHide() {
        floatingDateHideWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.floatingDate = nil
        }
        floatingDateHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: workItem)
    }
    
    /// Scrolls to the first (oldest) item on the same calendar day as the current floating date.
    private func scrollToFirstItemForCurrentDate() {
        guard let floatingDate else { return }
        // timelineItemsDictionary is ordered oldest-first; the first match is the earliest item for that day.
        for uniqueID in timelineItemsDictionary.keys {
            if let timestamp = timelineItemsDictionary[uniqueID]?.timestamp,
               Calendar.current.isDate(timestamp, inSameDayAs: floatingDate),
               let indexPath = dataSource?.indexPath(for: uniqueID) {
                // The table view is flipped, so .bottom aligns the cell to the visual top.
                jump.cancel()
                visit.leaves()
                tableView.scrollToRow(at: indexPath, at: .bottom, animated: true)
                return
            }
        }
    }
    
    /// Returns the timestamp of the newest visible timeline item.
    ///
    /// The table view is flipped, so the "newest" visible cell on screen is
    /// actually the *last* index path in `indexPathsForVisibleRows`.
    private func newestVisibleDate() -> Date? {
        guard let visibleIndexPaths = tableView.indexPathsForVisibleRows,
              !visibleIndexPaths.isEmpty else {
            return nil
        }
        
        // In a flipped table view the last index path is the topmost item on screen.
        let orderedPaths = visibleIndexPaths.reversed()
        
        // Walk from topmost downward and return the timestamp of the first item that has one.
        for indexPath in orderedPaths {
            if let uniqueID = dataSource?.itemIdentifier(for: indexPath),
               let timestamp = timelineItemsDictionary[uniqueID]?.timestamp {
                return timestamp
            }
        }
        
        return nil
    }
}

// MARK: - Layout

extension TimelineTableViewController {
    /// The sections of the table view used in the diffable data source.
    nonisolated enum TimelineSection {
        case main
        case typingIndicator
    }
    
    /// A representation of the table's layout based on a particular item.
    private struct Layout {
        let id: TimelineItemIdentifier
        let frame: CGRect
    }
    
    /// The current layout of the table, based on the newest timeline item.
    private func snapshotLayout() -> Layout? {
        guard let newestItemID = newestVisibleItemID(),
              let newestCellFrame = cellFrame(for: newestItemID.uniqueID) else {
            return nil
        }
        return Layout(id: newestItemID, frame: newestCellFrame)
    }
    
    /// Restores the timeline's layout from an old snapshot.
    private func restoreLayout(_ layout: Layout) {
        if let indexPath = dataSource?.indexPath(for: layout.id.uniqueID) {
            tableView.place.letGo() // iPhoneBlog: a glide to the newest message stops here
            // Scroll the item into view.
            tableView.scrollToRow(at: indexPath, at: .top, animated: false)
            
            // Remove any unwanted offset that was added by scrollToRow.
            if let frame = cellFrame(for: layout.id.uniqueID) {
                let deltaY = frame.maxY - layout.frame.maxY
                if deltaY != 0 {
                    tableView.contentOffset.y -= deltaY
                }
            }
        }
    }
    
    /// Returns the frame of the cell for a particular timeline item.
    private func cellFrame(for uniqueID: TimelineItemIdentifier.UniqueID) -> CGRect? {
        guard let timelineCell = tableView.visibleCells.first(where: { ($0 as? TimelineItemCell)?.item?.identifier.uniqueID == uniqueID }) else {
            return nil
        }
        
        return tableView.convert(timelineCell.frame, to: tableView.superview)
    }
    
    /// The item ID of the newest visible item in the timeline.
    private func newestVisibleItemID() -> TimelineItemIdentifier? {
        guard let timelineCell = tableView.visibleCells.first(where: {
            guard let cell = $0 as? TimelineItemCell else { return false }
            return !(cell.item?.type is PaginationIndicatorRoomTimelineItem)
        }) else {
            return nil
        }
        return (timelineCell as? TimelineItemCell)?.item?.identifier
    }
}

private extension NSDiffableDataSourceSnapshot<TimelineTableViewController.TimelineSection, TimelineItemIdentifier.UniqueID> {
    var numberOfMainItems: Int {
        guard sectionIdentifiers.contains(.main) else { return 0 }
        return numberOfItems(inSection: .main)
    }
    
    var mainItemIdentifiers: [TimelineItemIdentifier.UniqueID] {
        guard sectionIdentifiers.contains(.main) else { return [] }
        return itemIdentifiers(inSection: .main)
    }
}
