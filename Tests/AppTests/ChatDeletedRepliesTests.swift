import IBChatKit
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

    func testARefusedDeletionLeavesTheText() async {
        do {
            try await ChatDeletedReplies.delete(deleted) { throw URLError(.notConnectedToInternet) }
            XCTFail("the refusal was swallowed")
        } catch {}
        XCTAssertFalse(ChatDeletedReplies.contains(deleted))
    }
}
