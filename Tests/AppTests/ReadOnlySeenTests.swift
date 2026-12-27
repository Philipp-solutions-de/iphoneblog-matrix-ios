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
        /// The posts with more than one line, by their number of lines.
        private var lines: [Int: Int] = [:]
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
                                                sender: .init(id: "@anna:example.org"), content: .init(body: text(number)))
                return line == "$\(number)" ? [ReadMarkerRoomTimelineItem(id: .virtual(uniqueID: .init("neu"))), post] : [post]
            }
            if switching { state.timelineState.isSwitchingTimelines = true }
            state.timelineState.itemsDictionary = .init(uniqueKeysWithValues: rows.map { row in
                // A row that is there already changes in place, as in the app (TimelineViewModel.updateViewState):
                // its cell on screen goes on showing that object.
                guard let old = state.timelineState.itemsDictionary[row.id.uniqueID] else { return (row.id.uniqueID, .init(item: row, groupStyle: .single)) }
                old.type = .init(item: row)
                return (row.id.uniqueID, old)
            })
        }

        private func text(_ number: Int) -> String {
            "Beitrag \(number)" + (1..<(lines[number] ?? 1)).map { "\nZeile \($0)" }.joined()
        }

        /// A post's row grows in place, as with a loaded link preview.
        func grow(_ number: Int, to count: Int) {
            lines[number] = count
            guard let row = state.timelineState.itemsDictionary[.init("row-\(number)")], case .text(let old) = row.type else { return XCTFail("no post \(number)") }
            row.type = .text(TextRoomTimelineItem(id: old.id, timestamp: old.timestamp, isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                                  sender: old.sender, content: .init(body: text(number))))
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
        // The first list of a run takes longer on a busy Mac: 5 s more at most.
        for _ in 0..<100 where find(window) == nil { try await Task.sleep(for: .milliseconds(50)) }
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

    /// The room has gone to its first new post, and before anybody has looked, a row there grows (a link
    /// preview). The top post stays, so the lower ones leave the screen: nobody saw them, they stay new.
    func testPostsThatAGrowingRowPushesOffTheScreenStayNew() async throws {
        let store = try XCTUnwrap(store)
        let all = 20 + 3 * fitting
        var before: [Int] = [], reads: [Int] = [], old: CGFloat = 0
        store.onArrival = {
            // After it was put there (settleStart takes two turns), before the visit looks (200 ms at rest).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
                (before, reads, old) = (shown, store.reads, height(of: 22) ?? 0)
                store.grow(22, to: fitting * 3 / 4) // about half a screen, on every device
            }
        }
        store.show(1...all)
        try await until("the row did not grow") { !before.isEmpty }
        try await Task.sleep(for: .seconds(2.5))
        let after = shown
        XCTAssertEqual(reads.max(), 20, "read before the row grew, so this shows nothing: \(reads)")
        XCTAssertTrue(after.contains(21), "it is not at the first new post: \(before) -> \(after)")
        XCTAssertGreaterThan(try XCTUnwrap(height(of: 22), "post 22 is gone"), old + table.bounds.height / 3, "the row did not grow, so this shows nothing")
        XCTAssertLessThan(try XCTUnwrap(after.last), try XCTUnwrap(before.last) - 3, "nothing was pushed off, so this shows nothing: \(before) -> \(after)")
        XCTAssertLessThanOrEqual(try XCTUnwrap(store.reads.max()), try XCTUnwrap(after.last), "posts nobody saw are read")
        XCTAssertGreaterThan(try XCTUnwrap(store.reads.max()), 20, "what is on screen is not read: \(store.reads)")
    }

    // MARK: -

    /// More posts than the screen shows.
    private var fitting: Int { Int(table.bounds.height / 30) }

    private var shown: [Int] {
        table.layoutIfNeeded()
        return table.visibleCells.compactMap { ($0 as? TimelineItemCell)?.item?.identifier.eventID.flatMap { Int($0.dropFirst()) } }.sorted()
    }

    private func height(of number: Int) -> CGFloat? {
        table.visibleCells.first { ($0 as? TimelineItemCell)?.item?.identifier.eventID == "$\(number)" }?.bounds.height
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
