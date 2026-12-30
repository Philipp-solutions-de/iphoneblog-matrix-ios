@testable import IBChatKit
import MatrixRustSDK
import SwiftUI
import UIKit
import XCTest

/// When a room says that it shows no message (hub#251): the rule, and what goes in the log.
final class EmptyRoomRuleTests: XCTestCase {
    private func verdict(_ change: (inout ChatEmptyRoom.Look) -> Void) -> ChatEmptyRoom.Verdict {
        var look = ChatEmptyRoom.Look()
        look.messages = 40
        change(&look)
        return ChatEmptyRoom.verdict(look)
    }

    func testMessagesHeldAndNoneSeen() {
        XCTAssertEqual(verdict { _ in }, .showsNothing)
        XCTAssertEqual(verdict { $0.startReached = true }, .showsNothing)
        XCTAssertEqual(verdict { $0.isLive = false }, .showsNothing)
    }

    func testAMessageInSightIsEnough() {
        XCTAssertEqual(verdict { $0.showsMessage = true }, .showsMessages)
        XCTAssertEqual(verdict { $0.showsMessage = true; $0.showsLoading = true }, .showsMessages)
    }

    func testNothingIsSaidWhileItLoadsOrMoves() {
        XCTAssertEqual(verdict { $0.showsLoading = true }, .notYet)
        XCTAssertEqual(verdict { $0.showsLoading = true; $0.messages = 0 }, .notYet)
        XCTAssertEqual(verdict { $0.isMoving = true }, .notYet)
        XCTAssertEqual(verdict { $0.isInFront = false }, .notYet)
        XCTAssertEqual(verdict { $0.isCovered = true }, .notYet)
    }

    /// "The start is reached" alone does not say that nobody wrote.
    func testOnlyARoomWithoutAnyMessageIsEmpty() {
        XCTAssertEqual(verdict { $0.messages = 0; $0.startReached = true }, .isEmpty)
        XCTAssertEqual(verdict { $0.messages = 0; $0.startReached = true; $0.knowsMessage = true }, .showsNothing)
        XCTAssertEqual(verdict { $0.messages = 0 }, .showsNothing)
        XCTAssertEqual(verdict { $0.messages = 0; $0.startReached = true; $0.isLive = false }, .showsNothing)
    }

    /// The room list's latest event is the reader's own way in, in a room where nobody has written.
    func testAWayIntoTheRoomIsNoMessage() {
        func latest(_ content: TimelineItemContent) -> LatestEventValue {
            .remote(timestamp: 1_800_000_000_000, sender: "@anna:example.org", isOwn: true, profile: .pending, content: content)
        }
        XCTAssertFalse(ChatEmptyRoomWatch.isMessage(.none))
        XCTAssertFalse(ChatEmptyRoomWatch.isMessage(latest(.roomMembership(userId: "@anna:example.org", userDisplayName: nil, change: .joined, reason: nil))))
        XCTAssertTrue(ChatEmptyRoomWatch.isMessage(latest(.msgLike(content: .init(kind: .redacted, inReplyTo: nil, threadRoot: nil, threadSummary: nil)))))
    }

    func testAJoinTheMarksKnowIsNoMessage() {
        let join = ChatNews.Post(id: "$join", sender: "@anna:example.org", date: .now, kind: .other)
        let message = ChatNews.Post(id: "$message", sender: "@anna:example.org", date: .now)
        XCTAssertFalse(ChatEmptyRoomWatch.holdsMessage(.init(id: "!room", joined: nil)))
        XCTAssertFalse(ChatEmptyRoomWatch.holdsMessage(.init(id: "!room", posts: [join], joined: nil)))
        XCTAssertTrue(ChatEmptyRoomWatch.holdsMessage(.init(id: "!room", posts: [join, message], joined: nil)))
        XCTAssertTrue(ChatEmptyRoomWatch.holdsMessage(.init(id: "!room", threads: [.init(root: "$message", replies: [])], joined: nil)))
    }

    /// "Neu laden" goes to a message of the room itself.
    func testTheNewestMessageOfTheRoom() throws {
        func event(_ id: String, _ content: [String: Any] = [:], unsigned: [String: Any] = [:]) -> [String: Any] {
            ["event_id": id, "content": content, "unsigned": unsigned]
        }
        let chunk = [
            event("$reply", ["m.relates_to": ["rel_type": "m.thread", "event_id": "$x"]]), event("$edit", ["m.relates_to": ["rel_type": "m.replace"]]),
            event("$gone", unsigned: ["redacted_because": ["event_id": "$y"]]), event("$quote", ["m.relates_to": ["m.in_reply_to": ["event_id": "$x"]]]), event("$old"),
        ]
        XCTAssertEqual(ChatEmptyRoomWatch.newest(in: try JSONSerialization.data(withJSONObject: ["chunk": chunk])), "$quote")
        XCTAssertNil(ChatEmptyRoomWatch.newest(in: try JSONSerialization.data(withJSONObject: ["chunk": []])))
    }
}

/// A room's own list in its SwiftUI wrapper: what it says, and what it writes down.
@MainActor
final class EmptyRoomTests: XCTestCase {
    /// One for each test: a notice belongs to its room.
    private let room = "!leer-\(UUID().uuidString):example.org"
    /// Five seconds of rest, half a second to make sure, and some for a busy Mac.
    private static let enough = 12.0

    private final class Store: TimelineViewModelType {
        override func process(viewAction: TimelineViewAction) {
            if case .hasSwitchedTimeline = viewAction { state.timelineState.isSwitchingTimelines = false }
        }

        func show(_ messages: Int, loading: Bool = false) {
            var rows: [RoomTimelineItemProtocol] = (0..<messages).map { number in
                TextRoomTimelineItem(id: .event(uniqueID: .init("row-\(number)"), eventOrTransactionID: .eventID("$geheim\(number)")),
                                     timestamp: Date(timeIntervalSince1970: 1_800_000_000 + Double(number)), isOutgoing: false,
                                     isEditable: false, canBeRepliedTo: true, sender: .init(id: "@anna:example.org"),
                                     content: .init(body: "Nachricht \(number)"))
            }
            // The SDK's line "Dies ist der Anfang von …".
            if messages == 0, !loading { rows = [TimelineStartRoomTimelineItem(name: "Leer")] }
            if loading { rows.insert(PaginationIndicatorRoomTimelineItem(position: .start), at: 0) }
            state.timelineState.itemsDictionary = .init(uniqueKeysWithValues: rows.map { ($0.id.uniqueID, .init(item: $0, groupStyle: .single)) })
        }
    }

    private struct NoEmoji: EmojiProviderProtocol {
        func categories(searchString: String?) async -> [EmojiCategory] { [] }
        func frequentlyUsedSystemEmojis() -> [String] { [] }
        func markEmojiAsFrequentlyUsed(_ emoji: String) { }
    }

    private struct Timeline: View {
        let context: TimelineViewModel.Context
        var body: some View {
            TimelineViewRepresentable().environmentObject(context)
                .overlay { ChatEmptyRoomNotice(roomID: context.viewState.roomID) } // as in ChatScreens
        }
    }

    private var window: UIWindow!
    private var store: Store!
    private var table: UITableView!
    private var notice: ChatEmptyRooms.Notice? { ChatEmptyRooms.shared.notices[room] }

    /// - Parameter backward: whether older messages can still come.
    private func open(_ messages: Int, backward: PaginationState, loading: Bool = false) async throws {
        let map = MapTilerConfiguration(baseURL: try XCTUnwrap(URL(string: "https://example.org")), apiKey: nil, lightStyleID: "", darkStyleID: "")
        store = Store(initialViewState: TimelineViewState(timelineKind: .live, allowedGalleryItemTypes: nil, roomID: room,
                                                          timelineState: TimelineState(), ownUserID: "@me:example.org",
                                                          hideTimelineMedia: false, isViewSourceEnabled: false, areThreadsEnabled: true,
                                                          linkPreviewsEnabled: false, jumpToReadMarkerEnabled: false, hasPredecessor: false,
                                                          emojiProvider: NoEmoji(), mapTilerConfiguration: map,
                                                          bindings: .init(reactionsCollapsed: [:])))
        store.state.timelineState.paginationState = .init(backward: backward, forward: .endReached)
        store.show(messages, loading: loading)
        window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = UIHostingController(rootView: Timeline(context: store.context))
        window.isHidden = false
        func find(_ view: UIView) -> UITableView? { view as? UITableView ?? view.subviews.lazy.compactMap(find).first }
        let came = await until(10) { find(window) != nil }
        XCTAssertTrue(came, "no table")
        table = try XCTUnwrap(find(window))
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        store = nil
        table = nil
        try await super.tearDown()
    }

    private func until(_ seconds: Double, _ isThere: () -> Bool) async -> Bool {
        let start = ContinuousClock.now
        while !isThere() {
            // Signed in from an earlier UI test, the app starts its session meanwhile, and its router says that
            // this room is not in front.
            ChatKitAccount.end()
            guard start.duration(to: .now) < .seconds(seconds) else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    /// The rows are there and the list stands elsewhere: it says so, writes it down, and "Neu laden" helps.
    func testAListAwayFromItsMessages() async throws {
        try await open(40, backward: .endReached)
        let before = ChatDisplayLog.shared.lines.count
        table.contentOffset.y = table.contentSize.height + 5000
        let isSaid = await until(Self.enough) { notice == .showsNothing }
        XCTAssertTrue(isSaid, "the room shows nothing and does not say so; offset \(table.contentOffset.y)")
        let line = try XCTUnwrap(ChatDisplayLog.shared.lines.last)
        XCTAssertTrue(line.contains("Raum zeigt keine Nachrichten") && line.contains("davon Nachrichten 40"), line)
        for secret in ["geheim", "leer-", "example", "anna", "Nachricht 3", "!", "@", "$"] { XCTAssertFalse(line.contains(secret), "\(secret) in: \(line)") }

        ChatEmptyRooms.shared.reload(room)
        let isGone = await until(5) { notice == nil }
        XCTAssertTrue(isGone, "Neu laden did not help")
        XCTAssertEqual(table.contentOffset.y, -max(1, table.contentInset.top), accuracy: 2)
        let since = Array(ChatDisplayLog.shared.lines.suffix(2))
        XCTAssertTrue(since[0].contains("Neu laden getippt") && since[1].contains("neu ausgelegt hat geholfen"), "\(since)")
        XCTAssertGreaterThan(ChatDisplayLog.shared.lines.count, min(before, ChatDisplayLog.limit - 3))
    }

    /// The rows stand where they should and nothing of them is on the picture. The notice stands over what
    /// covers them, and is no message itself.
    func testRowsThatAreNotDrawn() async throws {
        try await open(40, backward: .endReached)
        let cover = UIView(frame: window.bounds)
        cover.backgroundColor = .white
        try XCTUnwrap(table.superview).addSubview(cover)
        let isSaid = await until(Self.enough) { notice == .showsNothing }
        XCTAssertTrue(isSaid, "nothing is drawn, and the room does not say so")
        let isTakenBack = await until(3) { notice != .showsNothing }
        XCTAssertFalse(isTakenBack, "the notice took itself for a message")
        // Laid out anew, and still covered: that did not help.
        ChatEmptyRooms.shared.reload(room)
        let hasTried = await until(20) { ChatDisplayLog.shared.lines.last?.contains("hat nicht geholfen") == true && notice == .showsNothing }
        XCTAssertTrue(hasTried, "\(ChatDisplayLog.shared.lines.last ?? "")")
        cover.removeFromSuperview()
        let isGone = await until(5) { notice == nil }
        XCTAssertTrue(isGone, "the messages are back, and the notice stays")
        XCTAssertTrue(ChatDisplayLog.shared.lines.last?.contains("von allein wieder da") == true, "\(ChatDisplayLog.shared.lines.last ?? "")")
    }

    func testNobodyHasWritten() async throws {
        try await open(0, backward: .endReached)
        let isSaid = await until(Self.enough) { notice == .isEmpty }
        XCTAssertTrue(isSaid, "\(String(describing: notice))")
    }

    // MARK: Where nothing is said

    func testNothingIsSaidOverMessages() async throws {
        try await open(40, backward: .endReached)
        let isSaid = await until(Self.enough) { notice != nil }
        XCTAssertFalse(isSaid, "\(String(describing: notice))")
    }

    /// The first page takes its time: the sign turns, for as long as it takes. Then the messages come.
    func testNothingIsSaidWhileTheFirstPageLoads() async throws {
        try await open(0, backward: .paginating, loading: true)
        let isSaid = await until(Self.enough) { notice != nil }
        XCTAssertFalse(isSaid, "\(String(describing: notice)) while it loads")
        store.show(40)
        let isSaidLater = await until(Self.enough) { notice != nil }
        XCTAssertFalse(isSaidLater, "\(String(describing: notice)) after it loaded")
    }

    /// Without a network the older messages do not come; those the device has are there.
    func testNothingIsSaidOfflineOverMessages() async throws {
        ChatKitNetwork.isOffline.send(true)
        defer { ChatKitNetwork.isOffline.send(false) }
        try await open(3, backward: .idle, loading: true)
        let isSaid = await until(Self.enough) { notice != nil }
        XCTAssertFalse(isSaid, "\(String(describing: notice))")
    }
}

/// The log's file: the newest fifty lines, there again after a start.
@MainActor
final class DisplayLogTests: XCTestCase {
    func testItKeepsTheNewestLines() throws {
        let file = URL.temporaryDirectory.appendingPathComponent("log-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        let log = ChatDisplayLog(file: file)
        XCTAssertTrue(log.lines.isEmpty)
        for number in 1...60 { log.add("Zeile \(number)\nzwei", ChatListNumbers()) }
        XCTAssertEqual(log.lines.count, 50)
        XCTAssertTrue(log.lines[0].contains("; Zeile 11 zwei; am Ende des Raums;"), log.lines[0])
        XCTAssertTrue(log.lines[49].contains("App ") && log.lines[49].contains("iOS ") && log.lines[49].contains("Schrift "), log.lines[49])
        XCTAssertEqual(ChatDisplayLog(file: file).lines, log.lines)
    }

    /// With "Transparenz reduzieren" on, the messages were covered: each line says how it stood just then.
    func testItSaysWhetherTransparencyIsReduced() {
        let file = URL.temporaryDirectory.appendingPathComponent("log-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        var isReduced = false
        let log = ChatDisplayLog(file: file, reducesTransparency: { isReduced })
        log.add("aus")
        isReduced = true
        log.add("an")
        XCTAssertTrue(log.lines[0].hasSuffix("; Transparenz reduziert: nein"), log.lines[0])
        XCTAssertTrue(log.lines[1].hasSuffix("; Transparenz reduziert: ja"), log.lines[1])
    }

    func testNumbersThatAreNone() {
        var numbers = ChatListNumbers()
        numbers.contentHeight = .infinity
        numbers.offset = .nan
        XCTAssertTrue(numbers.text.contains("Höhe ?, Stand ?"), numbers.text)
    }
}
