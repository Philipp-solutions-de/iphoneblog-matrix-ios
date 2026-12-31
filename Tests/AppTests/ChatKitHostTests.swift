@testable import IBChatKit
import MatrixRustSDK
import XCTest
@testable import iphoneblog

/// The one channel between the app and ChatKit (ios#401): every lookup ChatKit makes outside a
/// screen asks the account's host, `HostAdapter` hands each one to the app's ChatHost, and
/// without an account each lookup answers ChatKit's default. ChatKitChannelTests (integration)
/// checks the same against a real session.
@MainActor
final class ChatKitHostTests: XCTestCase {
    override func tearDown() async throws {
        await MainActor.run { ChatKitAccount.end() }
        try await super.tearDown()
    }

    func testChatKitsLookupsAskTheAccountsHost() async throws {
        let app = ChatHostSpy()
        let adapter = HostAdapter(app)
        ChatKitAccount.start(host: adapter)

        XCTAssertTrue(ChatTextOnly.isTextOnly("!blog"))
        XCTAssertFalse(ChatTextOnly.isTextOnly("!one"))
        XCTAssertTrue(ChatMentionScope.isDiscussionRoom("!blog"))
        XCTAssertTrue(ChatMentionScope.limits(roomID: "!blog", threadRootEventID: "$t"))
        XCTAssertTrue(ChatGIFLibrary.isOffered("!one"))
        XCTAssertFalse(ChatGIFLibrary.isOffered("!blog"))
        let needs = await ChatGIFLibrary.needsTags("abc")
        XCTAssertTrue(needs)
        await ChatGIFLibrary.addTags("abc", ["jubeln"])
        XCTAssertEqual(ChatGIFLibrary.parseTags("jubeln").tags, ["jubeln"])
        XCTAssertEqual(ChatGIFLibrary.parseTags("?").problem, "kein Tag")
        let participants = await ChatMentionScope.participants("!blog", "$t")
        XCTAssertEqual(participants, ["@anna:x"])

        ChatTextOnly.showHint()
        XCTAssertEqual(ChatKitReads.isOnScreen?("!one", "$t"), true)
        XCTAssertEqual(ChatKitReads.isOnScreen?("!one", nil), false)
        ChatKitReads.seen?("!one", "$t", "$e", true)
        ChatKitAccount.host?.didOpenRoom(roomID: "!one", isMarkedUnread: true)
        let typing = await ChatKitAccount.host?.typing(roomID: "!one")
        XCTAssertEqual(typing, ["@anna:x"])
        ChatKitContacts.share?("@anna:x")

        ChatKitThreadNames.shared.load?("!one", "$t")
        let may = await ChatKitThreadNames.shared.mayRename?("!one", "$t")
        XCTAssertEqual(may, true)
        try await ChatKitThreadNames.shared.rename?("!one", "$t", "Name")
        ChatThreadMarks.shared.set?("!one", "$t", true)
        ChatThreadMarks.shared.refresh?()

        XCTAssertEqual(app.calls, [
            "tagGIF abc jubeln",
            "showMessage \(ChatTextOnly.hint)",
            "didSee !one $t $e private",
            "didOpenRoom !one true",
            "shareContact @anna:x",
            "loadThreadName !one $t",
            "renameThread !one $t Name",
            "markThread !one $t true",
            "refreshThreadMarks",
        ])
    }

    func testNoAccountNoAnswersAndNoCallbacks() async {
        let app = ChatHostSpy()
        ChatKitAccount.start(host: HostAdapter(app))
        ChatKitAccount.end()

        XCTAssertFalse(ChatTextOnly.isTextOnly("!blog"))
        XCTAssertFalse(ChatMentionScope.isDiscussionRoom("!blog"))
        XCTAssertFalse(ChatGIFLibrary.isOffered("!one"))
        let needs = await ChatGIFLibrary.needsTags("abc")
        XCTAssertFalse(needs)
        XCTAssertEqual(ChatGIFLibrary.parseTags("jubeln").tags, [])
        XCTAssertNil(ChatGIFLibrary.parseTags("jubeln").problem)
        let participants = await ChatMentionScope.participants("!blog", "$t")
        XCTAssertEqual(participants, [])
        ChatTextOnly.showHint()
        await ChatGIFLibrary.addTags("abc", ["jubeln"])
        XCTAssertNil(ChatKitReads.seen)
        XCTAssertNil(ChatKitReads.isOnScreen)
        XCTAssertNil(ChatKitContacts.share)
        XCTAssertNil(ChatKitThreadNames.shared.load)
        XCTAssertNil(ChatKitThreadNames.shared.mayRename)
        XCTAssertNil(ChatKitThreadNames.shared.rename)
        XCTAssertNil(ChatThreadMarks.shared.set)
        XCTAssertNil(ChatThreadMarks.shared.refresh)
        XCTAssertEqual(app.calls, [])
    }

    /// The app's session is gone while ChatKit still holds the adapter: ChatKit's defaults, as the
    /// old closures (each held the session weakly) answered.
    func testAnAdapterWhoseSessionIsGoneAnswersTheDefaults() async throws {
        var app: ChatHostSpy? = ChatHostSpy()
        let adapter = HostAdapter(app!)
        app = nil
        ChatKitAccount.start(host: adapter)

        XCTAssertFalse(ChatTextOnly.isTextOnly("!blog"))
        XCTAssertFalse(ChatGIFLibrary.isOffered("!one"))
        XCTAssertEqual(ChatKitReads.isOnScreen?("!one", "$t"), false)
        let may = await ChatKitThreadNames.shared.mayRename?("!one", "$t")
        XCTAssertEqual(may, false)
        let participants = await ChatMentionScope.participants("!blog", "$t")
        XCTAssertEqual(participants, [])
        XCTAssertEqual(ChatGIFLibrary.parseTags("jubeln").tags, [])
    }

    /// A thread's erased replies (Konto löschen) come through the account's host too, and an
    /// adapter whose session is gone answers none.
    func testErasedRepliesAskTheAccountsHost() async {
        let app = ChatHostSpy()
        let adapter = HostAdapter(app)
        let found = await adapter.erasedReplies(roomID: "!one", rootEventID: "$t")
        XCTAssertEqual(found, [ChatErasedReply(eventID: "$gone", date: Date(timeIntervalSince1970: 1000))])
        XCTAssertEqual(app.calls, ["erasedReplies !one $t"])
        // What a card or the Threads list asks again waits as the app's own requests do (ios#608).
        await adapter.waitToAskAgain(.seconds(2))
        XCTAssertEqual(app.calls.last, "waitToAskAgain \(Duration.seconds(2))")

        var gone: ChatHostSpy? = ChatHostSpy()
        let orphan = HostAdapter(gone!)
        gone = nil
        let none = await orphan.erasedReplies(roomID: "!one", rootEventID: "$t")
        XCTAssertEqual(none, [])
    }
}

/// The app's side of the channel, recording what ChatKit asked. Only the account's answers are
/// asked here (no client).
@MainActor
final class ChatHostSpy: ChatHost {
    var calls: [String] = []
    var client: Client { fatalError("not used") }
    var userID: String { "@alex:x" }
    var roomListService: RoomListService { fatalError("not used") }
    func openThread(roomID: String, rootEventID: String) { calls.append("openThread") }
    func openUser(userID: String) { calls.append("openUser") }
    func shareContact(userID: String) { calls.append("shareContact \(userID)") }
    func messageOffer(to userID: String) async -> ChatMessageOffer? { nil }
    func openRoom(roomID: String) { calls.append("openRoom") }
    func openURL(_ url: URL) { calls.append("openURL") }
    func showMessage(_ text: String) { calls.append("showMessage \(text)") }
    func reportMessage(roomID: String, eventID: String) { calls.append("report") }
    func offersGIFs(roomID: String) -> Bool { roomID == "!one" }
    func isTextOnly(roomID: String) -> Bool { roomID == "!blog" }
    func isDiscussionRoom(roomID: String) -> Bool { roomID == "!blog" }
    func discussionParticipants(roomID: String, rootEventID: String) async -> Set<String> { ["@anna:x"] }
    func pickGIF(roomID: String, send: @escaping @MainActor (String, Int?, Int?, Int?) -> Void) {}
    func gifNeedsTags(sha256: String) async -> Bool { true }
    func tagGIF(sha256: String, tags: [String]) async { calls.append("tagGIF \(sha256) \(tags.joined(separator: ","))") }
    func parseGIFTags(_ text: String) -> (tags: [String], problem: String?) {
        text == "?" ? ([], "kein Tag") : ([text], nil)
    }
    func didSee(roomID: String, threadRootEventID: String?, eventID: String, isPrivate: Bool) {
        calls.append("didSee \(roomID) \(threadRootEventID ?? "-") \(eventID) \(isPrivate ? "private" : "public")")
    }
    func didOpenRoom(roomID: String, isMarkedUnread: Bool) { calls.append("didOpenRoom \(roomID) \(isMarkedUnread)") }
    func typing(roomID: String) async -> [String]? { roomID == "!one" ? ["@anna:x"] : nil }
    func markRead(_ reading: ChatNews.Reading, roomID: String, newest: (eventID: String, date: Date)?) {
        calls.append("markRead \(reading) \(roomID) \(newest?.eventID ?? "-")")
    }
    func isOnScreen(roomID: String, threadRootEventID: String?) -> Bool { threadRootEventID != nil }
    func loadThreadName(roomID: String, rootEventID: String) { calls.append("loadThreadName \(roomID) \(rootEventID)") }
    func mayRenameThread(roomID: String, rootEventID: String) async -> Bool { true }
    func renameThread(roomID: String, rootEventID: String, to name: String) async throws {
        calls.append("renameThread \(roomID) \(rootEventID) \(name)")
    }
    func markThread(roomID: String, rootEventID: String, marked: Bool) { calls.append("markThread \(roomID) \(rootEventID) \(marked)") }
    func refreshThreadMarks() { calls.append("refreshThreadMarks") }
    func erasedReplies(roomID: String, rootEventID: String) async -> [DeletedAccounts.Tombstone] {
        calls.append("erasedReplies \(roomID) \(rootEventID)")
        return [.init(eventID: "$gone", date: Date(timeIntervalSince1970: 1000))]
    }
    func waitToAskAgain(_ pause: Duration) async { calls.append("waitToAskAgain \(pause)") }
}
