@testable import IBChatKit
import XCTest
@testable import iphoneblog

/// What ChatKit asks of the app, against a real signed-in session (ios#401): every question
/// ChatKit's screens ask reaches the account's `ChatSession`, and after the sign-out none reaches
/// it any more. Written before the refactor and run on the old wiring first, so the one channel
/// keeps what the old closures did.
@MainActor
final class ChatKitChannelTests: XCTestCase {
    func testChatKitAsksTheSignedInSessionAndNothingAfterSignOut() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let store = SessionStore(service: "chatkit-channel-tests.\(UUID().uuidString)")
        defer { store.delete() }
        let model = AppModel(homeserverURL: server, store: store)
        await model.signIn(username: user, password: password)
        guard case .signedIn(let session) = model.state else {
            return XCTFail("not signed in: \(model.errorMessage ?? "no message")")
        }
        // A first sign-in shows the app before the Blog room is looked up (ios#578). It is one of the
        // rooms asked about below: without it that check says nothing.
        let until = Date().addingTimeInterval(30)
        while session.blogRoomID == nil, Date() < until { try await Task.sleep(for: .milliseconds(100)) }
        let blogRoomID = try XCTUnwrap(session.blogRoomID, "the Blog room is not known")

        let room = "!not-a-room:localhost"
        let rooms = [room, blogRoomID]
        for roomID in rooms {
            XCTAssertEqual(ChatTextOnly.isTextOnly(roomID), session.isTextOnly(roomID: roomID), roomID)
            XCTAssertEqual(ChatMentionScope.isDiscussionRoom(roomID), session.isDiscussionRoom(roomID: roomID), roomID)
            XCTAssertEqual(ChatGIFLibrary.isOffered(roomID), session.offersGIFs(roomID: roomID), roomID)
            XCTAssertEqual(ChatKitReads.isOnScreen?(roomID, nil), session.isOnScreen(roomID: roomID, threadRootEventID: nil), roomID)
            XCTAssertEqual(ChatKitReads.isOnScreen?(roomID, "$root"), session.isOnScreen(roomID: roomID, threadRootEventID: "$root"), roomID)
        }
        for text in ["jubeln, facepalm", "", "#?!"] {
            let chatKit = ChatGIFLibrary.parseTags(text)
            let app = session.parseGIFTags(text)
            XCTAssertEqual(chatKit.tags, app.tags, text)
            XCTAssertEqual(chatKit.problem, app.problem, text)
        }
        let participants = await ChatMentionScope.participants(room, "$no-root")
        let fromSession = await session.discussionParticipants(roomID: room, rootEventID: "$no-root")
        XCTAssertEqual(participants, fromSession)
        let needsTags = await ChatGIFLibrary.needsTags("0000")
        let sessionNeedsTags = await session.gifNeedsTags(sha256: "0000")
        XCTAssertEqual(needsTags, sessionNeedsTags)

        // The text-only hint is the app's notice.
        session.router.notice = nil
        ChatTextOnly.showHint()
        XCTAssertEqual(session.router.notice, ChatTextOnly.hint)

        // The account's callbacks are there while it is signed in.
        XCTAssertNotNil(ChatKitReads.seen)
        XCTAssertNotNil(ChatKitReads.isOnScreen)
        XCTAssertNotNil(ChatKitContacts.share)
        XCTAssertNotNil(ChatThreadMarks.shared.set)
        XCTAssertNotNil(ChatThreadMarks.shared.refresh)
        XCTAssertNotNil(ChatSteps.shared.actions)
        XCTAssertNotNil(ChatKitThreadNames.shared.load)

        await model.signOut()

        // Signed out: nothing of the last account answers or writes.
        XCTAssertNil(ChatKitReads.seen)
        XCTAssertNil(ChatKitReads.isOnScreen)
        XCTAssertNil(ChatKitContacts.share)
        XCTAssertNil(ChatThreadMarks.shared.set)
        XCTAssertNil(ChatThreadMarks.shared.refresh)
        XCTAssertNil(ChatSteps.shared.actions)
        XCTAssertEqual(ChatThreadMarks.shared.marked, [])
        XCTAssertNil(ChatSteps.shared.settings)
    }
}
