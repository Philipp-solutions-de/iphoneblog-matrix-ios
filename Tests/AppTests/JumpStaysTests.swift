@testable import IBChatKit
import SwiftUI
import UIKit
import XCTest

/// After a jump the message stays where the reader found it, also when the timeline built around it
/// comes only then, or is emptied and filled again (ios#555). The real table in its SwiftUI wrapper,
/// with a state the test sets as the view model would.
@MainActor
final class JumpStaysTests: XCTestCase {
    private final class Store: TimelineViewModelType {
        override func process(viewAction: TimelineViewAction) {
            switch viewAction {
            case .scrolledToFocussedItem: state.timelineState.focussedEvent?.appearance = .hasAppeared
            case .hasSwitchedTimeline: state.timelineState.isSwitchingTimelines = false
            default: break
            }
        }

        /// One update of the timeline, as the view model passes it on: oldest first. Every timeline
        /// names its rows anew.
        func show(_ messages: [Int], in timeline: String, switching: Bool = false, loading: Bool = false) {
            var rows: [RoomTimelineItemProtocol] = messages.map { number in
                TextRoomTimelineItem(id: .event(uniqueID: .init("\(timeline)-\(number)"), eventOrTransactionID: .eventID("$\(number)")),
                                     timestamp: Date(timeIntervalSince1970: 1_800_000_000 + Double(number)), isOutgoing: false,
                                     isEditable: false, canBeRepliedTo: true, sender: .init(id: "@anna:example.org"),
                                     content: .init(body: String(repeating: "Nachricht \(number) ", count: 1 + number % 7 * 4)))
            }
            if loading { rows.insert(PaginationIndicatorRoomTimelineItem(position: .start), at: 0) }
            if switching { state.timelineState.isSwitchingTimelines = true }
            state.timelineState.itemsDictionary = .init(uniqueKeysWithValues: rows.map { ($0.id.uniqueID, .init(item: $0, groupStyle: .single)) })
        }
    }

    private struct NoEmoji: EmojiProviderProtocol {
        func categories(searchString: String?) async -> [EmojiCategory] { [] }
        func frequentlyUsedSystemEmojis() -> [String] { [] }
        func markEmojiAsFrequentlyUsed(_ emoji: String) { }
    }

    private var window: UIWindow!
    private var store: Store!
    private var table: UITableView!

    override func setUp() async throws {
        try await super.setUp()
        let map = MapTilerConfiguration(baseURL: try XCTUnwrap(URL(string: "https://example.org")), apiKey: nil, lightStyleID: "", darkStyleID: "")
        store = Store(initialViewState: TimelineViewState(timelineKind: .live, allowedGalleryItemTypes: nil, roomID: "!jump:example.org",
                                                          timelineState: TimelineState(), ownUserID: "@me:example.org",
                                                          hideTimelineMedia: false, isViewSourceEnabled: false, areThreadsEnabled: true,
                                                          linkPreviewsEnabled: false, jumpToReadMarkerEnabled: false, hasPredecessor: false,
                                                          emojiProvider: NoEmoji(), mapTilerConfiguration: map,
                                                          bindings: .init(reactionsCollapsed: [:])))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: TimelineViewRepresentable().environmentObject(store.context))
        window.isHidden = false
        func find(_ view: UIView) -> UITableView? { view as? UITableView ?? view.subviews.lazy.compactMap(find).first }
        try await until("the table") { find(window) != nil }
        table = try XCTUnwrap(find(window))
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        store = nil
        table = nil
        try await super.tearDown()
    }

    private func wait(_ seconds: Double = 0.5) async throws { try await Task.sleep(for: .seconds(seconds)) }

    /// The middle of a message on screen; nil when it is not on screen.
    private func middle(of number: Int) -> CGFloat? {
        table.layoutIfNeeded()
        let cell = table.visibleCells.first { ($0 as? TimelineItemCell)?.item?.identifier.eventID == "$\(number)" }
        return cell.map { $0.convert($0.bounds, to: window).midY }.flatMap { window.bounds.contains(CGPoint(x: 1, y: $0)) ? $0 : nil }
    }

    private func shown() -> [String] {
        table.visibleCells.compactMap { ($0 as? TimelineItemCell)?.item?.identifier.eventID }
    }

    /// Waits for what has to come, 60 s at most: the first jump of a run is slow on a busy Mac, 10 s were not
    /// enough twice in two days (ios#694). Never there after that, the test is red. What must not happen gets a fixed wait.
    private func until(_ what: String, line: UInt = #line, _ isThere: () -> Bool) async throws {
        let clock = ContinuousClock(), start = clock.now
        var came = isThere()
        while !came, clock.now - start < .seconds(60) {
            try await wait(0.05)
            came = isThere()
        }
        XCTContext.runActivity(named: "Waited \(clock.now - start): \(what)") { _ in }
        XCTAssertTrue(came, "after 60 s still not: \(what)", line: line)
    }

    /// The jump has landed, and its message stands still on screen.
    private func landed(line: UInt = #line) async throws {
        var last: CGFloat?
        try await until("the jump has landed", line: line) {
            let place = store.state.timelineState.focussedEvent?.appearance == .hasAppeared ? middle(of: 112) : nil
            defer { last = place }
            return place != nil && place == last
        }
    }

    /// The table has taken the update: that many rows, the loading row among them.
    private func arrived(_ rows: Int, line: UInt = #line) async throws {
        try await until("\(rows) rows in the table", line: line) {
            table.numberOfSections > 1 && table.numberOfRows(inSection: 1) == rows && !store.state.timelineState.isSwitchingTimelines
        }
    }

    /// The room shows a timeline built around message 112, and stands at it.
    private func jump() async throws -> CGFloat {
        store.state.timelineState.isLive = false
        store.state.timelineState.focussedEvent = .init(eventID: "$112", appearance: .immediate)
        store.show(Array(100..<124), in: "around", switching: true)
        try await landed()
        XCTAssertEqual(store.state.timelineState.focussedEvent?.appearance, .hasAppeared)
        return try XCTUnwrap(middle(of: 112), "the jump did not reach its message")
    }

    /// Emptied but for its loading row, and filled again a moment later.
    private func refill(with messages: [Int]) async throws {
        store.show([], in: "around", loading: true)
        try await arrived(1)
        try await wait(0.4)
        XCTAssertNil(middle(of: 112))
        store.show(messages, in: "again")
    }

    func testTheMessageIsBackWhenItsTimelineIsFilledAgain() async throws {
        let place = try await jump()
        try await refill(with: Array(90..<140))
        try await arrived(50)
        try await wait()
        XCTAssertEqual(try XCTUnwrap(middle(of: 112), "the message is gone from the screen"), place, accuracy: 2)
    }

    /// However long the reader has been looking at it.
    func testItIsBackAlsoLongAfterTheJump() async throws {
        let place = try await jump()
        try await wait(2.5)
        try await refill(with: Array(90..<140))
        try await arrived(50)
        try await wait()
        XCTAssertEqual(try XCTUnwrap(middle(of: 112), "the message is gone from the screen"), place, accuracy: 2)
    }

    /// A message from a notification reaches the open room while the timeline around it still loads:
    /// the jump lands on it there, and the timeline that comes then takes the room's place.
    func testTheMessageStaysWhenItsTimelineComesAfterTheLanding() async throws {
        store.show(Array(90..<113), in: "live")
        try await arrived(23)
        try await wait()
        store.state.timelineState.isLive = false
        store.state.timelineState.focussedEvent = .init(eventID: "$112", appearance: .immediate)
        try await landed()
        XCTAssertNotNil(middle(of: 112), "the jump did not reach its message")
        store.show(Array(100..<124), in: "around", switching: true)
        try await arrived(24)
        try await wait()
        let place = try XCTUnwrap(middle(of: 112), "the message is gone with the room's own timeline")
        try await refill(with: Array(90..<140))
        try await arrived(50)
        try await wait()
        XCTAssertEqual(try XCTUnwrap(middle(of: 112), "the message is gone from the screen"), place, accuracy: 2)
    }

    /// The first new message a room opened on goes back to its place too: at the top, not in the middle.
    func testTheFirstNewMessageGoesBackToTheTop() async throws {
        _ = ChatReadStart.shared.start("$112")
        let place = try await jump()
        XCTAssertLessThan(place, window.bounds.midY - 50, "it does not stand at the top")
        try await wait(2)
        try await refill(with: Array(90..<140))
        try await arrived(50)
        try await wait()
        XCTAssertEqual(try XCTUnwrap(middle(of: 112), "the message is gone from the screen"), place, accuracy: 2)
    }

    /// The same, and the table hears in one update that the room's own timeline is gone and what comes instead.
    func testTheMessageStaysWhenItsTimelineComesInOneUpdate() async throws {
        store.show(Array(90..<113), in: "live")
        try await arrived(23)
        try await wait()
        store.state.timelineState.focussedEvent = .init(eventID: "$112", appearance: .immediate)
        try await landed()
        XCTAssertNotNil(middle(of: 112), "the jump did not reach its message")
        store.state.timelineState.isLive = false
        store.show(Array(100..<124), in: "around", switching: true)
        try await arrived(24)
        try await wait()
        XCTAssertNotNil(middle(of: 112), "the message is gone with the room's own timeline")
        try await refill(with: Array(90..<140))
        try await arrived(50)
        try await wait()
        XCTAssertNotNil(middle(of: 112), "the message is gone from the screen")
    }

    /// The loading row at the old end stays through it all: the table held on to that row, and the
    /// list ended at the older messages.
    func testTheListDoesNotFollowItsLoadingRow() async throws {
        let place = try await jump()
        try await wait(2)
        store.show([], in: "around", loading: true)
        try await arrived(1)
        try await wait(0.4)
        store.show(Array(90..<140), in: "again", loading: true)
        try await arrived(51)
        try await wait()
        XCTAssertEqual(try XCTUnwrap(middle(of: 112), "the message is gone from the screen: \(shown())"), place, accuracy: 2)
    }

    /// The timeline that takes the room's place can begin with nothing but its loading row.
    func testTheMessageStaysWhenItsTimelineComesInParts() async throws {
        store.show(Array(90..<113), in: "live")
        try await arrived(23)
        try await wait()
        store.state.timelineState.isLive = false
        store.state.timelineState.focussedEvent = .init(eventID: "$112", appearance: .immediate)
        try await landed()
        store.show([], in: "around", switching: true, loading: true)
        try await arrived(1)
        try await wait(0.3)
        store.show(Array(100..<140), in: "around")
        try await arrived(40)
        try await wait()
        XCTAssertEqual(try XCTUnwrap(middle(of: 112), "the message is gone from the screen"), window.bounds.midY, accuracy: 60)
    }

    /// It lit up when the jump arrived; coming back is no second jump.
    func testItLightsUpOnlyOnce() async throws {
        _ = try await jump()
        let light = ChatJumpLight.shared.landing
        XCTAssertEqual(light?.eventID, "$112")
        try await refill(with: Array(90..<140))
        try await arrived(50)
        try await wait()
        XCTAssertEqual(ChatJumpLight.shared.landing, light)
    }

    /// Without the message there is nowhere to go, also not when it comes later.
    func testWithoutTheMessageTheListStays() async throws {
        _ = try await jump()
        try await refill(with: Array(113..<160))
        try await arrived(47)
        try await wait()
        let before = table.contentOffset.y
        store.show(Array(90..<160), in: "again")
        try await arrived(70)
        try await wait()
        XCTAssertNil(middle(of: 112), "the list jumped")
        XCTAssertEqual(table.contentOffset.y, before, accuracy: 2)
    }

    /// Where the reader went counts, not where the jump had brought them.
    func testAReaderWhoScrolledIsNotTakenBack() async throws {
        _ = try await jump()
        let delegate = try XCTUnwrap(table.delegate)
        delegate.scrollViewWillBeginDragging?(table)
        table.contentOffset.y += 300
        delegate.scrollViewDidEndDragging?(table, willDecelerate: false)
        try await wait()
        try await refill(with: Array(90..<140))
        let before = table.contentOffset.y
        try await arrived(50)
        try await wait()
        XCTAssertNil(middle(of: 112), "the list went back to the message")
        XCTAssertEqual(table.contentOffset.y, before, accuracy: 2)
    }
}
