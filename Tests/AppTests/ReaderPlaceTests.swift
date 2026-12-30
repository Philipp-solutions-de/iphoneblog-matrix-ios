@testable import IBChatKit
import MatrixRustSDK
import SwiftUI
import UIKit
import XCTest

/// Whoever has scrolled back keeps their place: the message at the top of the screen stays where it is,
/// whatever changes its height, comes or goes below or above it, on screen or not (ios#555, ios#566,
/// ios#604). The timeline's own table in its SwiftUI wrapper, with rows a test changes as the view model
/// would. Nothing here asks the table for rows off the screen but `measureAll`, which does it on purpose,
/// as VoiceOver and a UI test's look at the screen do.
@MainActor
final class ReaderPlaceTests: XCTestCase {
    private final class Store: TimelineViewModelType {
        /// The oldest message on screen, each time the table asked for the live timeline.
        var liveAsks: [String?] = []
        /// Which timeline the rows are from: another one has other rows for the same messages.
        var timeline = ""

        override func process(viewAction: TimelineViewAction) {
            switch viewAction {
            case .scrolledToFocussedItem: state.timelineState.focussedEvent?.appearance = .hasAppeared
            case .hasSwitchedTimeline:
                state.timelineState.isSwitchingTimelines = false
                state.timelineState.takesOverByItself = false
            case .focusLive(let oldest): liveAsks.append(oldest)
            default: break
            }
        }

        /// One update of the timeline, oldest first. A number in `lines` has that many lines; else every
        /// third has nine, and the others one. From `block` on they are one sender's in a row: only the
        /// first has the name and the picture, the others are about half as tall. `yes`: in a conversation of
        /// two, the yes to the request. `senders`: who wrote, in turn.
        func show(_ messages: [Int], lines: [Int: Int] = [:], block: Int = .max, yes: Int? = nil, switching: Bool = false, loading: Bool = false,
                  loadingNewer: Bool = false, senders: [TimelineItemSender] = [.init(id: "@anna:example.org")]) {
            var rows: [RoomTimelineItemProtocol] = messages.map { number in
                if number == yes {
                    return EmoteRoomTimelineItem(id: .event(uniqueID: .init("\(timeline)row-\(number)"), eventOrTransactionID: .eventID("$\(number)")),
                                                 timestamp: Date(timeIntervalSince1970: 1_800_000_000 + Double(number)), isOutgoing: false,
                                                 isEditable: false, canBeRepliedTo: true, sender: .init(id: "@anna:example.org"),
                                                 content: .init(body: "hat deine Anfrage angenommen."))
                }
                let count = lines[number] ?? (number.isMultiple(of: 3) ? 9 : 1)
                return TextRoomTimelineItem(id: .event(uniqueID: .init("\(timeline)row-\(number)"), eventOrTransactionID: .eventID("$\(number)")),
                                            timestamp: Date(timeIntervalSince1970: 1_800_000_000 + Double(number)), isOutgoing: false,
                                            isEditable: false, canBeRepliedTo: true, sender: senders[number % senders.count],
                                            content: .init(body: "Nachricht \(number)" + (1..<count).map { "\nZeile \($0)" }.joined()))
            }
            if loading { rows.insert(PaginationIndicatorRoomTimelineItem(position: .start), at: 0) }
            if loadingNewer { rows.append(PaginationIndicatorRoomTimelineItem(position: .end)) }
            if switching { state.timelineState.isSwitchingTimelines = true }
            state.timelineState.itemsDictionary = .init(uniqueKeysWithValues: rows.map { row in
                let number = row.id.uniqueID.value.split(separator: "-").last.flatMap { Int($0) } ?? 0
                let style: TimelineGroupStyle = number < block ? .single : number == block ? .first : number == messages.last ? .last : .middle
                // A row that is there already changes in place (TimelineViewModel.updateViewState).
                guard let old = state.timelineState.itemsDictionary[row.id.uniqueID] else { return (row.id.uniqueID, .init(item: row, groupStyle: style)) }
                old.groupStyle = style
                old.type = .init(item: row)
                return (row.id.uniqueID, old)
            })
        }
    }

    private struct NoEmoji: EmojiProviderProtocol {
        func categories(searchString: String?) async -> [EmojiCategory] { [] }
        func frequentlyUsedSystemEmojis() -> [String] { [] }
        func markEmojiAsFrequentlyUsed(_ emoji: String) { }
    }

    /// Every person with a picture has the same red one, there at once. Without a provider such a row crashes.
    private nonisolated struct Pictures: MediaProviderProtocol {
        func imageFromSource(_ source: MediaSourceProxy?, size: CGSize?) -> UIImage? {
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
                UIColor.red.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            }
        }

        func loadImageDataFromSource(_ source: MediaSourceProxy) async -> Result<Data, MediaProviderError> { .failure(.failedRetrievingImage) }
        func loadImageRetryingOnReconnection(_ source: MediaSourceProxy, size: CGSize?) -> Task<UIImage, Error> {
            Task { throw MediaProviderError.failedRetrievingImage }
        }

        func loadThumbnailForSource(source: MediaSourceProxy, size: CGSize) async -> Result<Data, MediaProviderError> { .failure(.failedRetrievingThumbnail) }
        func loadFileFromSource(_ source: MediaSourceProxy, filename: String?) async -> Result<MediaFileHandleProxy, MediaProviderError> { .failure(.failedRetrievingFile) }
    }

    /// What covers the timeline's visual bottom, handed in as the app does: set on the table itself, the
    /// next update of the view puts it back.
    private final class Cover: ObservableObject {
        @Published var bottom: CGFloat?
    }

    private struct Timeline: View {
        @ObservedObject var cover: Cover
        let context: TimelineViewModel.Context
        var body: some View {
            TimelineViewRepresentable().environmentObject(context).environment(\.chatTimelineBottomInset, cover.bottom)
        }
    }

    private var cover = Cover()
    private var window: UIWindow!
    private var store: Store!
    private var list: UIView!
    private var table: UITableView!

    override func setUp() async throws {
        try await super.setUp()
        try await open(.live)
    }

    private func open(_ kind: TimelineKind) async throws {
        window?.isHidden = true
        let map = MapTilerConfiguration(baseURL: try XCTUnwrap(URL(string: "https://example.org")), apiKey: nil, lightStyleID: "", darkStyleID: "")
        store = Store(initialViewState: TimelineViewState(timelineKind: kind, allowedGalleryItemTypes: nil, roomID: "!place:example.org",
                                                          timelineState: TimelineState(), ownUserID: "@me:example.org",
                                                          hideTimelineMedia: false, isViewSourceEnabled: false, areThreadsEnabled: true,
                                                          linkPreviewsEnabled: false, jumpToReadMarkerEnabled: false, hasPredecessor: false,
                                                          emojiProvider: NoEmoji(), mapTilerConfiguration: map,
                                                          bindings: .init(reactionsCollapsed: [:])),
                      mediaProvider: Pictures())
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        // In a view of its own: the scene sets the size of a window's root view, and a test turns the list.
        let root = UIViewController(), list = UIHostingController(rootView: Timeline(cover: cover, context: store.context))
        window.rootViewController = root
        window.isHidden = false
        root.addChild(list)
        list.view.frame = root.view.bounds
        list.view.autoresizingMask = []
        root.view.addSubview(list.view)
        list.didMove(toParent: root)
        self.list = list.view
        func find(_ view: UIView) -> UITableView? { view as? UITableView ?? view.subviews.lazy.compactMap(find).first }
        try await until("the table") { find(window) != nil }
        table = try XCTUnwrap(find(window))
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        store = nil
        list = nil
        table = nil
        try await super.tearDown()
    }

    private func wait(_ seconds: Double = 0.5) async throws { try await Task.sleep(for: .seconds(seconds)) }

    /// Waits for what has to come, 10 s at most: on a busy Mac half a second is not enough. Never there
    /// after that, the test is red. What must not happen gets a fixed wait.
    private func until(_ what: String, line: UInt = #line, _ isThere: () -> Bool) async throws {
        let clock = ContinuousClock(), start = clock.now
        var came = isThere()
        while !came, clock.now - start < .seconds(10) {
            try await wait(0.05)
            came = isThere()
        }
        XCTContext.runActivity(named: "Waited \(clock.now - start): \(what)") { _ in }
        XCTAssertTrue(came, "after 10 s still not: \(what)", line: line)
    }

    /// The table has taken the update: that many rows, the loading row among them.
    private func arrived(_ rows: Int, line: UInt = #line) async throws {
        try await until("\(rows) rows in the table", line: line) {
            table.numberOfSections > 1 && table.numberOfRows(inSection: 1) == rows && !store.state.timelineState.isSwitchingTimelines
        }
    }

    /// Where a message starts on screen; nil when its cell is not there.
    private func top(of number: Int) -> CGFloat? {
        table.layoutIfNeeded()
        return table.visibleCells.first { ($0 as? TimelineItemCell)?.item?.identifier.eventID == "$\(number)" }
            .map { $0.convert($0.bounds, to: window).minY }
    }

    private func shown() -> [String] {
        table.visibleCells.compactMap { ($0 as? TimelineItemCell)?.item?.identifier.eventID }
    }

    /// Asks for the place of every row, as VoiceOver and a UI test's look at the screen do: only
    /// then does the table measure those it has not shown. Returns the height of them all.
    @discardableResult
    private func measureAll() -> CGFloat {
        var height: CGFloat = 0
        for section in 0..<table.numberOfSections {
            for row in 0..<table.numberOfRows(inSection: section) { height += table.rectForRow(at: IndexPath(row: row, section: section)).height }
        }
        table.layoutIfNeeded()
        return height
    }

    // MARK: Watching

    /// What the screen showed of one message, frame by frame, without asking the table for anything: only
    /// its cell is looked at, after every commit of the run loop (Core Animation commits at order 2,000,000).
    private final class Watch {
        var furthest: CGFloat = 0
        var frames = 0
        var stop: () -> Void = { }
    }

    private func watch(_ place: (number: Int, top: CGFloat)) -> Watch {
        let watch = Watch()
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue,
                                                          true, 2_000_002) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let window = self.window else { return }
                let cell = self.table.subviews.first { !$0.isHidden && ($0 as? TimelineItemCell)?.item?.identifier.eventID == "$\(place.number)" }
                watch.frames += 1
                watch.furthest = max(watch.furthest, cell.map { abs($0.convert($0.bounds, to: window).minY - place.top) } ?? .infinity)
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        watch.stop = { CFRunLoopObserverInvalidate(observer) }
        return watch
    }

    /// `change`, and for the time after it no frame shows the reader's message anywhere else.
    /// `below`: not the first message but one so many further down, which a move of a line or two leaves on
    /// screen to say how far it went; all of them stay as long as only a row below them changes.
    private func stays(for seconds: Double = 1, below: Int = 0, _ what: String, line: UInt = #line, _ change: () async throws -> Void) async throws {
        let before = try place(below: below), watch = watch(before)
        defer { watch.stop() }
        try await change()
        try await wait(seconds)
        XCTAssertGreaterThan(watch.frames, 0, "nothing was watched", line: line)
        XCTAssertLessThanOrEqual(watch.furthest, 2, "\(what): the message moved, at some moment by \(watch.furthest) points", line: line)
        XCTAssertEqual(try XCTUnwrap(top(of: before.number), "\(what): the message is gone", line: line), before.top, accuracy: 2, what, line: line)
    }

    // MARK: A message comes, or a jump has led somewhere

    /// The red run of ios#555: the room with a message taller than the screen, a jump to it, older
    /// messages are asked for as it lands, and the real heights come after the 1.5 s in which the jump
    /// holds its message.
    func testTheLongMessageStaysWhenOlderOnesLoad() async throws { try await jump(to: 112, lines: [112: 90]) }

    /// Most jumps go to a short message, in the middle of the screen,
    func testAShortMessageStaysWhenOlderOnesLoad() async throws { try await jump(to: 113) }

    /// and some to one that just fits.
    func testAMessageThatFitsStaysWhenOlderOnesLoad() async throws { try await jump(to: 112, lines: [112: 27]) }

    private func jump(to number: Int, lines: [Int: Int] = [:]) async throws {
        store.show(Array(101...136), lines: lines, switching: true)
        try await arrived(36)
        try await wait()
        measureAll()
        store.state.timelineState.focussedEvent = .init(eventID: "$\(number)", appearance: .immediate)
        try await until("the jump has landed") { store.state.timelineState.focussedEvent?.appearance == .hasAppeared && top(of: number) != nil }
        let place = try XCTUnwrap(top(of: number), "the jump did not reach its message: \(shown())")
        store.show(Array(101...136), lines: lines, loading: true)
        try await arrived(37)
        store.show(Array(101...136), lines: lines)
        try await arrived(36)
        store.show(Array(91...136), lines: lines, loading: true)
        try await arrived(47)
        store.show(Array(91...136), lines: lines)
        try await arrived(46)
        try await wait(2)
        let late = top(of: number)
        measureAll()
        try await wait()
        XCTAssertEqual(try XCTUnwrap(top(of: number), "the message is gone from the screen"), place, accuracy: 2,
                       "at the landing \(place), before all were measured \(late.map { "\($0)" } ?? "gone"), height \(height(of: number) ?? 0), rows \(shown())")
    }

    /// A jump has just landed on the long message and holds it.
    private func landed() async throws -> (top: CGFloat, offset: CGFloat) {
        store.show(Array(101...136), lines: [112: 90], switching: true)
        try await arrived(36)
        try await wait()
        measureAll()
        store.state.timelineState.focussedEvent = .init(eventID: "$112", appearance: .immediate)
        try await until("the jump has landed") { store.state.timelineState.focussedEvent?.appearance == .hasAppeared && top(of: 112) != nil }
        return (try XCTUnwrap(top(of: 112), "the jump did not reach its message: \(shown())"), table.contentOffset.y)
    }

    /// When rows come in, UIKit glides the list by itself. While a jump holds its message it does not begin to: the
    /// glide went on after the last correction, and the message stood a few points or a whole screen elsewhere.
    func testTheListDoesNotGlideWhileAJumpHoldsItsMessage() async throws {
        let place = try await landed()
        var glides = 0
        let sizes = table.observe(\.contentSize) { table, _ in MainActor.assumeIsolated { glides += table.isScrollAnimating ? 1 : 0 } }
        let moves = table.observe(\.contentOffset) { table, _ in MainActor.assumeIsolated { glides += table.isScrollAnimating ? 1 : 0 } }
        defer { sizes.invalidate(); moves.invalidate() }
        store.show(Array(101...136), lines: [112: 90], loading: true)
        try await arrived(37)
        store.show(Array(91...136), lines: [112: 90], loading: true)
        try await arrived(47)
        try await wait(2)
        XCTAssertEqual(glides, 0, "the list glides")
        XCTAssertEqual(try XCTUnwrap(top(of: 112), "the message is gone from the screen"), place.top, accuracy: 2)
    }

    /// Whoever moves the list while a jump holds its message gets where they go, also when a row changes on the way:
    /// without a finger, as VoiceOver turns a page,
    func testAMoveWithoutAFingerDuringTheHoldArrives() async throws {
        let goal = try await landed().offset + 600
        var slid: Bool?
        let sizes = table.observe(\.contentSize, options: [.old, .new]) { table, change in
            guard change.oldValue != change.newValue else { return }
            MainActor.assumeIsolated { slid = slid ?? table.isScrollAnimating }
        }
        defer { sizes.invalidate() }
        // Without VoiceOver the table may turn no page: then the same move is made here, after its question.
        _ = table.accessibilityScroll(.down)
        table.setContentOffset(CGPoint(x: table.contentOffset.x, y: goal), animated: true)
        for _ in 0..<500 where table.contentOffset.y < goal - 540 { try await wait(0.002) }
        try grow(111, to: 20)
        try await until("the row has grown") { slid != nil }
        XCTAssertEqual(slid, true, "setup: the move was over before the row changed")
        try await wait(2.5)
        XCTAssertEqual(table.contentOffset.y, goal, accuracy: 2)
    }

    /// to the end with "Zum Ende springen",
    func testTheWayToTheEndDuringTheHoldArrives() async throws {
        let start = try await landed().offset
        store.state.timelineState.scrollToBottomPublisher.send(())
        for _ in 0..<500 where table.contentOffset.y == start { try await wait(0.002) }
        XCTAssertTrue(table.isScrollAnimating, "the list does not glide there")
        store.show(Array(101...137), lines: [112: 90])
        try await arrived(37)
        try await wait(2.5)
        XCTAssertEqual(table.contentOffset.y, -table.adjustedContentInset.top, accuracy: 2)
    }

    /// also when the message comes in the last moment of the way: the rows are measured in the layout after the glide's
    /// last frame, and none follows that would put right what UIKit makes of it,
    func testAMessageThatComesAsTheListReachesTheEndIsOnScreen() async throws { try await comesAsTheListReachesTheEnd() }

    /// and with the composer over the list, as in the app,
    func testAMessageThatComesAsTheListReachesTheComposerIsOnScreen() async throws {
        try await covered(by: 60)
        try await comesAsTheListReachesTheEnd()
        XCTAssertEqual(table.contentInset.top, 60, "the composer is not there, so this proves nothing")
    }

    private func comesAsTheListReachesTheEnd() async throws {
        let start = try await landed().offset, end = -table.adjustedContentInset.top
        // Whether the last frame comes before the layout is up to the clock: not every round, but most sets of six.
        for number in 137...142 {
            var isSent = false
            let moves = table.observe(\.contentOffset) { [store] table, _ in
                MainActor.assumeIsolated {
                    guard !isSent, table.isScrollAnimating, table.contentOffset.y < end + 60 else { return }
                    isSent = true
                    store?.show(Array(101...number), lines: [112: 90])
                }
            }
            defer { moves.invalidate() }
            store.state.timelineState.scrollToBottomPublisher.send(())
            XCTAssertTrue(table.isScrollAnimating, "setup: the list does not glide at once")
            try await until("the list is nearly there") { isSent }
            try await arrived(number - 100)
            try await wait(0.8)
            XCTAssertEqual(table.contentOffset.y, end, accuracy: 2, "round \(number - 136)")
            XCTAssertNotNil(top(of: number), "round \(number - 136): the new message is not on screen: \(shown())")
            table.contentOffset.y = start
            try await wait(0.2)
        }
    }

    /// not when a finger takes the list away meanwhile,
    func testAFingerOnTheWayToTheEndWins() async throws {
        let start = try await underWay()
        table.delegate?.scrollViewWillBeginDragging?(table)
        table.setContentOffset(CGPoint(x: 0, y: start), animated: false)
        table.delegate?.scrollViewDidEndDragging?(table, willDecelerate: false)
        try await wait(1.5)
        XCTAssertEqual(table.contentOffset.y, start, accuracy: 2)
    }

    /// a jump,
    func testAJumpOnTheWayToTheEndWins() async throws {
        _ = try await underWay()
        store.state.timelineState.focussedEvent = .init(eventID: "$105", appearance: .animated)
        try await until("the jump has landed") { store.state.timelineState.focussedEvent?.appearance == .hasAppeared }
        try await wait(2.5)
        XCTAssertNotNil(top(of: 105), "not at the jump's message: \(shown())")
    }

    /// a tap on the status bar,
    func testATapOnTheStatusBarOnTheWayToTheEndWins() async throws {
        _ = try await underWay()
        XCTAssertEqual(table.delegate?.scrollViewShouldScrollToTop?(table), false)
        try await wait(2.5)
        XCTAssertNotNil(top(of: 101), "not at the oldest message: \(shown())")
    }

    /// or anything that does not ask the timeline, as VoiceOver,
    func testAnotherGlideOnTheWayToTheEndWins() async throws {
        let start = try await underWay()
        table.setContentOffset(CGPoint(x: 0, y: start), animated: true)
        try await wait(1.5)
        XCTAssertEqual(table.contentOffset.y, start, accuracy: 2)
    }

    /// The list glides to the end and is not there yet. Returns where it came from.
    private func underWay() async throws -> CGFloat {
        let start = try await landed().offset
        store.state.timelineState.scrollToBottomPublisher.send(())
        for _ in 0..<500 where table.contentOffset.y > start - 300 { try await wait(0.002) }
        XCTAssertTrue(table.isScrollAnimating, "setup: the list was there already")
        return start
    }

    /// and in a timeline around an older message the list stops at what was its newest one when newer ones come,
    func testTheWayToTheEndStopsWhereAnOlderTimelineGrows() async throws {
        store.state.timelineState.isLive = false
        _ = try await landed()
        let end = -table.adjustedContentInset.top
        var isSent = false
        let moves = table.observe(\.contentOffset) { [store] table, _ in
            MainActor.assumeIsolated {
                guard !isSent, table.isScrollAnimating, table.contentOffset.y < end + 60 else { return }
                isSent = true
                store?.show(Array(101...160), lines: [112: 90])
            }
        }
        defer { moves.invalidate() }
        store.state.timelineState.scrollToBottomPublisher.send(())
        try await until("the list is nearly there") { isSent }
        try await arrived(60)
        try await wait(1.5)
        XCTAssertGreaterThan(table.contentOffset.y, end + 500, "the list ran on to the messages that came: \(shown())")
        XCTAssertNotNil(top(of: 136), "the message it was on its way to is not on screen: \(shown())")
    }

    /// to the oldest message with a tap on the status bar,
    func testATapOnTheStatusBarDuringTheHoldArrives() async throws {
        let start = try await landed().offset
        XCTAssertEqual(table.delegate?.scrollViewShouldScrollToTop?(table), false)
        for _ in 0..<500 where table.contentOffset.y == start { try await wait(0.002) }
        XCTAssertTrue(table.isScrollAnimating, "the list does not glide there")
        try await wait(2.5)
        XCTAssertNotNil(top(of: 101), "not at the oldest message: \(shown())")
        XCTAssertNil(top(of: 112))
    }

    /// to another message with a second jump,
    func testASecondJumpDuringTheHoldArrives() async throws {
        let start = try await landed().offset
        store.state.timelineState.focussedEvent = .init(eventID: "$130", appearance: .animated)
        for _ in 0..<500 where table.contentOffset.y == start { try await wait(0.002) }
        XCTAssertTrue(table.isScrollAnimating, "the list does not glide there")
        try await until("the second jump has landed") { !table.isScrollAnimating && top(of: 130) != nil }
        let place = try XCTUnwrap(top(of: 130))
        let middle = table.convert(CGPoint(x: 0, y: table.bounds.midY), to: nil).y
        XCTAssertEqual(place + (height(of: 130) ?? 0) / 2, middle, accuracy: 2, "not in the middle")
        try await wait(2.5)
        XCTAssertEqual(try XCTUnwrap(top(of: 130), "the message is gone from the screen"), place, accuracy: 2)
        XCTAssertNil(top(of: 112))
    }

    /// and with a finger.
    func testAFingerDuringTheHoldGetsWhereItGoes() async throws {
        let start = try await landed().offset
        table.delegate?.scrollViewWillBeginDragging?(table)
        table.contentOffset.y = start + 300
        try await wait(0.1)
        // Which message is the first on screen depends on the text's size, and CI's rows are taller.
        XCTAssertEqual(table.contentOffset.y, start + 300, accuracy: 2, "the list is not where the finger took it")
        let there = try place(), old = try XCTUnwrap(height(of: 112))
        try grow(112, to: 100)
        try await until("the row has grown") { height(of: 112) ?? 0 > old + 100 }
        try await wait(2.5)
        XCTAssertEqual(try XCTUnwrap(top(of: there.number), "the message is gone from the screen"), there.top, accuracy: 2)
    }

    /// At the end of the list a new message comes into view, right above the composer.
    func testAtTheEndANewMessageComesIntoView() async throws {
        try await read(at: .end)
        let end = table.contentOffset.y
        store.show(Array(101...181), lines: short(101...181), block: 101)
        try await arrived(81)
        try await wait(1)
        XCTAssertNotNil(top(of: 181), "the new message is not on screen: \(shown())")
        XCTAssertEqual(table.contentOffset.y, end, accuracy: 2)
    }

    /// Two short ones arrive, and later the table measures them for whoever asks (C35). On the iPad the
    /// list went on sliding for 0.3 s after that, so it is watched for a second.
    func testTwoNewMessagesMoveNobodyInTheMiddle() async throws { try await twoNewMessages(.middle) }
    func testTwoNewMessagesMoveNobodyAtTheBeginning() async throws { try await twoNewMessages(.beginning) }

    private func twoNewMessages(_ spot: Spot) async throws {
        try await read(at: spot)
        try await stays("as they arrived") {
            store.show(Array(101...182), lines: short(101...182), block: 101)
            try await arrived(82)
        }
        try await stays("as they were measured") { measureAll() }
    }

    // MARK: Somebody is active

    private func isGreen(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Bool { green > 130 && red < 100 && blue < 130 && Int(green) - Int(blue) > 60 }

    /// How many points of the screen have the green of the dot.
    private func green() throws -> Int {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let shot = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let image = try XCTUnwrap(shot.cgImage), width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 0, to: bytes.count, by: 4).filter { isGreen(bytes[$0], bytes[$0 + 1], bytes[$0 + 2]) }.count
    }

    /// The green dot (hub#237) comes and goes at every message of a person. The list hears nothing of it: no row
    /// is built, made again, higher or elsewhere. With initials, with a picture, and at an author from Slack.
    func testAGreenDotMovesAndBuildsNothing() async throws {
        let anna = "@anna:example.org", ben = "@ben:example.org", slack = "@slack_max:example.org"
        defer { ChatActive.shared.show([]) }
        ChatActive.shared.show([])
        store.show(Array(101...136), switching: true, senders: [.init(id: anna), .init(id: ben, displayName: "Ben", avatarURL: URL(string: "mxc://example.org/ben")), .init(id: slack)])
        try await arrived(36)
        try await scroll(to: .middle)
        let cells = table.visibleCells, heights = cells.map(\.bounds.height), whole = measureAll(), offset = table.contentOffset
        XCTAssertGreaterThan(messagesOnScreen().count, 2, "setup: not everybody is on screen")
        XCTAssertEqual(try green(), 0, "a dot at somebody who is not active")

        // Setting up and taking the picture build rows too, some of them later: only once a whole second went by
        // without one does a row that is built count against the dot.
        var built = ChatRowTrace.built, before = -1
        for _ in 0..<20 where built != before {
            before = built
            try await wait(1)
            built = ChatRowTrace.built
        }
        XCTAssertEqual(built, before, "setup: the rows are built again and again, with no dot in sight")
        var each: [Int] = []
        try await stays("as the dots came and went") {
            for people in [[anna], [anna, ben], [ben], [], [anna, ben, slack], [], [anna], [ben]] as [Set<String>] {
                let count = ChatRowTrace.built
                ChatActive.shared.show(people)
                try await wait(0.1)
                each.append(ChatRowTrace.built - count)
            }
        }
        XCTAssertEqual(ChatRowTrace.built, built, "a row was built again, at each change: \(each)")
        XCTAssertGreaterThan(try green(), 20, "no dot at a picture")
        ChatActive.shared.show([anna])
        try await wait(0.2)
        XCTAssertGreaterThan(try green(), 20, "no dot at initials")
        XCTAssertTrue(zip(table.visibleCells, cells).allSatisfy { $0 === $1 } && table.visibleCells.count == cells.count, "other cells")
        XCTAssertEqual(table.visibleCells.map(\.bounds.height), heights)
        XCTAssertEqual(measureAll(), whole, "the list has another height")
        XCTAssertEqual(table.contentOffset, offset)
        ChatActive.shared.show([slack])
        try await wait(0.2)
        XCTAssertEqual(try green(), 0, "a dot over the badge of an author from Slack")
    }

    // MARK: A message comes while rows come on screen

    /// How the rows on screen are drawn, commit by commit, for a second after `change`: how far two lie over each
    /// other at most, whether they still do at the end, how often one slid to its place, and how far the reader's
    /// message was drawn from its own: infinitely far when it was not there, at the start or later.
    private func drawn(reader: Int? = nil, _ change: () -> Void) async throws -> (over: CGFloat, atTheEnd: CGFloat, onTheirWay: Int, moved: CGFloat) {
        var over: CGFloat = 0, last: CGFloat = 0, onTheirWay = 0, moved: CGFloat = 0
        // Above the screen's bottom edge, as drawn; a new cell has no drawn layer before its first commit.
        let distance = { [unowned self] () -> CGFloat? in
            table.subviews.first { !$0.isHidden && ($0 as? TimelineItemCell)?.item?.identifier.eventID == "$\(reader ?? 0)" }
                .map { ($0.layer.presentation() ?? $0.layer).frame.maxY - (table.layer.presentation() ?? table.layer).bounds.minY }
        }
        let place = distance()
        let look = { [unowned self] in
            if reader != nil { moved = max(moved, place.flatMap { place in distance().map { abs($0 - place) } } ?? .infinity) }
            let rows = table.subviews.filter { $0 is TimelineItemCell && !$0.isHidden }.compactMap { cell in
                cell.layer.presentation().map { (now: $0.frame, goal: cell.frame, slides: (cell.layer.animationKeys() ?? []).contains { $0.hasPrefix("position") }) }
            }
                .filter { $0.now.height > 0 && $0.now.intersects(table.bounds) }.sorted { $0.now.minY < $1.now.minY }
            last = zip(rows, rows.dropFirst()).map { $0.now.maxY - $1.now.minY }.max() ?? 0
            over = max(over, last)
            // A look can fall between the layout and its commit: there a row is off its place without sliding.
            if rows.contains(where: { $0.slides && abs($0.now.minY - $0.goal.minY) > 1 }) { onTheirWay += 1 }
        }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, true, 2_000_002) { _, _ in
            MainActor.assumeIsolated { look() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        defer { CFRunLoopObserverInvalidate(observer) }
        change()
        for _ in 0..<100 { try await wait(0.01) }
        look()
        return (over, last, onTheirWay, moved)
    }

    /// Further back, a message comes in the same update in which others get shorter and taller, so that rows come on
    /// screen at its lower edge. The table slid those in from where they were, over the rows that already stood (ios#566).
    func testNoRowLiesOverAnotherAsAMessageComes() async throws {
        let even = Dictionary(uniqueKeysWithValues: (101...184).map { ($0, $0.isMultiple(of: 2) ? 3 : 1) }), odd = even.mapValues { 4 - $0 }
        store.show(Array(101...180), lines: even, switching: true)
        try await arrived(80)
        try await scroll(to: .middle)
        // A row comes on screen or not by where the list stands.
        for step in 0..<4 {
            table.contentOffset.y += 23
            try await wait()
            let seen = try await drawn { store.show(Array(101...(181 + step)), lines: step.isMultiple(of: 2) ? odd : even) }
            XCTAssertEqual(table.numberOfRows(inSection: 1), 81 + step)
            XCTAssertLessThanOrEqual(seen.over, 1, "message \(181 + step): rows lay over each other")
            XCTAssertLessThanOrEqual(seen.atTheEnd, 1, "message \(181 + step): rows still lie over each other")
        }
    }

    /// As it happens every day: a message comes, and in the same update one row on screen gets taller (a reaction, an edit,
    /// a thread card) or lower again (a reaction taken back). The reader's message is drawn in its place at every commit.
    func testAMessageAndARowThatChangesMoveNobody() async throws {
        try await read(at: .middle)
        for step in 0..<8 {
            table.contentOffset.y += 23
            try await wait()
            let reader = try place().number, row = try place(below: 1 + step / 2 % 4).number
            var lines = short(101...188)
            if !step.isMultiple(of: 2) {
                lines[row] = 4
                store.show(Array(101...(180 + step)), lines: lines, block: 101)
                try await wait()
            }
            lines[row] = step.isMultiple(of: 2) ? 4 : 1
            let was = try XCTUnwrap(height(of: row))
            let seen = try await drawn(reader: reader) { store.show(Array(101...(181 + step)), lines: lines, block: 101) }
            let what = "message \(181 + step), row \(row) \(step.isMultiple(of: 2) ? "taller" : "lower")"
            XCTAssertGreaterThan(abs((height(of: row) ?? was) - was), 20, "\(what): it did not change")
            XCTAssertLessThanOrEqual(seen.moved, 2, "\(what): the reader's message was drawn elsewhere")
            XCTAssertLessThanOrEqual(seen.over, 1, "\(what): rows lay over each other")
            XCTAssertLessThanOrEqual(seen.atTheEnd, 1, "\(what): rows still lie over each other")
            // Short again for the next.
            store.show(Array(101...(181 + step)), lines: short(101...188), block: 101)
            try await wait()
        }
    }

    /// The rows that stand on screen as a message comes are the same afterwards: none is built anew, hidden or faded for a frame.
    func testTheRowsOnScreenStayAsAMessageComes() async throws {
        try await read(at: .middle)
        let cells = table.visibleCells.compactMap { $0 as? TimelineItemCell }.filter { $0.item?.identifier.eventID != nil }
        let ids = cells.map { $0.item?.identifier.eventID }
        XCTAssertGreaterThan(cells.count, 5)
        var frames = 0, broken: Set<String> = []
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, true, 2_000_002) { [table] _, _ in
            MainActor.assumeIsolated {
                frames += 1
                for (cell, id) in zip(cells, ids) where cell.superview !== table || cell.isHidden || cell.item?.identifier.eventID != id
                    || (cell.layer.presentation() ?? cell.layer).opacity < 0.99 { broken.insert(id ?? "") }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        defer { CFRunLoopObserverInvalidate(observer) }
        store.show(Array(101...181), lines: short(101...181), block: 101)
        for _ in 0..<100 { try await wait(0.01) }
        XCTAssertEqual(table.numberOfRows(inSection: 1), 81)
        XCTAssertGreaterThan(frames, 0, "nothing was watched")
        XCTAssertEqual(broken, [], "rows on screen were taken away, hidden or faded")
    }

    /// The list is at its end up to 80 points from it: there a new message slides in. Beyond that the reader's place
    /// is held, and nothing slides.
    func testAMessageSlidesInOnlyAtTheEnd() async throws {
        try await read(at: .end)
        // Not where the list rests: that is a point past its end.
        let end = -table.adjustedContentInset.top
        for (number, away) in [(181, 0.0), (182, 79), (183, 81), (184, 200)] {
            table.contentOffset.y = end + away
            try await wait()
            XCTAssertEqual(table.contentOffset.y, end + away, accuracy: away == 0 ? 1 : 0.5) // the list goes on from 0 to -1
            let seen = try await drawn(reader: try place().number) { store.show(Array(101...number), lines: short(101...number), block: 101) }
            XCTAssertEqual(table.numberOfRows(inSection: 1), number - 100)
            if away < 80 {
                XCTAssertGreaterThan(seen.onTheirWay, 0, "\(away) points from the end the message did not slide in")
            } else {
                XCTAssertEqual(seen.onTheirWay, 0, "\(away) points from the end rows slid")
            }
            // At the end the new message pushes the others up.
            if away > 0 { XCTAssertLessThanOrEqual(seen.moved, 2, "\(away) points from the end the reader's message was drawn elsewhere") }
            XCTAssertLessThanOrEqual(seen.over, 1, "\(away) points from the end rows lay over each other")
        }
    }

    /// A message comes while the list is on its way to the end, sent there as "Zum Ende springen" does: it gets there,
    /// and the message is on screen.
    func testAMessageComesOnTheWayToTheEnd() async throws {
        try await read(at: .middle)
        let end = -table.adjustedContentInset.top, start = table.contentOffset.y
        XCTAssertGreaterThan(start, end + 500, "the list is too near its end")
        store.state.timelineState.scrollToBottomPublisher.send(())
        for _ in 0..<200 where table.contentOffset.y == start { try await wait(0.005) }
        store.show(Array(101...181), lines: short(101...181), block: 101)
        var came = false, onItsWay = false
        for _ in 0..<200 where !came {
            came = table.numberOfRows(inSection: 1) == 81
            onItsWay = came && table.isScrollAnimating && table.contentOffset.y > end + 80
            if !came { try await wait(0.002) }
        }
        XCTAssertTrue(came, "the message did not come")
        XCTAssertTrue(onItsWay, "the message did not come during the scroll, so this proves nothing: \(table.contentOffset.y) from \(start)")
        try await wait(2)
        XCTAssertEqual(table.contentOffset.y, end, accuracy: 2)
        XCTAssertNotNil(top(of: 181), "the new message is not on screen: \(shown())")
    }

    // MARK: A row changes its height

    /// A link preview on screen, below what the reader reads: from its grey bar to its picture (ios#604).
    func testAPreviewThatGrowsOnScreenMovesNobody() async throws {
        try await read(at: .middle)
        try await previewGrows()
    }

    func testAPreviewThatGrowsInAThreadMovesNobody() async throws {
        try await open(.thread(rootEventID: "$101"))
        try await read(at: .middle)
        try await previewGrows()
    }

    private func previewGrows() async throws {
        let rows = messagesOnScreen()
        let row = try XCTUnwrap(rows.sorted().dropFirst(3).first)
        let old = try XCTUnwrap(height(of: row))
        try await stays("as the preview grew") {
            try grow(row, to: 15)
            try await until("the row has grown") { height(of: row) ?? .infinity > old + 200 }
        }
    }

    /// The same for whoever stands at the end: the end stays.
    func testAPreviewThatGrowsAtTheEndLeavesTheEnd() async throws {
        try await read(at: .end)
        let end = table.contentOffset.y, old = try XCTUnwrap(height(of: 178))
        try grow(178, to: 15)
        try await until("the row has grown") { height(of: 178) ?? 0 > old + 200 }
        try await wait(1)
        XCTAssertEqual(table.contentOffset.y, end, accuracy: 2)
        XCTAssertNotNil(top(of: 180), "the newest message has left the screen")
    }

    /// Many rows on screen, one after the other, turn by turn: every one of them holds, and the table
    /// comes to rest.
    func testManyRowsThatGrowOneAfterTheOtherMoveNobody() async throws {
        try await read(at: .middle)
        let first = try place().number
        let rows = messagesOnScreen().filter { $0 > first }.sorted(by: >)
        XCTAssertGreaterThan(rows.count, 8)
        try await stays("while they grew") {
            for row in rows {
                try grow(row, to: 3)
                try await wait(0.02)
            }
        }
        let offset = table.contentOffset.y
        try await wait(0.5)
        XCTAssertEqual(table.contentOffset.y, offset, "the table does not come to rest")
    }

    /// Thread cards come late, to every second row (ios#566): those on screen grow at once and push others
    /// off, which the table goes on counting without their cards. They come back one by one as the list
    /// moves on in small steps, without a finger: it moves by those steps and by nothing else.
    func testCardsMoveNobodyInTheMiddle() async throws { try await cards(.middle) }
    func testCardsMoveNobodyAtTheBeginning() async throws { try await cards(.beginning) }

    private func cards(_ spot: Spot) async throws {
        try await read(at: spot)
        try await stays(for: 2.5, "as the cards came") {
            for row in stride(from: 102, through: 180, by: 2) { try grow(row, to: 3) }
        }
        for step in 1...6 {
            let number = try XCTUnwrap(messagesOnScreen().sorted().dropFirst(3).first), before = try XCTUnwrap(top(of: number))
            table.contentOffset.y -= 40
            try await wait(0.2)
            XCTAssertEqual(try XCTUnwrap(top(of: number), "the message is gone"), before - 40, accuracy: 2, "step \(step)")
        }
        XCTAssertGreaterThan(try XCTUnwrap(messagesOnScreen().filter { $0.isMultiple(of: 2) }.compactMap(height).min()), 60, "a row has no card")
    }

    /// One card to a row off the screen, and an update of the timeline, which makes the table forget the
    /// heights it knows. Later it measures them all.
    func testACardAndAnUpdateMoveNobodyInTheMiddle() async throws { try await card(.middle) }
    func testACardAndAnUpdateMoveNobodyAtTheBeginning() async throws { try await card(.beginning) }

    private func card(_ spot: Spot) async throws {
        try await read(at: spot)
        let row = try XCTUnwrap(messagesOnScreen().max()) + 3
        try await stays("as the card came") {
            var lines = short(101...180)
            lines[row] = 3
            store.show(Array(101...180), lines: lines, block: 101, loading: true)
            try await arrived(81)
        }
        try await stays("as the row was measured") { measureAll() }
        XCTAssertGreaterThan(table.rectForRow(at: IndexPath(row: 180 - row, section: 1)).height, 60, "the row did not grow, so this proves nothing")
    }

    /// The keyboard opens in the same turn in which a row has grown: the list runs on under it, and the
    /// message at the top stays.
    func testTheKeyboardRightAfterAChangeMovesNobody() async throws {
        try await covered(by: 60)
        try await read(at: .middle)
        let row = try XCTUnwrap(messagesOnScreen().sorted().dropFirst(3).first), old = try XCTUnwrap(height(of: row))
        XCTAssertEqual(table.contentInset.top, 60, "the composer is not there, so this proves nothing")
        try await stays("as the keyboard opened") {
            try grow(row, to: 15)
            try await covered(by: 380)
        }
        XCTAssertEqual(table.contentInset.top, 380, "the keyboard has not stayed, so this proves nothing")
        XCTAssertGreaterThan(try XCTUnwrap(height(of: row)), old + 200, "the row did not grow, so this proves nothing")
        try await stays("as the keyboard closed") { try await covered(by: 60) }
    }

    /// The same at the end: the newest message stands right above the keyboard.
    func testTheKeyboardRightAfterAChangeKeepsTheEnd() async throws {
        try await covered(by: 60)
        try await read(at: .end)
        XCTAssertEqual(table.contentInset.top, 60, "the composer is not there, so this proves nothing")
        XCTAssertEqual(table.contentOffset.y, -60, accuracy: 2, "not at the end, so this proves nothing")
        let old = try XCTUnwrap(height(of: 178))
        try grow(178, to: 15)
        try await covered(by: 380)
        try await wait(1)
        XCTAssertGreaterThan(try XCTUnwrap(height(of: 178)), old + 200, "the row did not grow, so this proves nothing")
        XCTAssertEqual(table.contentInset.top, 380, "the keyboard has not stayed, so this proves nothing")
        XCTAssertEqual(table.contentOffset.y, -380, accuracy: 2)
    }

    /// Something above the composer takes room (a connection banner, ios#610) while the reader stands near
    /// the end: now they are not at the end any more, and a row that grows moves nobody.
    func testAwayFromTheEndByTheInsetARowThatGrowsMovesNobody() async throws {
        try await read(fromTheEnd: 40, covered: 60, then: 140)
        // By two lines, and the third message is watched: without the hold it moves by them, and is still
        // there to say so.
        let row = try XCTUnwrap(messagesOnScreen().sorted().dropFirst(3).first), old = try XCTUnwrap(height(of: row))
        try await stays(below: 2, "as the row grew") { try grow(row, to: 3) }
        XCTAssertGreaterThan(try XCTUnwrap(height(of: row)), old + 20, "the row did not grow, so this proves nothing")
    }

    /// The other way round: that goes away, and the reader stands at the end, which stays.
    func testBackAtTheEndByTheInsetTheEndStays() async throws {
        try await read(fromTheEnd: 120, covered: 140, then: 60)
        let offset = table.contentOffset.y, old = try XCTUnwrap(height(of: 177))
        try grow(177, to: 3)
        try await wait(1)
        XCTAssertGreaterThan(try XCTUnwrap(height(of: 177)), old + 20, "the row did not grow, so this proves nothing")
        XCTAssertEqual(table.contentOffset.y, offset, accuracy: 2)
    }

    /// The reader rests so far from the end; then only the inset changes, and the list does not move.
    private func read(fromTheEnd distance: CGFloat, covered inset: CGFloat, then other: CGFloat) async throws {
        try await covered(by: inset)
        try await read(at: .end)
        let end = table.adjustedContentInset.top
        table.contentOffset.y = distance - end
        try await wait()
        XCTAssertEqual(table.contentInset.top, inset, "the inset has not stayed, so this proves nothing")
        XCTAssertEqual(table.contentOffset.y, distance - end, accuracy: 0.5, "the list has not stayed, so this proves nothing")
        try await covered(by: other)
        try await wait()
        XCTAssertEqual(table.adjustedContentInset.top - end, other - inset, accuracy: 0.5, "the inset is another, so this proves nothing")
        XCTAssertEqual(table.contentOffset.y, distance - end, accuracy: 0.5, "the list moved with the inset, so this proves nothing")
    }

    private func covered(by inset: CGFloat, line: UInt = #line) async throws {
        cover.bottom = inset
        try await until("the inset \(inset)", line: line) { table.contentInset.top == inset }
    }

    // MARK: The room opened at its first new message, and all of them fit (ios#632)

    /// Late thread cards make the rows taller, and with them the new messages do not fit any more. The list
    /// stands at its end and grows upwards: the first new one goes up to the bar at most, never out.
    func testLateCardsLeaveTheFirstNewMessageOnScreenAtTheEnd() async throws {
        let first = try await opensAtTheFirstNewMessage(fromTheTop: 3)
        let before = try XCTUnwrap(top(of: first))
        var highest = before
        for number in first...180 {
            try grow(number, to: 3)
            try await wait(0.02)
            highest = min(highest, top(of: first) ?? -.infinity)
        }
        try await wait(1)
        XCTAssertGreaterThan(table.contentSize.height, table.bounds.height + 200, "the cards fit, so this proves nothing")
        let after = try XCTUnwrap(top(of: first), "the first new message has left the screen: \(shown())")
        XCTAssertGreaterThanOrEqual(after, bar - 2, "the first new message is under the bar")
        XCTAssertGreaterThanOrEqual(highest, bar - 2, "the first new message was out of sight for a moment")
        XCTAssertLessThanOrEqual(after, before + 2, "the cards moved it down")
    }

    /// The same when all cards come in one update of the timeline, as from the server's list of threads.
    func testCardsInOneUpdateLeaveTheFirstNewMessageOnScreen() async throws {
        let first = try await opensAtTheFirstNewMessage(fromTheTop: 3)
        var lines = short(101...180)
        for number in first...180 { lines[number] = 3 }
        store.show(Array(101...180), lines: lines, block: 101)
        try await until("the rows have grown") { height(of: first).map { $0 > 60 } ?? (top(of: first) == nil) }
        try await wait(1)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(top(of: first), "the first new message has left the screen: \(shown())"), bar - 2)
    }

    /// With their cards the new ones still fit: the end stays, and the newest one stands above the composer.
    func testLateCardsThatFitLeaveTheEnd() async throws {
        let first = try await opensAtTheFirstNewMessage(fromTheTop: 12)
        let end = table.contentOffset.y, old = try XCTUnwrap(height(of: 180))
        try grow(180, to: 3)
        try await until("the row has grown") { height(of: 180) ?? 0 > old + 20 }
        try await wait(1)
        XCTAssertEqual(table.contentOffset.y, end, accuracy: 2)
        XCTAssertNotNil(top(of: first))
    }

    /// New messages come into view at the end as ever, also when they push the first new one out. After that
    /// cards do not bring it back.
    func testNewMessagesStillComeIntoViewAtTheEnd() async throws {
        let first = try await opensAtTheFirstNewMessage(fromTheTop: 3)
        let end = table.contentOffset.y
        for newest in 181...186 {
            store.show(Array(101...newest), lines: short(101...newest), block: 101)
            try await arrived(newest - 100)
            try await wait(0.5)
            XCTAssertEqual(table.contentOffset.y, end, accuracy: 2, "message \(newest) did not come into view")
        }
        XCTAssertLessThan(top(of: first) ?? -.infinity, bar - 2, "the first new one is still there, so this proves nothing")
        let old = try XCTUnwrap(height(of: 184))
        try grow(184, to: 3)
        try await until("the row has grown") { height(of: 184) ?? 0 > old + 20 }
        try await wait(1)
        XCTAssertEqual(table.contentOffset.y, end, accuracy: 2)
    }

    /// The reader has moved the list since, and is back at its end: that stays, whatever the cards do.
    func testAfterTheReadersOwnWayTheEndStays() async throws {
        let first = try await opensAtTheFirstNewMessage(fromTheTop: 3)
        let end = table.contentOffset.y
        table.delegate?.scrollViewWillBeginDragging?(table)
        table.delegate?.scrollViewDidEndDragging?(table, willDecelerate: false)
        try await wait()
        for number in first...180 { try grow(number, to: 3) }
        try await until("the rows have grown") { height(of: 180) ?? 0 > 60 }
        try await wait(1)
        XCTAssertEqual(table.contentOffset.y, end, accuracy: 2, "the list has left its end")
    }

    /// The reader taps the input field: the keyboard takes the room, and the newest message stands above it.
    /// Cards that come then leave it there.
    func testWithTheKeyboardOpenTheEndStays() async throws {
        try await covered(by: 60)
        let first = try await opensAtTheFirstNewMessage(fromTheTop: 3)
        try await covered(by: 380)
        try await wait()
        XCTAssertEqual(table.contentOffset.y, -380, accuracy: 2, "the keyboard covers the newest message")
        XCTAssertLessThan(top(of: first) ?? -.infinity, bar - 2, "the first new one is still there, so this proves nothing")
        let old = try XCTUnwrap(height(of: 178))
        try grow(178, to: 3)
        try await until("the row has grown") { height(of: 178) ?? 0 > old + 20 }
        try await wait(1)
        XCTAssertEqual(table.contentOffset.y, -380, accuracy: 2)
    }

    /// The timeline's visual top: nothing floats over it here.
    private var bar: CGFloat { window.safeAreaInsets.top }

    /// Eighty short messages, and the room opens at the first new one (`ChatReadStart`): so near the end that
    /// the list stands there, with the first new message so many rows from the top. Returns its number.
    private func opensAtTheFirstNewMessage(fromTheTop row: Int) async throws -> Int {
        try await read(at: .end)
        let end = table.contentOffset.y
        let first = try XCTUnwrap(messagesOnScreen().sorted().dropFirst(row - 1).first)
        store.state.timelineState.focussedEvent = .init(eventID: try XCTUnwrap(ChatReadStart.shared.start("$\(first)")), appearance: .immediate)
        try await until("the room has opened there") { store.state.timelineState.focussedEvent?.appearance == .hasAppeared }
        try await wait(1)
        XCTAssertEqual(table.contentOffset.y, end, accuracy: 2, "setup: the list does not stand at its end")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(top(of: first), "setup: the first new message is not on screen"), bar - 2)
        return first
    }

    // MARK: The live timeline takes over (ios#612)

    /// At the end of a timeline around a message the table asks for the live one, from the oldest message on
    /// screen. That one takes its place with rows of its own for the same messages, and no frame shows anything else.
    func testTheLiveTimelineTakesOverWithoutAGap() async throws {
        store.state.timelineState.isLive = false
        try await read(at: .end)
        try await until("the table asks for the live timeline") { !store.liveAsks.isEmpty }
        let oldest = try XCTUnwrap(shown().compactMap { Int($0.dropFirst()) }.min())
        XCTAssertEqual(store.liveAsks.last, "$\(oldest)", "not from the oldest message on screen: \(shown())")
        try await stays(below: 1, "as the live timeline took over") { try await takeOver(from: oldest, to: 180) }
        XCTAssertNotNil(top(of: 180), "the newest message is not on screen: \(shown())")
    }

    /// The reader's own way to the live timeline (a message they send) leaves the first new one: the end stays.
    func testAfterTheReadersWayToTheLiveTimelineTheEndStays() async throws {
        store.state.timelineState.isLive = false
        let first = try await opensAtTheFirstNewMessage(fromTheTop: 3)
        try await takeOver(from: 121, to: 180, byItself: false)
        try await wait(1)
        let end = table.contentOffset.y
        for number in first...180 { try grow(number, to: 3) }
        try await until("the rows have grown") { height(of: 180) ?? 0 > 60 }
        try await wait(1)
        XCTAssertEqual(table.contentOffset.y, end, accuracy: 2, "the list has left its end")
    }

    /// The first new message is held in the live timeline too: the cards come after it has taken over (ios#632).
    func testAfterTheLiveTimelineTookOverLateCardsLeaveTheFirstNewMessageOnScreen() async throws {
        store.state.timelineState.isLive = false
        let first = try await opensAtTheFirstNewMessage(fromTheTop: 3)
        try await takeOver(from: 121, to: 180)
        try await wait(1)
        for number in first...180 {
            try grow(number, to: 3)
            try await wait(0.02)
        }
        try await wait(1)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(top(of: first), "the first new message has left the screen: \(shown())"), bar - 2)
    }

    /// As the view model does it once the live timeline has all that is on screen.
    private func takeOver(from oldest: Int, to newest: Int, byItself: Bool = true) async throws {
        store.timeline = "live-"
        store.state.timelineState.takesOverByItself = byItself
        store.state.timelineState.isLive = true
        store.state.timelineState.focussedEvent = nil
        store.show(Array(oldest...newest), lines: short(oldest...newest), block: oldest, switching: true)
        try await arrived(newest - oldest + 1)
    }

    // MARK: Rows come and go

    /// Older messages load in front of the reader who scrolls back, with the loading row on screen.
    func testOlderMessagesMoveNobody() async throws {
        store.show(Array(101...180), lines: short(101...180), block: 101, switching: true, loading: true)
        try await arrived(81)
        try await scroll(to: .beginning)
        try await stays("as the older ones came") {
            store.show(Array(61...180), lines: short(61...180), block: 61, loading: true)
            try await arrived(121)
        }
        try await stays("as they were measured") { measureAll() }
    }

    /// Around a linked message, newer ones load below the reader. The page after them is asked for before they
    /// are in the list: the loading row stands at the end before and after (ios#615).
    func testNewerMessagesMoveNobodyWhileTheNextOnesLoad() async throws { try await newerMessages(nextLoads: true) }
    /// The loading row goes as they come.
    func testNewerMessagesMoveNobodyAsTheLoadingRowGoes() async throws { try await newerMessages(nextLoads: false) }

    private func newerMessages(nextLoads: Bool) async throws {
        store.state.timelineState.isLive = false
        store.show(Array(101...180), lines: short(101...180), block: 101, switching: true, loadingNewer: true)
        try await arrived(81)
        try await scroll(to: .middle)
        try await stays("as the newer ones came") {
            store.show(Array(101...190), lines: short(101...190), block: 101, loadingNewer: nextLoads)
            try await arrived(nextLoads ? 91 : 90)
        }
        try await stays("as they were measured") { measureAll() }
    }

    /// Messages below the reader vanish (deleted, or their sender is blocked).
    func testMessagesThatVanishBelowMoveNobody() async throws {
        try await read(at: .middle)
        let first = try place().number
        try await stays("as they vanished") {
            let left = (101...180).filter { ![first + 2, first + 3, 178].contains($0) }
            store.show(left, lines: short(101...180), block: 101)
            try await arrived(77)
        }
        try await stays("as the rest was measured") { measureAll() }
    }

    /// The reader's top message itself vanishes: the next one keeps its place.
    func testTheNextMessageStaysWhenTheTopOneVanishes() async throws {
        try await read(at: .middle)
        let first = try place().number
        let next = first + 1, before = try XCTUnwrap(top(of: next))
        store.show((101...180).filter { $0 != first && $0 != first + 4 }, lines: short(101...180), block: 101)
        try await arrived(78)
        try await wait(1)
        XCTAssertEqual(try XCTUnwrap(top(of: next), "the next message is gone"), before, accuracy: 2)
        measureAll()
        try await wait(1)
        XCTAssertEqual(try XCTUnwrap(top(of: next), "the next message is gone"), before, accuracy: 2)
    }

    // MARK: A conversation of two

    /// The yes to the request is a line in the middle, not a message with a name. It has an event of its own
    /// and stays where it is as others load, so it holds the reader's place like any message.
    func testTheYesToARequestHoldsThePlace() async throws {
        try await conversation()
        // The request, its first message, just off the screen.
        table.contentOffset.y -= try XCTUnwrap(height(of: 101))
        try await wait()
        let first = try place().number
        XCTAssertEqual(first, 102, "the yes is not the first on screen, so this proves nothing")
        let old = try XCTUnwrap(height(of: 105))
        try await stays("as a row grew") {
            try grow(105, to: 15)
            try await until("the row has grown") { height(of: 105) ?? 0 > old + 200 }
        }
        try await stays("as two messages came") {
            store.show(Array(101...182), lines: short(101...182).merging([105: 15]) { $1 }, block: 103, yes: 102)
            try await arrived(82)
        }
        try await stays("as they were measured") { measureAll() }
    }

    /// The app learns only after the messages that this is a conversation: the yes, until then somebody's
    /// text with a name, becomes its line and has another height.
    func testTheYesThatBecomesItsLineMovesNobody() async throws {
        try await conversation(isKnown: false)
        let old = try XCTUnwrap(height(of: 102))
        XCTAssertEqual(try place().number, 101)
        try await stays("as the yes became a line") {
            know()
            try await until("the yes is a line") { abs((height(of: 102) ?? old) - old) > 10 }
        }
    }

    /// The way back ends at the request: the loading row above the reader goes as the first messages come.
    func testTheStartOfAConversationMovesNobody() async throws {
        try beAConversation()
        addTeardownBlock { @MainActor in ChatConversations.shared.reset() }
        know()
        store.show(Array(103...180), lines: short(103...180), block: 103, switching: true, loading: true)
        try await arrived(79)
        try await scroll(to: .beginning)
        try await stays("as the request came") {
            store.show(Array(101...180), lines: short(101...180), block: 103, yes: 102)
            try await arrived(80)
        }
        try await stays("as it was measured") { measureAll() }
    }

    /// The reader at the start of a conversation: the request (101), the yes (102), and 78 messages.
    private func conversation(isKnown: Bool = true) async throws {
        try beAConversation()
        addTeardownBlock { @MainActor in ChatConversations.shared.reset() }
        if isKnown { know() }
        store.show(Array(101...180), lines: short(101...180), block: 103, yes: 102, switching: true)
        try await arrived(80)
        try await scroll(to: .beginning)
    }

    private func know() {
        ChatConversations.shared.set(["!place:example.org": .init(name: "Anna", isWritable: true, theirYes: "Anna hat deine Anfrage angenommen.\nIhr könnt euch jetzt schreiben.",
                                                                  myYes: "", yesID: "$102")])
    }

    /// The yes is one by its event's content, as the timeline's factory finds it.
    private func beAConversation() throws {
        let json = #"{"content":{"msgtype":"m.emote","body":"hat deine Anfrage angenommen.","de.iphoneblog.dm_accepted":true}}"#
        try XCTSkipUnless(ChatConversations.isYes(json: json), "built without direct messages")
        let item = EventTimelineItem(isRemote: true, eventOrTransactionId: .eventId(eventId: "$102"), sender: "@anna:example.org", senderProfile: .pending,
                                     forwarder: nil, forwarderProfile: nil, isOwn: false, isEditable: false, content: .callInvite, reactions: [],
                                     eventTypeRaw: nil, timestamp: 0, localSendState: nil, editSendState: nil, redactionSendState: nil,
                                     redactionReason: nil, localCreatedAt: nil, readReceipts: [:], origin: nil, canBeRepliedTo: true, lazyProvider: Source(json))
        ChatConversations.note(EventTimelineItemProxy(item: item, uniqueID: .init("row-102")))
        XCTAssertTrue(ChatConversations.isYes("$102", in: "!place:example.org"))
    }

    private final class Source: LazyTimelineItemProvider, @unchecked Sendable {
        private let json: String

        init(_ json: String) {
            self.json = json
            super.init(noHandle: .init())
        }

        required init(unsafeFromHandle handle: UInt64) { fatalError("not from the SDK") }

        override func debugInfo() -> EventTimelineItemDebugInfo { .init(model: "", originalJson: json, latestEditJson: nil) }
    }

    // MARK: Nothing pulls the reader back

    /// Moved without a finger right after a row grew (VoiceOver, a keyboard): that is the new place.
    func testAMoveRightAfterAChangeStays() async throws {
        try await read(at: .middle)
        let number = try place().number + 4
        try grow(number - 1, to: 15)
        try await wait(0.1)
        let before = try XCTUnwrap(top(of: number))
        table.contentOffset.y -= 120
        try await wait(1)
        XCTAssertEqual(try XCTUnwrap(top(of: number), "the message is gone"), before - 120, accuracy: 2)
    }

    /// The same with a move onto rows the table has not measured since the last update.
    func testAMoveOntoRowsNotMeasuredYetStays() async throws {
        try await read(at: .middle)
        var lines = short(101...180)
        for number in 101...180 { lines[number] = 3 }
        store.show(Array(101...180), lines: lines, block: 101, loading: true)
        try await arrived(81)
        try await wait()
        let number = try XCTUnwrap(messagesOnScreen().sorted().dropLast(2).last), before = try XCTUnwrap(top(of: number))
        table.contentOffset.y -= 300
        try await wait(1)
        XCTAssertEqual(try XCTUnwrap(top(of: number), "the message is gone"), before - 300, accuracy: 2)
    }

    /// VoiceOver asks where the rows are, which measures them, and moves the list by what it hears, in
    /// one turn: the message stands where it was sent to.
    func testAMoveRightAfterTheRowsWereMeasuredStays() async throws {
        try await read(at: .middle)
        var lines = short(101...180)
        for number in 101...180 { lines[number] = 3 }
        store.show(Array(101...180), lines: lines, block: 101, loading: true)
        try await arrived(81)
        try await wait()
        let number = try XCTUnwrap(messagesOnScreen().max()) + 6, path = IndexPath(row: 180 - number, section: 1)
        let old = table.contentOffset.y, before = table.rectForRow(at: path).maxY
        for row in 0..<81 { _ = table.rectForRow(at: IndexPath(row: row, section: 1)) }
        let goal = table.rectForRow(at: path).maxY - table.bounds.height / 2
        XCTAssertGreaterThan(table.rectForRow(at: path).maxY - before, 100, "no row was measured, so this proves nothing")
        XCTAssertGreaterThan(abs(goal - old), 100, "no move, so this proves nothing")
        table.contentOffset.y = goal
        try await wait(1)
        XCTAssertEqual(try XCTUnwrap(top(of: number), "the message is gone"), table.convert(table.bounds, to: window).midY, accuracy: 2)
    }

    /// A row grows and in the same moment the list is sent to another message: it arrives.
    func testAJumpRightAfterAChangeArrives() async throws {
        try await read(at: .middle)
        try grow(try place().number + 3, to: 15)
        store.state.timelineState.focussedEvent = .init(eventID: "$120", appearance: .animated)
        try await until("the jump has landed") { store.state.timelineState.focussedEvent?.appearance == .hasAppeared && top(of: 120) != nil }
        try await wait(2.5)
        XCTAssertEqual(try XCTUnwrap(top(of: 120), "the message is gone"), window.bounds.midY, accuracy: 80)
    }

    // MARK: Where the reader stands

    private enum Spot { case beginning, middle, end }

    private func short(_ messages: ClosedRange<Int>) -> [Int: Int] { Dictionary(uniqueKeysWithValues: messages.map { ($0, 1) }) }

    /// Eighty short messages of one sender, all measured, and the reader at the spot.
    private func read(at spot: Spot) async throws {
        store.show(Array(101...180), lines: short(101...180), block: 101, switching: true)
        try await arrived(80)
        try await scroll(to: spot)
    }

    private func scroll(to spot: Spot) async throws {
        try await wait()
        measureAll()
        if spot != .end {
            let highest = table.contentSize.height - table.bounds.height + table.adjustedContentInset.bottom
            let goal = spot == .beginning ? highest : highest / 2
            for part in 1...8 {
                table.contentOffset.y = goal * CGFloat(part) / 8
                table.layoutIfNeeded()
            }
        }
        try await wait(1)
    }

    private func messagesOnScreen() -> [Int] {
        shown().compactMap { Int($0.dropFirst()) }.filter { number in
            top(of: number).map { $0 >= window.safeAreaInsets.top - 1 && $0 < window.bounds.height - 60 } ?? false
        }
    }

    /// The first message from the screen's top that starts on it.
    private func place(below: Int = 0) throws -> (number: Int, top: CGFloat) {
        let tops = messagesOnScreen().compactMap { number in top(of: number).map { (number, $0) } }
        return try XCTUnwrap(tops.sorted { $0.1 < $1.1 }.dropFirst(below).first)
    }

    private func height(of number: Int) -> CGFloat? {
        table.layoutIfNeeded()
        return table.visibleCells.first { ($0 as? TimelineItemCell)?.item?.identifier.eventID == "$\(number)" }?.bounds.height
    }

    /// The row's message changes in place, as a loaded picture or a thread card does.
    private func grow(_ number: Int, to lines: Int) throws {
        let row = try XCTUnwrap(store.state.timelineState.itemsDictionary.values.first { $0.identifier.eventID == "$\(number)" })
        guard case .text(let item) = row.type else { return XCTFail("no text") }
        row.type = .text(TextRoomTimelineItem(id: item.id, timestamp: item.timestamp, isOutgoing: false, isEditable: false,
                                              canBeRepliedTo: true, sender: item.sender,
                                              content: .init(body: "Nachricht \(number)" + (1..<lines).map { "\nZeile \($0)" }.joined())))
    }
}
