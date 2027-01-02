import XCTest
@testable import IBChatKit

/// The rows of "Threads" kept on the device for a start without a connection (ios#596).
@MainActor
final class ChatThreadsKeptTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    private func at(_ minute: Int) -> Date { Date(timeIntervalSince1970: Double(minute) * 60) }

    private func entry(_ root: String, room: String = "!a:test", minute: Int) -> ChatThreadEntry {
        ChatThreadEntry(roomID: room, roomName: "Allgemein", isDirect: false, rootEventID: root,
                        rootSender: TimelineItemSender(id: "@anna:test", displayName: "Anna"),
                        root: ChatPreviewText(text: "Frage \(root)", mentions: [.init(name: "@Bert", userID: "@bert:test", isMe: false)]),
                        replies: 3, latestSender: TimelineItemSender(id: "@bert:test", displayName: "Bert"),
                        latest: ChatPreviewText(text: "Antwort", mentions: []), latestIsOwn: false, lastActivity: at(minute),
                        isMine: false, latestEventID: "$reply")
    }

    private func store(user: String = "@me:test") -> ChatThreadsKept {
        let kept = ChatThreadsKept(folder: folder)
        kept.attach(userID: user)
        return kept
    }

    private func keep(_ entries: [ChatThreadEntry], answered: Set<String>, joined: Set<String>? = nil, in kept: ChatThreadsKept) {
        kept.keep(entries, answered: answered, joined: joined) { _ in "Reise" }
        kept.flush()
    }

    private func roots(_ kept: ChatThreadsKept, _ room: String = "!a:test", loaded: Set<String> = [], downTo: Date? = nil) -> [String] {
        kept.entries(room, loaded: loaded, downTo: downTo).map(\.rootEventID)
    }

    func testTheRowsAreThereAfterARestart() throws {
        keep([entry("$1", minute: 1), entry("$2", minute: 2)], answered: ["!a:test"], in: store())
        let again = store()
        XCTAssertEqual(again.roomsWithThreads, ["!a:test"])
        XCTAssertEqual(roots(again), ["$2", "$1"])
        let row = try XCTUnwrap(again.entries("!a:test", loaded: [], downTo: nil).first)
        let before = entry("$2", minute: 2)
        XCTAssertEqual(row.root, before.root)
        XCTAssertEqual(row.rootSender, before.rootSender)
        XCTAssertEqual(row.latestSender, before.latestSender)
        XCTAssertEqual(row.lastActivity, before.lastActivity)
        XCTAssertEqual(row.replies, 3)
        XCTAssertEqual(row.roomName, "Allgemein")
        XCTAssertEqual(row.keptName, "Reise")
        XCTAssertTrue(row.isKept)
    }

    /// A room without an answer loses nothing; one that answered holds what the server named, no more.
    func testOnlyAnAnswerTakesRowsAway() {
        let kept = store()
        keep([entry("$1", minute: 1), entry("$2", minute: 2), entry("$b", room: "!b:test", minute: 3)], answered: ["!a:test", "!b:test"], in: kept)
        keep([], answered: [], in: kept)
        XCTAssertEqual(roots(kept), ["$2", "$1"])
        keep([entry("$2", minute: 2)], answered: ["!a:test"], in: kept)
        XCTAssertEqual(roots(kept), ["$2"])
        XCTAssertEqual(roots(kept, "!b:test"), ["$b"])
        keep([], answered: ["!a:test"], in: kept)
        XCTAssertEqual(kept.roomsWithThreads, ["!b:test"], "its last thread is gone, and the tile stays for it")
    }

    /// A thread somebody blocked began is on no row, from the device neither (ios#609).
    func testAThreadOfSomebodyBlockedIsNotShown() {
        let rows = [entry("$1", minute: 1)]
        XCTAssertEqual(ChatThreadsListModel.shown(rows, blocked: ["@anna:test"]), [])
        XCTAssertEqual(ChatThreadsListModel.shown(rows, blocked: ["@bert:test"]), rows, "only replied")
    }

    func testARoomTheReaderLeftGoes() {
        let kept = store()
        keep([entry("$1", minute: 1), entry("$b", room: "!b:test", minute: 3)], answered: ["!a:test", "!b:test"], in: kept)
        keep([], answered: [], joined: ["!b:test"], in: kept)
        XCTAssertEqual(kept.roomsWithThreads, ["!b:test"])
    }

    /// The server says the access has ended: nothing of these rooms stays, on the device neither.
    func testRoomsWithoutAccessGoFromTheDeviceToo() {
        let kept = store()
        keep([entry("$1", minute: 1), entry("$b", room: "!b:test", minute: 3)], answered: ["!a:test", "!b:test"], in: kept)
        kept.drop(["!a:test"])
        kept.flush()
        XCTAssertEqual(kept.roomsWithThreads, ["!b:test"])
        XCTAssertEqual(roots(store()), [])
        kept.drop(["!b:test"])
        kept.flush()
        XCTAssertEqual(kept.roomsWithThreads, [])
        XCTAssertEqual(store().roomsWithThreads, [], "the last room stays on the device")
    }

    /// While the list loads on, the rows it does not reach yet stay; what it should have named goes.
    func testTheRowsStandInAsFarAsTheListIsNotLoaded() {
        let kept = store()
        keep((1...6).map { entry("$\($0)", minute: $0) }, answered: ["!a:test"], in: kept)
        XCTAssertEqual(roots(kept, loaded: ["$6", "$4"], downTo: at(4)), ["$3", "$2", "$1"], "$5 is newer than what is loaded, and the server did not name it")
        XCTAssertEqual(roots(kept, loaded: ["$6"], downTo: nil), ["$5", "$4", "$3", "$2", "$1"])
    }

    func testARoomKeepsItsNewestRowsOnly() {
        let kept = store()
        keep((1...150).map { entry("$\($0)", minute: $0) }, answered: ["!a:test"], in: kept)
        XCTAssertEqual(roots(kept).count, ChatThreadsKept.rowLimit)
        XCTAssertEqual(roots(kept).first, "$150")
    }

    /// The thread may have been read on another device since: no mark, and no "Gelesen".
    func testAKeptRowClaimsNothingNew() throws {
        let kept = store()
        var mine = entry("$1", minute: 1)
        mine.isMine = true
        keep([mine], answered: ["!a:test"], in: kept)
        XCTAssertEqual(ChatThreadSeen.mark(mine), .dot)
        let row = try XCTUnwrap(kept.entries("!a:test", loaded: [], downTo: nil).first)
        XCTAssertEqual(ChatThreadSeen.mark(row), .none)
        XCTAssertFalse(ChatThreadSeen.offersMarkRead(row))
    }

    func testNothingStaysAfterASignOutOrForAnotherAccount() {
        let kept = store()
        keep([entry("$1", minute: 1)], answered: ["!a:test"], in: kept)
        XCTAssertEqual(roots(store(user: "@other:test")), [])
        kept.forget()
        kept.flush()
        XCTAssertEqual(kept.roomsWithThreads, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(roots(store()), [])
    }
}
