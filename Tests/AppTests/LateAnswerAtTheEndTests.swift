import Combine
@testable import IBChatKit
import SwiftUI
import UIKit
import XCTest

/// Three things that move a room's list or say what is read, one right after the other: the late answer
/// that takes an untouched list to the first new post (ios#587), the list held there while more comes in
/// (ios#597), and the live timeline that takes over at the end of one around a post (ios#569). The app's own
/// table and its visit; the room, its marks and its server are stand-ins. Posts 1 to 20 are read.
@MainActor
final class LateAnswerAtTheEndTests: XCTestCase {
    private final class Store: TimelineViewModelType {
        /// The posts the table asked to read, in order.
        var reads: [Int] = []
        /// How often the table asked for the live timeline.
        var liveAsks = 0
        /// All there is in the room.
        var newest = 20
        /// Called once, when the table has gone to a post, before the visit hears of it.
        var onArrival: (() -> Void)?
        private var timelines = 0
        /// The next timeline is on its way: the "Neu" line waits for its posts.
        private var isSwitching = false
        private var shown = 1...1
        private var line: AnyCancellable?

        func followLine() { line = ChatVisits.shared.lineMoved.sink { [weak self] _ in self.map { if !$0.isSwitching { $0.show($0.shown) } } } }

        override func process(viewAction: TimelineViewAction) {
            switch viewAction {
            case .scrolledToFocussedItem:
                state.timelineState.focussedEvent?.appearance = .hasAppeared
                onArrival?()
                onArrival = nil
            case .hasSwitchedTimeline:
                Task {
                    state.timelineState.isSwitchingTimelines = false
                    state.timelineState.takesOverByItself = false
                }
            case .sendReadReceiptIfNeeded(let id): reads.append(id.eventID.flatMap { Int($0.dropFirst()) } ?? 0)
            case .focusLive:
                liveAsks += 1
                state.timelineState.takesOverByItself = true
                goLive()
            default: break
            }
        }

        /// The live timeline: its posts have to come first.
        func goLive() {
            swap(isLive: true) { [self] in
                show(1...newest, switching: true)
                state.timelineState.paginationState = .init(backward: .endReached, forward: .endReached)
            }
            state.timelineState.focussedEvent = nil
        }

        /// A timeline around a post, not loaded to its end yet.
        func goAround(_ post: Int, _ posts: ClosedRange<Int>) {
            swap(isLive: false) { [self] in
                show(posts, switching: true)
                state.timelineState.paginationState = .init(backward: .endReached, forward: .paginating)
                state.timelineState.focussedEvent = .init(eventID: "$\(post)", appearance: .immediate)
            }
        }

        /// In the order of `TimelineController`: that it loads, which one it is, and later its posts.
        private func swap(isLive: Bool, posts: @escaping @MainActor () -> Void) {
            isSwitching = true
            state.timelineState.paginationState = .init(backward: .paginating, forward: .paginating)
            state.timelineState.isLive = isLive
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                isSwitching = false
                timelines += 1
                posts()
            }
        }

        /// The rest of it, and nothing newer is left.
        func reachesEnd() {
            show(shown.lowerBound...newest)
            state.timelineState.paginationState = .init(backward: .endReached, forward: .endReached)
        }

        /// What stands in the list, with the "Neu" line where the visit has it.
        func show(_ posts: ClosedRange<Int>, switching: Bool = false) {
            shown = posts
            let line = ChatVisits.shared.visits.first { $0.key.roomID == state.roomID }?.value.firstNew
            let rows: [RoomTimelineItemProtocol] = posts.flatMap { number -> [RoomTimelineItemProtocol] in
                let post = TextRoomTimelineItem(id: .event(uniqueID: .init("\(timelines)-row-\(number)"), eventOrTransactionID: .eventID("$\(number)")),
                                                timestamp: Reads.date(number), isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                                sender: .init(id: "@anna:example.org"), content: .init(body: "Beitrag \(number)"))
                return line == "$\(number)" ? [ReadMarkerRoomTimelineItem(id: .virtual(uniqueID: .init("\(timelines)-neu"))), post] : [post]
            }
            if switching { state.timelineState.isSwitchingTimelines = true }
            state.timelineState.itemsDictionary = .init(uniqueKeysWithValues: rows.map { ($0.id.uniqueID, .init(item: $0, groupStyle: .single)) })
        }
    }

    private struct NoEmoji: EmojiProviderProtocol {
        func categories(searchString: String?) async -> [EmojiCategory] { [] }
        func frequentlyUsedSystemEmojis() -> [String] { [] }
        func markEmojiAsFrequentlyUsed(_ emoji: String) { }
    }

    private final class Reads: ChatReadStateProviding {
        nonisolated static func date(_ number: Int) -> Date { Date(timeIntervalSince1970: 1_790_000_000 + TimeInterval(number) * 60) }

        /// The newest post that is read.
        var readTo = 20
        let changes = Empty<Void, Never>(completeImmediately: false).eraseToAnyPublisher()
        func readUpTo(roomID: String, root: String?) -> Date? { Self.date(readTo) }
        func isUnread(roomID: String, root: String?, date: Date) -> Bool { date > Self.date(readTo) }
        func readEvent(roomID: String, root: String?) -> String? { "$\(readTo)" }
        func refresh(roomID: String, root: String?) async { }
        func noteEventTime(_ eventID: String, _ date: Date) { }
        func sending(roomID: String, root: String?, upTo: Date) -> ChatReadUndo { { _ in } }
    }

    private let place = ChatNewsStore.Place(roomID: "!end-\(UUID().uuidString):example.org", root: nil)
    private let state = Reads()
    private var before: (reads: ChatReadStateProviding?, host: ChatKitHost?)
    private var window: UIWindow!
    private var store: Store!
    private var table: UITableView!

    override func setUp() async throws {
        try await super.setUp()
        before = (ChatKitReadState.current, ChatKitAccount.host)
        ChatKitReadState.current = state
        ChatKitAccount.host = nil // else the app says which room is on screen
        let map = MapTilerConfiguration(baseURL: try XCTUnwrap(URL(string: "https://example.org")), apiKey: nil, lightStyleID: "", darkStyleID: "")
        store = Store(initialViewState: TimelineViewState(timelineKind: .live, allowedGalleryItemTypes: nil, roomID: place.roomID,
                                                          timelineState: TimelineState(), ownUserID: "@me:example.org",
                                                          hideTimelineMedia: false, isViewSourceEnabled: false, areThreadsEnabled: true,
                                                          linkPreviewsEnabled: false, jumpToReadMarkerEnabled: false, hasPredecessor: false,
                                                          emojiProvider: NoEmoji(), mapTilerConfiguration: map,
                                                          bindings: .init(reactionsCollapsed: [:])))
        store.followLine()
        // The room opens at its end: nobody said in time where its new posts begin (C23).
        ChatVisits.shared.open(place, start: .notFound)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: TimelineViewRepresentable().environmentObject(store.context))
        window.isHidden = false
        try await Task.sleep(for: .seconds(0.5))
        func find(_ view: UIView) -> UITableView? { view as? UITableView ?? view.subviews.lazy.compactMap(find).first }
        // The first list of a run takes longer on a busy Mac: 5 s more at most.
        for _ in 0..<100 where find(window) == nil { try await Task.sleep(for: .milliseconds(50)) }
        table = try XCTUnwrap(find(window))
    }

    override func tearDown() async throws {
        window.isHidden = true
        ChatVisits.shared.close(place)
        ChatKitReadState.current = before.reads
        ChatKitAccount.host = before.host
        (window, store, table, before) = (nil, nil, nil, (nil, nil))
        try await super.tearDown()
    }

    /// The late answer names a post far back. Its timeline comes, and before the list has landed also all the
    /// rest, up to the end: the list stays at the first new post, and the live timeline waits for the reader.
    /// Once they are at the end it takes over, and all is read.
    func testTheEndComesWhileTheListIsHeldAtTheLateAnswer() async throws {
        let store = try XCTUnwrap(store)
        try await opens(with: 20 + 4 * fitting)
        XCTAssertEqual(store.reads, [], "without its place the room's end is no reading")
        let first = 21 + fitting
        ChatVisits.shared.ways[place] = { _ in store.goAround(21, 5...first) }
        var hasArrived = false
        store.onArrival = {
            hasArrived = true
            store.reachesEnd()
        }
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$21", from: [.fallback]))
        try await until("it does not go to the late answer's post") { hasArrived }
        try await Task.sleep(for: .seconds(2.5))
        XCTAssertTrue(shown.contains(21), "it is not at the first new post: \(shown)")
        XCTAssertEqual(store.liveAsks, 0, "the live timeline took the list to its end")
        XCTAssertGreaterThan(store.reads.max() ?? 0, 20, "the first new posts are on screen and not read")
        XCTAssertLessThanOrEqual(store.reads.max() ?? 0, 20 + fitting, "posts nobody saw are read: \(store.reads)")

        store.newest += 1 // the timeline around the post does not get this one
        try await scrollToTheEnd()
        try await until("at the end the live timeline does not take over") { store.liveAsks == 1 }
        try await until("what the reader went to is not read") { store.reads.max() == store.newest }
        XCTAssertTrue(shown.contains(store.newest), "it is not at its end: \(shown)")
        XCTAssertEqual(store.liveAsks, 1)
    }

    /// The first new post is so near the end that the live timeline takes over at once, before the visit has
    /// looked, and opens at its end, a little further down. What that hides must not count as read without
    /// having been seen, and nothing stays stuck.
    func testTheLateAnswerNearTheEndGoesLiveAtOnce() async throws {
        let store = try XCTUnwrap(store)
        try await opens(with: 20 + 4 * fitting)
        // Further and further down, until the list stands a little above its end with the post in its place.
        let height = try XCTUnwrap(table.visibleCells.first { ($0 as? TimelineItemCell)?.item?.identifier.eventID != nil }).bounds.height
        var first = store.newest - Int(table.bounds.height / height)
        var toTheEnd: CGFloat = .infinity
        for _ in 0..<8 {
            state.readTo = first - 1
            store.reads = []
            ChatVisits.shared.ways[place] = { _ in store.goAround(first, 5...store.newest) }
            var hasArrived = false
            store.onArrival = { [self] in
                hasArrived = true
                toTheEnd = table.contentOffset.y + table.adjustedContentInset.top
                if toTheEnd <= 80 { store.reachesEnd() }
            }
            guard ChatVisits.shared.goesLate(place, to: "$\(first)", from: [.fallback]) else { return XCTFail("the list counts as moved") }
            try await until("it does not go to the late answer's post") { hasArrived }
            guard hasArrived, toTheEnd > 80 else { break }
            first += 1
            try await opens(with: store.newest)
            // The room as if opened again: the live timeline that came back counts as the reader's doing.
            ChatVisits.shared.open(place, start: .notFound)
        }
        XCTAssertTrue((1...80).contains(toTheEnd), "not the case this is about: \(toTheEnd) points to the end")
        try await until("the live timeline does not take over") { store.state.timelineState.isLive }
        try await Task.sleep(for: .seconds(3))
        XCTAssertTrue(shown.contains(store.newest), "the live timeline is not at its end: \(shown)")
        let rule = try XCTUnwrap(ChatVisits.shared.visits[place]?.rule)
        XCTAssertNil(rule.target, "the list still waits for its landing: nothing is read")
        XCTAssertTrue(shown.contains(first) || store.reads.isEmpty, "read without the first new post on screen: \(shown), \(store.reads)")
    }

    /// The reader went to a post by themselves, then to the end, where the live timeline took over. An answer
    /// that comes after that moves nothing.
    func testAfterTheReadersWayToTheEndTheLateAnswerMovesNothing() async throws {
        let store = try XCTUnwrap(store)
        try await opens(with: 20 + 4 * fitting)
        ChatVisits.shared.goes(place, to: "$3", as: .search)
        store.goAround(3, 1...(3 + fitting))
        try await until("it does not go to the reader's post") { store.state.timelineState.focussedEvent?.appearance == .hasAppeared }
        // Longer than a jump holds its message.
        try await Task.sleep(for: .seconds(2))
        store.reachesEnd()
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(store.liveAsks, 0)
        try await scrollToTheEnd()
        try await until("at the end the live timeline does not take over") { store.state.timelineState.isLive }
        var went: [String] = []
        ChatVisits.shared.ways[place] = { went.append($0) }
        XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$21", from: [.fallback]))
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(went, [])
        XCTAssertTrue(shown.contains(store.newest), "it is not at its end: \(shown)")
    }

    /// The late answer's move cannot load (the network, or the post is gone; C23 refuses it): the room gives
    /// the post up at once, stays at its end and reads nothing, "Zum ersten Neuen" is back, nothing says it
    /// failed (the reader asked for nothing), and the room does not try again by itself (ios#587).
    func testAMoveByItselfThatFailsGivesUpQuietlyAndOnce() async throws {
        let store = try XCTUnwrap(store)
        try await opens(with: 20 + 4 * fitting)
        var went: [String] = []
        ChatVisits.shared.ways[place] = { went.append($0) }
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$21", from: [.fallback]))
        XCTAssertEqual(went, ["$21"])
        XCTAssertFalse(ChatVisits.shared.failedToGo(roomID: place.roomID, to: "$21"), "a move nobody asked for says it failed")
        let rule = try XCTUnwrap(ChatVisits.shared.visits[place]?.rule)
        XCTAssertNil(rule.target, "the room still waits for the post")
        XCTAssertEqual(rule.arrival, .fallback, "\"Zum ersten Neuen\" is not back")
        XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$21", from: [.fallback]), "it went again by itself")
        XCTAssertEqual(went, ["$21"])
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(shown.contains(store.newest), "it is not at its end: \(shown)")
        XCTAssertEqual(store.reads, [], "without its place the room's end is no reading")
    }

    /// The reader tapped "Zum ersten Neuen" (or a link) and the move cannot load: it says so, and the button
    /// is back at once, not after the patience runs out.
    func testATappedMoveThatFailsSaysSoAndTheButtonIsBack() async throws {
        try await opens(with: 20 + 4 * fitting)
        ChatVisits.shared.ways[place] = { _ in }
        ChatVisits.shared.goes(place, to: "$21", as: .readPosition)
        XCTAssertTrue(ChatVisits.shared.failedToGo(roomID: place.roomID, to: "$21"), "the reader's move fails without a word")
        let rule = try XCTUnwrap(ChatVisits.shared.visits[place]?.rule)
        XCTAssertNil(rule.target)
        XCTAssertEqual(rule.arrival, .fallback, "\"Zum ersten Neuen\" is not back")
        // A failure for another post, or another room, changes nothing.
        ChatVisits.shared.goes(place, to: "$22", as: .readPosition)
        ChatVisits.shared.failedToGo(roomID: place.roomID, to: "$21")
        ChatVisits.shared.failedToGo(roomID: "!other:example.org", to: "$22")
        XCTAssertEqual(ChatVisits.shared.visits[place]?.rule.target, "$22")
    }

    // MARK: -

    /// More posts than the screen shows.
    private var fitting: Int { Int(table.bounds.height / 30) }

    private var shown: [Int] {
        table.layoutIfNeeded()
        let space = table.bounds.inset(by: table.adjustedContentInset)
        return table.visibleCells.filter { space.contains(CGPoint(x: space.midX, y: $0.frame.midY)) }
            .compactMap { ($0 as? TimelineItemCell)?.item?.identifier.eventID.flatMap { Int($0.dropFirst()) } }.sorted()
    }

    private func opens(with posts: Int) async throws {
        store.newest = posts
        store.goLive()
        try await until("the room does not open at its end") { shown.contains(posts) }
        try await Task.sleep(for: .seconds(1))
    }

    /// A finger moves the list to its end and is lifted there.
    private func scrollToTheEnd() async throws {
        let delegate = try XCTUnwrap(table.delegate)
        delegate.scrollViewWillBeginDragging?(table)
        table.contentOffset.y = -table.adjustedContentInset.top
        table.layoutIfNeeded()
        delegate.scrollViewDidEndDragging?(table, willDecelerate: false)
    }

    private func until(_ failure: String, _ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition(), "\(failure): live \(store.liveAsks), read \(store.reads), shown \(shown), rule \(String(describing: ChatVisits.shared.visits[place]?.rule))")
    }
}
