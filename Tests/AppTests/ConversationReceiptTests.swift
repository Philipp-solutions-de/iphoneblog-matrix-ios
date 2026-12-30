import IBChatKit
import MatrixRustSDK
import XCTest
@testable import iphoneblog

/// Nobody sees when a conversation of two was read (hub#234): one test per way of reading, each
/// down to the receipt that goes out. The ways that need the server are in DirectMessagesUITests.
@MainActor
final class ConversationReceiptTests: XCTestCase {
    private struct Offline: Error { }

    private let me = "@me:x", talk = "!talk:x", one = "!one:x"
    private var defaults = UserDefaults(suiteName: "ConversationReceiptTests")! // swiftlint:disable:this force_unwrapping
    private lazy var state = ReadState(defaults: defaults)
    private lazy var store = ChatNewsStore(around: .init(readUpTo: { [unowned self] in state.readUpTo(roomID: $0, scope: $1) },
                                                         steps: { nil }, isRoomMarked: { _ in false }, markedThreads: { _ in [] }))
    private var sent: [String] = []
    private var isOffline = false
    private var before: (Set<String>, Set<String>) = ([], [])

    override func setUp() async throws {
        defaults.removePersistentDomain(forName: "ConversationReceiptTests")
        state.signIn(userID: me, receipts: { _, _ in [] }, eventTime: { _, _ in nil })
        before = (SharedStorage.conversations, SharedStorage.sharedRooms)
        SharedStorage.conversations = [talk]
        SharedStorage.sharedRooms = [one]
    }

    override func tearDown() async throws { (SharedStorage.conversations, SharedStorage.sharedRooms) = before }

    /// The app's sender, with ChatSession.send's rule at its end.
    private func sender() -> ReadSender {
        ReadSender(userID: me, store: store, state: state, defaults: defaults, send: { [unowned self] roomID, receipt, isPrivate in
            if isOffline { throw Offline() }
            let thread: ReceiptThread = switch receipt.scope {
            case .main: .main
            case .unthreaded: .unthreaded
            case .thread(let root): .thread(threadRootEventId: root)
            }
            let rule = ReceiptRule.receipt(in: roomID, thread: thread, isPrivate: isPrivate)
            sent.append("\(receipt.eventID) \(rule.type) \(rule.thread)")
        }, isRefused: { _ in false }, clearRoomMark: { _ in }, clearThreadMark: { _, _ in })
    }

    /// The timeline says "public": it does not know better before the room is recognised.
    func testSeenOnScreen() async {
        await sender().read(.seen("$1", root: nil), roomID: talk, date: Date(timeIntervalSince1970: 1), isPrivate: false)
        XCTAssertEqual(sent, ["$1 readPrivate unthreaded"])
    }

    /// "Als gelesen markieren", Stumm and off Stumm: `readConversation`, which asks for no kind.
    func testReadFromAMenuOrByAStep() async {
        await sender().read(.seen("$2", root: nil), roomID: talk, date: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(sent, ["$2 readPrivate unthreaded"])
    }

    /// No network: written down, and still private when it goes out later, after a restart too.
    func testSentLater() async {
        isOffline = true
        await sender().read(.seen("$3", root: nil), roomID: talk, date: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(sent, [])
        isOffline = false
        let waits = await sender().sendWaiting()
        XCTAssertFalse(waits)
        XCTAssertEqual(sent, ["$3 readPrivate unthreaded"])
    }

    /// "Alle gelesen" and a row's "Als gelesen markieren" in "Für dich".
    func testAlleGelesen() {
        func note(_ id: String, _ room: String) -> MentionsModel.Mention {
            .init(id: id, roomID: room, place: .room(roomID: room, name: nil), senderID: "@rico:x", senderName: "Rico", body: "x",
                  date: Date(timeIntervalSince1970: 1), threadRoot: nil, unread: true, highlight: false)
        }
        let receipts = MentionsModel.receipts(for: [note("$1", talk), note("$2", one), note("$3", "!new:x")],
                                              isConversation: SharedStorage.conversations.contains, isPrivate: { ReceiptRule.isPrivate($0) })
        let kinds = Dictionary(uniqueKeysWithValues: receipts.map { ($0.roomID, $0.path.contains("/receipt/m.read.private/")) })
        XCTAssertEqual(kinds, [talk: true, one: false, "!new:x": true])
    }

    /// "Gelesen" and an answer under a push ask the rule without a kind of their own.
    func testAPushsButton() {
        let rule = ReceiptRule.receipt(in: talk, thread: .thread(threadRootEventId: "$t"))
        XCTAssertEqual(rule.type, .readPrivate)
        XCTAssertEqual(rule.thread, .unthreaded)
    }

    // MARK: The rule

    /// Opened from its first push, before the app has recognised it.
    func testARoomNobodyKnowsYetIsPrivate() {
        let rule = ReceiptRule.receipt(in: "!new:x", thread: .main)
        XCTAssertEqual(rule.type, .readPrivate)
        XCTAssertEqual(rule.thread, .main)
        XCTAssertEqual(ReceiptRule.receipt(in: talk, thread: .main, sharedRooms: [talk]).type, .readPrivate, "a conversation, whatever else it is")
    }

    func testOnesRoomsStayPublic() {
        let rule = ReceiptRule.receipt(in: one, thread: .thread(threadRootEventId: "$t"))
        XCTAssertEqual(rule.type, .read)
        XCTAssertEqual(rule.thread, .thread(threadRootEventId: "$t"))
        XCTAssertEqual(ReceiptRule.receipt(in: one, thread: .main, isPrivate: true).type, .readPrivate, "asked for")
    }
}
