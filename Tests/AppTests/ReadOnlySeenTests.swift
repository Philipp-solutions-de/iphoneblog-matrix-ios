import Combine
@testable import IBChatKit
import SwiftUI
import UIKit
import XCTest

/// Only what was on the screen is read, also when the list moves by itself (ios#597): the app's own table
/// and its visit. The room, its marks and its server are stand-ins. Posts 1 to 20 are read.
@MainActor
final class ReadOnlySeenTests: XCTestCase {
    private final class Store: TimelineViewModelType {
        /// The posts the table asked to read, in order.
        var reads: [Int] = []
        /// Called once, when the table has gone to a post and nobody has told the visit of its landing.
        var onArrival: (() -> Void)?
        /// The table waits for the word that it has landed until this is false again.
        var holdsLanding = false {
            didSet { if !holdsLanding { state.timelineState.focussedEvent?.appearance = .hasAppeared } }
        }
        private var shown = 1...1
        private var line: AnyCancellable?

        func followLine() { line = ChatVisits.shared.lineMoved.sink { [weak self] _ in self.map { $0.show($0.shown) } } }

        override func process(viewAction: TimelineViewAction) {
            switch viewAction {
            case .scrolledToFocussedItem:
                if !holdsLanding { state.timelineState.focussedEvent?.appearance = .hasAppeared }
                onArrival?()
                onArrival = nil
            case .hasSwitchedTimeline: state.timelineState.isSwitchingTimelines = false
            case .sendReadReceiptIfNeeded(let id): reads.append(id.eventID.flatMap { Int($0.dropFirst()) } ?? 0)
            default: break
            }
        }

        /// What stands in the list, with the "Neu" line where the visit has it. That line moves when the room
        /// goes to a first new post, and the changed list is what makes the table look again.
        func show(_ posts: ClosedRange<Int>, switching: Bool = false) {
            shown = posts
            let line = ChatVisits.shared.visits.first { $0.key.roomID == state.roomID }?.value.firstNew
            let rows: [RoomTimelineItemProtocol] = posts.flatMap { number -> [RoomTimelineItemProtocol] in
                let post = TextRoomTimelineItem(id: .event(uniqueID: .init("row-\(number)"), eventOrTransactionID: .eventID("$\(number)")),
                                                timestamp: Reads.date(number), isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                                sender: .init(id: "@anna:example.org"), content: .init(body: "Beitrag \(number)"))
                return line == "$\(number)" ? [ReadMarkerRoomTimelineItem(id: .virtual(uniqueID: .init("neu"))), post] : [post]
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

        let changes = Empty<Void, Never>(completeImmediately: false).eraseToAnyPublisher()
        func readUpTo(roomID: String, root: String?) -> Date? { Self.date(20) }
        func isUnread(roomID: String, root: String?, date: Date) -> Bool { date > Self.date(20) }
        func readEvent(roomID: String, root: String?) -> String? { "$20" }
        func refresh(roomID: String, root: String?) async { }
        func noteEventTime(_ eventID: String, _ date: Date) { }
        func sending(roomID: String, root: String?, upTo: Date) -> ChatReadUndo { { _ in } }
    }

    private let place = ChatNewsStore.Place(roomID: "!seen-\(UUID().uuidString):example.org", root: nil)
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
        let store = Store(initialViewState: TimelineViewState(timelineKind: .live, allowedGalleryItemTypes: nil, roomID: place.roomID,
                                                              timelineState: TimelineState(), ownUserID: "@me:example.org",
                                                              hideTimelineMedia: false, isViewSourceEnabled: false, areThreadsEnabled: true,
                                                              linkPreviewsEnabled: false, jumpToReadMarkerEnabled: false, hasPredecessor: false,
                                                              emojiProvider: NoEmoji(), mapTilerConfiguration: map,
                                                              bindings: .init(reactionsCollapsed: [:])))
        self.store = store
        store.followLine()
        ChatVisits.shared.open(place, start: .end)
        ChatVisits.shared.ways[place] = { store.state.timelineState.focussedEvent = .init(eventID: $0, appearance: .immediate) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: TimelineViewRepresentable().environmentObject(store.context))
        window.isHidden = false
        try await Task.sleep(for: .seconds(0.5))
        func find(_ view: UIView) -> UITableView? { view as? UITableView ?? view.subviews.lazy.compactMap(find).first }
        table = try XCTUnwrap(find(window))
        store.show(1...20, switching: true)
        try await until("the room's end is not read") { store.reads.last == 20 }
    }

    override func tearDown() async throws {
        window.isHidden = true
        ChatVisits.shared.close(place)
        ChatKitReadState.current = before.reads
        ChatKitAccount.host = before.host
        (window, store, table, before) = (nil, nil, nil, (nil, nil))
        try await super.tearDown()
    }

    /// More came than fits, the room goes to the first of them, and the rest comes before it has landed.
    func testMoreComeBeforeTheRoomHasLandedAtTheFirstNewPost() async throws {
        let store = try XCTUnwrap(store)
        let first = 20 + fitting + 2, all = first + 2 * fitting
        var hasArrived = false
        store.onArrival = {
            hasArrived = true
            store.show(1...all)
        }
        store.show(1...first)
        try await until("it does not go to the first new post") { hasArrived }
        try await staysAtTheFirstNewPost(of: all)
    }

    /// Something else takes the list to its end, also before it has landed.
    func testSomethingTakesTheListToItsEnd() async throws {
        let store = try XCTUnwrap(store)
        let all = 20 + 3 * fitting
        var hasMoved = false
        store.onArrival = {
            // After it was put there (settleStart takes two turns), before the visit looks (200 ms at rest).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
                table.contentOffset.y = -table.adjustedContentInset.top
                hasMoved = shown.contains(all)
            }
        }
        store.show(1...all)
        try await until("the list did not move to its end") { hasMoved }
        try await staysAtTheFirstNewPost(of: all)
    }

    /// The list is at its end when it hears of its landing: it goes back to the same post, and what is on
    /// screen there is read, although the "Neu" line stays where it is.
    func testBroughtBackItReadsWhatIsOnScreen() async throws {
        let store = try XCTUnwrap(store)
        let all = 20 + 3 * fitting
        var hasArrived = false
        store.holdsLanding = true
        store.onArrival = { hasArrived = true }
        store.show(1...all)
        try await until("it does not go to the first new post") { hasArrived }
        // The line has moved, and the table no longer puts the post in its place (holdStart, 150 ms).
        try await Task.sleep(for: .seconds(0.6))
        table.contentOffset.y = -table.adjustedContentInset.top
        XCTAssertTrue(shown.contains(all), "the list did not move: \(shown)")
        store.holdsLanding = false
        try await staysAtTheFirstNewPost(of: all)
    }

    // MARK: -

    /// More posts than the screen shows.
    private var fitting: Int { Int(table.bounds.height / 30) }

    private var shown: [Int] {
        table.layoutIfNeeded()
        return table.visibleCells.compactMap { ($0 as? TimelineItemCell)?.item?.identifier.eventID.flatMap { Int($0.dropFirst()) } }.sorted()
    }

    private func staysAtTheFirstNewPost(of all: Int) async throws {
        try await Task.sleep(for: .seconds(2.5))
        XCTAssertLessThanOrEqual(store.reads.max() ?? 0, 20 + fitting, "posts nobody saw are read: \(store.reads) of \(all)")
        XCTAssertGreaterThan(store.reads.max() ?? 0, 20, "the first new posts are on screen and not read: \(store.reads)")
        XCTAssertTrue(shown.contains(21), "it is not at the first new post: \(shown)")
        XCTAssertFalse(shown.contains(all), "it is at its end: \(shown)")
    }

    private func until(_ failure: String, _ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition(), "\(failure): read \(store.reads), shown \(shown), rule \(String(describing: ChatVisits.shared.visits[place]?.rule))")
    }
}
