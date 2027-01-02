import Combine
@testable import IBChatKit
import SwiftUI
import UIKit
import XCTest

/// A timeline whose messages do not fill the screen asks for older ones until they do. The real
/// table in its SwiftUI wrapper, with a state the test sets as the view model would.
@MainActor
final class PageAskTests: XCTestCase {
    /// Counts what the table asks for, and answers as `server` says. Requests go out as in
    /// `TimelineViewModel`, through `ChatPageRequest`.
    private final class Store: TimelineViewModelType {
        /// What a request does to the timeline, and whether it succeeds.
        typealias Server = @MainActor (Store) async -> Bool

        var asks = 0
        var requests = 0
        var forwardRequests = 0
        var server: Server?
        var forwardServer: Server?
        /// How often the table asked for the live timeline.
        var liveAsks = 0
        let backwards = ChatPageRequest()
        let forwards = ChatPageRequest()

        override func process(viewAction: TimelineViewAction) {
            switch viewAction {
            case .paginateBackwards:
                asks += 1
                guard let server else { return }
                backwards.ask { [weak self] in
                    guard let self else { return true }
                    requests += 1
                    return await server(self)
                } lookAgain: { [weak self] in self?.lookAgain() }
            case .paginateForwards:
                guard let forwardServer else { return }
                forwards.ask { [weak self] in
                    guard let self else { return true }
                    forwardRequests += 1
                    return await forwardServer(self)
                } lookAgain: { [weak self] in self?.lookAgain() }
            case .focusLive:
                liveAsks += 1
                state.timelineState.isLive = true
            default:
                break
            }
        }

        private func lookAgain() { state.timelineState.pageChecks += 1 }

        /// What the view model does with one update of the timeline: the rows first, then the state.
        func show(_ backward: PaginationState, forward: PaginationState = .endReached) {
            state.timelineState.itemsDictionary = [:]
            if backward == .paginating {
                let row = PaginationIndicatorRoomTimelineItem(position: .start)
                state.timelineState.itemsDictionary[row.id.uniqueID] = .init(item: row, groupStyle: .single)
            }
            state.timelineState.paginationState = .init(backward: backward, forward: forward)
        }

        /// A timeline around a message, several screens long; the state follows on its own.
        func showLong(forward: PaginationState) {
            state.timelineState.isLive = false
            state.timelineState.itemsDictionary = [:]
            for n in 0..<150 {
                let row = SeparatorRoomTimelineItem(id: .virtual(uniqueID: .init("row \(n)")), timestamp: Date(timeIntervalSince1970: Double(n) * 86400))
                state.timelineState.itemsDictionary[row.id.uniqueID] = .init(item: row, groupStyle: .single)
            }
            state.timelineState.paginationState = .init(backward: .endReached, forward: forward)
        }
    }

    private struct NoEmoji: EmojiProviderProtocol {
        func categories(searchString: String?) async -> [EmojiCategory] { [] }
        func frequentlyUsedSystemEmojis() -> [String] { [] }
        func markEmojiAsFrequentlyUsed(_ emoji: String) { }
    }

    private var window: UIWindow!
    private var store: Store!

    override func setUp() async throws {
        try await super.setUp()
        try await open(.live)
    }

    private func open(_ kind: TimelineKind) async throws {
        let map = MapTilerConfiguration(baseURL: try XCTUnwrap(URL(string: "https://example.org")), apiKey: nil, lightStyleID: "", darkStyleID: "")
        store = Store(initialViewState: TimelineViewState(timelineKind: kind, allowedGalleryItemTypes: nil, roomID: "!a:example.org",
                                                          timelineState: TimelineState(), ownUserID: "@me:example.org",
                                                          hideTimelineMedia: false, isViewSourceEnabled: false, areThreadsEnabled: true,
                                                          linkPreviewsEnabled: false, jumpToReadMarkerEnabled: false, hasPredecessor: false,
                                                          emojiProvider: NoEmoji(), mapTilerConfiguration: map,
                                                          bindings: .init(reactionsCollapsed: [:])))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: TimelineViewRepresentable().environmentObject(store.context))
        window.isHidden = false
        try await wait()
        XCTAssertEqual(store.asks, 0, "it asks before the timeline is there")
        store.show(.idle)
        try await wait()
        XCTAssertEqual(store.asks, 1, "an empty room does not ask for its first page")
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        store = nil
        try await super.tearDown()
    }

    /// Longer than the table collects its asks for (0.1 s).
    private func wait(_ seconds: Double = 0.5) async throws { try await Task.sleep(for: .seconds(seconds)) }

    /// The usual way: the screen shows the request on its way, then its end.
    func testAnEmptyAnswerAsksAgain() async throws {
        store.show(.paginating)
        try await wait()
        XCTAssertEqual(store.asks, 1, "it asks while a request is on its way")
        store.show(.idle)
        try await wait()
        XCTAssertGreaterThan(store.asks, 1, "nothing came and it does not ask again")
    }

    /// The request begins and ends between two updates of the screen: the table sees neither the
    /// state nor the rows change, and #one kept its spinner without an end.
    func testAnEmptyAnswerBetweenTwoUpdatesAsksAgain() async throws {
        store.show(.paginating)
        store.show(.idle)
        try await wait()
        XCTAssertEqual(store.asks, 2, "nothing came and it does not ask again")
    }

    /// The table's ask comes while the last request is still ending, and the view model, which
    /// sends one at a time, drops it.
    func testAnAskWhileTheLastRequestEndsIsNotLost() async throws {
        store.server = { store in
            store.show(.paginating)
            try? await Task.sleep(for: .milliseconds(300))
            store.show(store.requests < 3 ? .idle : .endReached)
            // The state is there; the request itself takes a little longer to return.
            try? await Task.sleep(for: .milliseconds(400))
            return true
        }
        store.show(.paginating)
        try await wait()
        store.show(.idle)
        try await wait(4)
        XCTAssertEqual(store.requests, 3, "it does not ask until the server has nothing more")
    }

    /// Empty pages, each begun and ended between two updates, until the start: then no more.
    func testItStopsAtTheStart() async throws {
        store.server = { store in
            store.show(.paginating)
            store.show(store.requests < 4 ? .idle : .endReached)
            return true
        }
        store.show(.paginating)
        store.show(.idle)
        try await wait(4)
        XCTAssertEqual(store.requests, 4, "4 pages to the start")
    }

    /// The server says yes at once and the state never moves: no reason to ask again.
    func testAnAnswerThatChangesNothingDoesNotLoop() async throws {
        store.server = { _ in true }
        store.show(.paginating)
        store.show(.idle)
        try await wait(3)
        XCTAssertEqual(store.requests, 1, "it asks in a loop")
    }

    /// Without a network a request fails at once. The table tries again by itself, with longer
    /// and longer pauses (1 s, 2 s, 4 s): at 0, 1 and 3 s, then not before 7 s.
    func testFailedRequestsDoNotLoop() async throws {
        store.server = { store in
            store.show(.paginating)
            store.show(.idle)
            return false
        }
        store.show(.paginating)
        store.show(.idle)
        try await wait(5.5)
        XCTAssertEqual(store.requests, 3, "failed requests in 5.5 s")
    }

    /// The same when the screen sees each request on its way.
    func testSlowlyFailingRequestsDoNotLoop() async throws {
        store.server = { store in
            store.show(.paginating)
            try? await Task.sleep(for: .milliseconds(200))
            store.show(.idle)
            return false
        }
        store.show(.paginating)
        try await wait()
        store.show(.idle)
        try await wait(5.5)
        XCTAssertEqual(store.requests, 3, "failed requests in 5.5 s")
    }

    /// Back on the network, the list fills without anybody touching it.
    func testItGoesOnAfterAFailure() async throws {
        store.server = { store in
            store.show(.paginating)
            guard store.requests > 1 else {
                store.show(.idle)
                return false
            }
            store.show(.endReached)
            return true
        }
        store.show(.paginating)
        store.show(.idle)
        try await wait(3)
        XCTAssertEqual(store.requests, 2, "it does not try again after a failure")
        XCTAssertEqual(store.state.timelineState.paginationState.backward, .endReached)
    }

    /// Another timeline opens (a link, back to the newest message) during the pause after a
    /// failure: its first page does not wait for the old one's pause.
    func testAnotherTimelineDoesNotWait() async throws {
        store.server = { store in
            store.show(.paginating)
            store.show(.idle)
            return false
        }
        store.show(.paginating)
        store.show(.idle)
        try await wait(3.6)
        XCTAssertEqual(store.requests, 3)
        store.server = { store in
            store.show(.endReached)
            return true
        }
        store.backwards.timelineChanged()
        try await wait()
        XCTAssertEqual(store.requests, 4, "the new timeline waits for the old one's pause")
    }

    /// A timeline around a message asks for newer ones in the same way.
    func testAnEmptyAnswerForwardsAsksAgain() async throws {
        store.forwardServer = { store in
            store.show(.endReached, forward: .paginating)
            store.show(.endReached, forward: store.forwardRequests < 3 ? .idle : .endReached)
            return true
        }
        store.state.timelineState.isLive = false
        store.show(.endReached, forward: .idle)
        try await wait(2)
        XCTAssertEqual(store.forwardRequests, 3, "it does not ask forwards until the end")
    }

    func testFailedRequestsForwardsDoNotLoop() async throws {
        store.forwardServer = { store in
            store.show(.endReached, forward: .paginating)
            store.show(.endReached, forward: .idle)
            return false
        }
        store.state.timelineState.isLive = false
        store.show(.endReached, forward: .idle)
        try await wait(5.5)
        XCTAssertEqual(store.forwardRequests, 3, "failed requests in 5.5 s")
    }

    /// A thread uses the same table: when the page with its first message fails, it asks again by
    /// itself (ios#569).
    func testAThreadGoesOnAfterAFailure() async throws {
        window.isHidden = true
        try await open(.thread(rootEventID: "$root"))
        store.server = { store in
            store.show(.paginating)
            store.show(store.requests > 1 ? .endReached : .idle)
            return store.requests > 1
        }
        store.show(.paginating)
        store.show(.idle)
        try await wait(3)
        XCTAssertEqual(store.requests, 2, "it does not try again after a failure")
    }

    // MARK: Back to the live timeline (ios#569)

    private func table() throws -> UITableView {
        func find(_ view: UIView) -> UITableView? { view as? UITableView ?? view.subviews.lazy.compactMap(find).first }
        return try XCTUnwrap(find(window))
    }

    /// The last page was asked for and has come; that nothing newer is left shows only later.
    func testAtTheEndTheLiveTimelineTakesOver() async throws {
        // The state says at once that a page is on its way, as in the app. Left at "idle", a second look
        // of the table at the same rows asked again: two looks fall apart on a busy Mac.
        store.forwardServer = { store in
            store.state.timelineState.paginationState = .init(backward: .endReached, forward: .paginating)
            return true
        }
        store.showLong(forward: .idle)
        try await wait()
        XCTAssertEqual(store.forwardRequests, 1)
        XCTAssertEqual(store.liveAsks, 0, "newer messages may be left")
        store.showLong(forward: .endReached)
        try await wait()
        XCTAssertEqual(store.liveAsks, 1, "it stays on the timeline around the message")
    }

    /// The live timeline opens at its end: a reader further up keeps their place until they get there.
    func testAReaderFurtherUpIsNotTakenToTheEnd() async throws {
        store.showLong(forward: .paginating)
        try await wait()
        let table = try table()
        XCTAssertGreaterThan(table.contentSize.height, table.bounds.height * 2)
        table.contentOffset.y = 500
        try await wait()
        store.showLong(forward: .endReached)
        try await wait()
        XCTAssertEqual(store.liveAsks, 0, "the messages in between would be skipped")
        table.contentOffset.y = -1
        try await wait()
        XCTAssertEqual(store.liveAsks, 1, "at the end it does not go live")
    }

    /// A link was opened, and its message is not in its place yet.
    func testAJumpIsNotCutOff() async throws {
        store.state.timelineState.focussedEvent = .init(eventID: "$post", appearance: .immediate)
        store.showLong(forward: .endReached)
        try await wait()
        XCTAssertEqual(store.liveAsks, 0)
        store.state.timelineState.focussedEvent = .init(eventID: "$post", appearance: .hasAppeared)
        try await wait()
        XCTAssertEqual(store.liveAsks, 1)
    }
}
