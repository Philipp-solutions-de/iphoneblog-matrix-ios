import Combine
import SwiftUI
import UIKit

/// The timeline as a UICollectionView, wrapped for SwiftUI.
///
/// The list is upside down (the collection view flipped, every cell flipped back): row 0 is the
/// newest message at the bottom. So it opens at the newest message without a scroll, stays
/// pinned there while messages arrive, and older pages, added at the far end, never move what
/// the reader sees. Cells are SwiftUI rows (`OwnRowView`) in UIHostingConfiguration, sized by
/// themselves; the diffable data source reconfigures only rows whose value changed.
struct OwnTimelineView: UIViewControllerRepresentable {
    let timeline: OwnTimeline
    let host: ChatHost
    /// What the rows show over the screen: the menu, the picker, the viewer.
    let present: OwnRowPresenter

    func makeUIViewController(context: Context) -> OwnTimelineController {
        OwnTimelineController(timeline: timeline, host: host, present: present)
    }

    func updateUIViewController(_ controller: OwnTimelineController, context: Context) {}
}

/// The screen-wide parts a row opens.
struct OwnRowPresenter {
    var showMenu: (OwnMessage) -> Void
    var showReactionPicker: (OwnMessage) -> Void
    var openMedia: (OwnMediaOpen) -> Void
}

@MainActor
final class OwnTimelineController: UIViewController, UICollectionViewDelegate {
    private let timeline: OwnTimeline
    private weak var host: ChatHost?
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    /// The rows by ID, newest first (the collection's order).
    private var rows: [String: OwnTimelineRow] = [:]
    private var order: [String] = []
    private var watches: Set<AnyCancellable> = []
    private var appliedOnce = false
    private let present: OwnRowPresenter

    init(timeline: OwnTimeline, host: ChatHost, present: OwnRowPresenter) {
        self.timeline = timeline
        self.host = host
        self.present = present
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: Self.layout())
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.transform = CGAffineTransform(scaleX: 1, y: -1)
        collectionView.keyboardDismissMode = .interactive
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.contentInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        collectionView.delegate = self
        collectionView.accessibilityIdentifier = "two.timeline"
        // The flipped scroll indicator would sit on the left: keep it right, under the bars.
        collectionView.showsVerticalScrollIndicator = true
        view.addSubview(collectionView)

        let cell = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let row = self.rows[id] else { return }
            cell.contentConfiguration = UIHostingConfiguration {
                OwnRowView(row: row, actions: self.actions)
                    .scaleEffect(x: 1, y: -1, anchor: .center)
            }
            .margins(.all, 0)
            .minSize(height: 0)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: id)
        }

        timeline.$items.combineLatest(timeline.$focusedEventID)
            .receive(on: RunLoop.main)
            .sink { [weak self] items, focused in self?.show(items, focused: focused) }
            .store(in: &watches)
        timeline.$scrollToNewest.dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scrollToNewest(animated: true) }
            .store(in: &watches)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Back on screen (another tab, a thread closed): the receipt may go out now.
        reportNewestVisible()
    }

    private static func layout() -> UICollectionViewLayout {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(64))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        return UICollectionViewCompositionalLayout(section: section)
    }

    private lazy var actions = OwnRowActions(
        openThread: { [weak self] root in
            guard let self, let host = self.host else { return }
            OwnTimeline.openThread(root, in: self.timeline, host: host)
        },
        openUser: { [weak self] userID in self?.host?.openUser(userID: userID) },
        openURL: { [weak self] url in self?.host?.openURL(url) },
        toggleReaction: { [weak self] key, message in self?.timeline.toggleReaction(key, on: message) },
        showMenu: present.showMenu,
        showReactionPicker: present.showReactionPicker,
        jumpTo: { [weak self] eventID in self?.timeline.focus(eventID: eventID) },
        loadReply: { [weak self] message in self?.timeline.loadReplyDetails(for: message) },
        openMedia: present.openMedia,
        retry: { [weak self] message in self?.timeline.retry(message) },
        inThread: timeline.threadRootEventID != nil,
        roomID: timeline.roomID,
        loader: host.map(OwnTimelineMedia.loader(for:)))

    // MARK: Updates

    private func show(_ items: [OwnTimelineItem], focused: String?) {
        let newRows = OwnTimelineLayout.rows(items, highlighted: focused, threadRootEventID: timeline.threadRootEventID).reversed()
        var byID: [String: OwnTimelineRow] = [:]
        byID.reserveCapacity(newRows.count)
        var ids: [String] = []
        ids.reserveCapacity(newRows.count)
        for row in newRows where byID[row.id] == nil {
            byID[row.id] = row
            ids.append(row.id)
        }
        let changed = ids.filter { id in rows[id].map { $0 != byID[id] } ?? false }
        let atNewest = isAtNewest
        // Not at the newest message: new ones arriving below must not move what the reader sees.
        let anchor = atNewest ? nil : visibleAnchor()
        rows = byID
        order = ids

        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(ids)
        snapshot.reconfigureItems(changed)
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            guard let self else { return }
            if let anchor { self.restore(anchor) }
            if let focused { self.scroll(toEvent: focused) }
            self.reportNewestVisible()
            self.loadOlderIfShort()
        }
        appliedOnce = true
    }

    /// The row at the top of the screen and its distance from the visible edge.
    private func visibleAnchor() -> (id: String, offset: CGFloat)? {
        let visible = collectionView.indexPathsForVisibleItems.sorted()
        guard let path = visible.first, path.item < order.count,
              let attributes = collectionView.layoutAttributesForItem(at: path) else { return nil }
        return (order[path.item], attributes.frame.minY - collectionView.contentOffset.y)
    }

    private func restore(_ anchor: (id: String, offset: CGFloat)) {
        guard let index = order.firstIndex(of: anchor.id) else { return }
        collectionView.layoutIfNeeded()
        guard let attributes = collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0)) else { return }
        let y = attributes.frame.minY - anchor.offset
        if abs(y - collectionView.contentOffset.y) > 0.5 {
            collectionView.contentOffset.y = y
        }
    }

    /// The newest message (row 0) is in view: the list's start, flipped.
    private var isAtNewest: Bool {
        collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 40
    }

    private func scrollToNewest(animated: Bool) {
        guard !order.isEmpty else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: animated)
    }

    private func scroll(toEvent eventID: String) {
        guard let index = order.firstIndex(where: { rows[$0]?.item.message?.eventID == eventID }) else { return }
        collectionView.scrollToItem(at: IndexPath(item: index, section: 0), at: .centeredVertically, animated: true)
    }

    // MARK: Older messages and receipts

    /// Near the top (the far end, flipped): the next older page.
    private func loadOlderIfNear() {
        let remaining = collectionView.contentSize.height - (collectionView.contentOffset.y + collectionView.bounds.height)
        if remaining < collectionView.bounds.height * 1.5 {
            Task { await timeline.loadOlder() }
        }
    }

    /// A short room fills no screen, so no scroll would ever ask for more.
    private func loadOlderIfShort() {
        guard timeline.isReady, !timeline.reachedStart,
              collectionView.contentSize.height < collectionView.bounds.height * 1.5 else { return }
        Task { await timeline.loadOlder() }
    }

    /// The newest sent message in view, for the read receipt.
    private func reportNewestVisible() {
        guard view.window != nil else { return }
        let bounds = collectionView.bounds
        let newest = collectionView.indexPathsForVisibleItems
            .filter { path in
                collectionView.layoutAttributesForItem(at: path).map { bounds.intersects($0.frame) } ?? false
            }
            .map(\.item).sorted()
            .lazy.compactMap { [order, rows] index -> String? in
                guard index < order.count, let message = rows[order[index]]?.item.message, message.sendState == .sent else { return nil }
                return message.eventID
            }
            .first
        if let newest { timeline.showed(newestEventID: newest) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard appliedOnce else { return }
        loadOlderIfNear()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { reportNewestVisible() }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { reportNewestVisible() }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { reportNewestVisible() }

    /// The status bar's tap would scroll to the list's start, which flipped is the newest message
    /// at the bottom: off, as nobody expects that.
    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool { false }
}
