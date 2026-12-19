// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import Combine
import MatrixRustSDK
import XCTest
@testable import iphoneblog

/// #two's provider (OwnChatScreens) for threads: Für dich, read state, names, bots and the
/// openThread hook go through OwnThreads' store, with the same rules as tab "one".
@MainActor
final class OwnChatScreensThreadsTests: XCTestCase {
    private let me = "@alex:iphoneblog.de"
    private let bea = "@bea:iphoneblog.de"
    private var defaults: UserDefaults!
    private var suite: String!
    private var store: OwnThreadsStore!
    private var readState: ReadState!
    private let screens = OwnChatScreens()

    override func setUp() {
        suite = "own-chat-screens-threads.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        OwnThreads.reset()
        OwnThreads.setNames([:])
        OwnThreads.setBots([])
        readState = ReadState(defaults: defaults)
        store = OwnThreadsStore(client: nil, ownUserID: me, readState: readState)
        OwnThreads.use(store)
    }

    override func tearDown() {
        OwnThreads.reset()
        OwnThreads.setNames([:])
        OwnThreads.setBots([])
        OwnThreads.nameLoader = nil
        defaults.removePersistentDomain(forName: suite)
    }

    private func event(_ id: String, _ sender: String, at seconds: TimeInterval) -> OwnThreadSource.Event {
        .init(eventID: id, senderID: sender, senderName: sender == me ? "Alex" : "Bea", isOwn: sender == me,
              time: Date(timeIntervalSince1970: seconds), preview: OwnThreadPreview(text: id, mentions: []))
    }

    private func source(_ root: OwnThreadSource.Event, _ latest: OwnThreadSource.Event?) -> OwnThreadSource {
        .init(roomID: "!a:x", roomName: "allgemein", isDirect: false, root: root, latest: latest, replies: latest == nil ? 0 : 1)
    }

    /// Mine (started), Bea's that I am not in, and Bea's named one.
    private func fill() {
        store.apply([source(event("$mine", me, at: 100), event("$r1", bea, at: 300)),
                     source(event("$other", bea, at: 50), event("$r2", bea, at: 400)),
                     source(event("$named", bea, at: 60), event("$r3", bea, at: 500))],
                    participated: [:])
    }

    private func latest(_ publisher: AnyPublisher<[InvolvedThread], Never>) -> [InvolvedThread] {
        var value: [InvolvedThread] = []
        let watch = publisher.sink { value = $0 }
        watch.cancel()
        return value
    }

    func testInvolvedThreadsAreYoursNewestFirstWithUnreadState() {
        fill()
        let involved = latest(screens.involvedThreads())
        XCTAssertEqual(involved.map(\.rootEventID), ["$mine"])
        XCTAssertEqual(involved.map(\.isUnread), [true])
        XCTAssertEqual(involved.first?.replies, 1)
    }

    func testNamedThreadJoinsTheListButNotFuerDichOrTheCount() {
        fill()
        screens.setThreadNames(["!a:x|$named": "Bugs in 1.0"])
        XCTAssertEqual(store.entries.map(\.rootEventID), ["$named", "$mine"])
        XCTAssertEqual(store.name(roomID: "!a:x", rootEventID: "$named"), "Bugs in 1.0")
        XCTAssertEqual(latest(screens.involvedThreads()).map(\.rootEventID), ["$mine"])
        XCTAssertEqual(store.unreadCount, 1, "a named thread I never wrote in is never unread")
    }

    /// Only a receipt reads a thread (ReadState, ios#412), as in tab "one".
    func testAReceiptClearsTheNews() {
        fill()
        let thread = latest(screens.involvedThreads())[0]
        screens.markThreadsSeen([thread])
        XCTAssertEqual(store.unreadCount, 1, "marking seen on this device alone reads nothing")
        readState.sending(roomID: thread.roomID, root: thread.rootEventID, upTo: thread.lastActivity)
        XCTAssertEqual(store.unreadCount, 0)
        XCTAssertEqual(latest(screens.involvedThreads()).map(\.isUnread), [false])
    }

    func testBotsReachRowsAndThreads() {
        screens.setBots(["@blog:iphoneblog.de"])
        XCTAssertTrue(OwnThreads.isBot("@blog:iphoneblog.de"))
        XCTAssertEqual(store.bots, ["@blog:iphoneblog.de"])
        XCTAssertEqual(OwnChatStyle.shared.bots, ["@blog:iphoneblog.de"])
    }

    func testNamesSetBeforeTheStoreCarryOver() {
        OwnThreads.reset()
        screens.setThreadNames(["!a:x|$t": "Vorher"])
        let later = OwnThreadsStore(client: nil, ownUserID: me, readState: readState)
        OwnThreads.use(later)
        XCTAssertEqual(later.name(roomID: "!a:x", rootEventID: "$t"), "Vorher")
    }

    func testResetEndsTheThreads() {
        fill()
        screens.reset()
        XCTAssertNil(OwnThreads.store)
        XCTAssertEqual(latest(screens.involvedThreads()), [])
    }

    func testOpenThreadHookAsksForTheNameAndOpensThroughTheHost() {
        var asked: [String] = []
        OwnThreads.nameLoader = { room, root in asked.append(room + "|" + root) }
        let host = HostSpy()
        OwnChatScreens.openThread(roomID: "!a:x", rootEventID: "$t", host: host)
        XCTAssertEqual(asked, ["!a:x|$t"])
        XCTAssertEqual(host.opened, ["!a:x|$t"])
    }

    func testThreadScreenOpensWithTheStartPost() {
        // A thread of normal length (up to three pages) opens at its start post.
        XCTAssertEqual(OwnThreadScreen.openingPages, 3)
        XCTAssertEqual(OwnThreadsStyle.replyPlaceholder, "Antworten…")
    }
}

/// Only `openThread` matters here; nothing else is called.
@MainActor
private final class HostSpy: ChatHost {
    var opened: [String] = []
    var client: Client { fatalError("not used") }
    var userID: String { "@alex:iphoneblog.de" }
    var roomListService: RoomListService { fatalError("not used") }
    func openThread(roomID: String, rootEventID: String) { opened.append(roomID + "|" + rootEventID) }
    func openUser(userID: String) {}
    func shareContact(userID: String) {}
    func openRoom(roomID: String) {}
    func openURL(_ url: URL) {}
    func showMessage(_ text: String) {}
    func reportMessage(roomID: String, eventID: String) {}
    func offersGIFs(roomID: String) -> Bool { false }
    func isTextOnly(roomID: String) -> Bool { false }
    func isDiscussionRoom(roomID: String) -> Bool { false }
    func discussionParticipants(roomID: String, rootEventID: String) async -> Set<String> { [] }
    func pickGIF(roomID: String, send: @escaping @MainActor (String, Int?, Int?, Int?) -> Void) {}
    func gifNeedsTags(sha256: String) async -> Bool { false }
    func tagGIF(sha256: String, tags: [String]) async {}
    func parseGIFTags(_ text: String) -> (tags: [String], problem: String?) { ([], nil) }
    func erasedReplies(roomID: String, rootEventID: String) async -> [DeletedAccounts.Tombstone] { [] }
    func didSee(roomID: String, threadRootEventID: String?, eventID: String, isPrivate: Bool) {}
    func isOnScreen(roomID: String, threadRootEventID: String?) -> Bool { false }
    func loadThreadName(roomID: String, rootEventID: String) {}
    func mayRenameThread(roomID: String, rootEventID: String) async -> Bool { false }
    func renameThread(roomID: String, rootEventID: String, to name: String) async throws {}
    func markThread(roomID: String, rootEventID: String, marked: Bool) {}
    func refreshThreadMarks() {}
    func followThread(roomID: String, rootEventID: String, on: Bool) {}
}

#endif
