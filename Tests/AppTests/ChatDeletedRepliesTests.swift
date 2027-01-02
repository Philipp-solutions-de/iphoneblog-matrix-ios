@testable import IBChatKit
import XCTest

/// What this phone deleted stays removed even where the Matrix SDK still has the text (ios#577).
/// The timeline itself is covered by DeletedReplyUITests.
final class ChatDeletedRepliesTests: XCTestCase {
    private let deleted = "$\(UUID().uuidString)"

    func testADeletionTheServerTookIsRemembered() async throws {
        XCTAssertFalse(ChatDeletedReplies.contains(deleted))
        try await ChatDeletedReplies.delete(deleted) {
            XCTAssertFalse(ChatDeletedReplies.contains(self.deleted), "removed before the server said yes")
        }
        XCTAssertTrue(ChatDeletedReplies.contains(deleted))
        XCTAssertFalse(ChatDeletedReplies.contains("$\(UUID().uuidString)"))
        XCTAssertFalse(ChatDeletedReplies.contains(nil))
    }

    /// Someone else deleted it while its thread is open: the thread builds its rows again, once, and
    /// no other room does.
    @MainActor
    func testADeletionElsewhereReachesTheOpenThread() {
        let thread = ChatNewsStore.Place(roomID: "!a:x", root: "$root"), other = ChatNewsStore.Place(roomID: "!b:x", root: nil)
        ChatVisits.shared.open(thread, start: .end)
        ChatVisits.shared.open(other, start: .end)
        defer { ChatVisits.shared.close(thread); ChatVisits.shared.close(other) }
        var built: [ChatNewsStore.Place] = []
        let line = ChatVisits.shared.lineMoved.sink { place in
            XCTAssertTrue(ChatDeletedReplies.contains(self.deleted), "the rows are built before it counts as deleted")
            built.append(place)
        }
        ChatDeletedReplies.heard(["!a:x": [deleted]])
        XCTAssertEqual(built, [thread])
        ChatDeletedReplies.heard(["!a:x": [deleted]])
        XCTAssertEqual(built, [thread], "nothing new")
        line.cancel()
    }

    func testARefusedDeletionLeavesTheText() async {
        do {
            try await ChatDeletedReplies.delete(deleted) { throw URLError(.notConnectedToInternet) }
            XCTFail("the refusal was swallowed")
        } catch {}
        XCTAssertFalse(ChatDeletedReplies.contains(deleted))
    }
}
