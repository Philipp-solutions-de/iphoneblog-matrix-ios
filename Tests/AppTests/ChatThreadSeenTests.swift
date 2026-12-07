@testable import IBChatKit
import XCTest

/// The Threads list's left swipe: "Gelesen" for a thread the row shows unread, else "Ausblenden"
/// (Thorsten, 2026-12-06). ChatThreadSeen keeps "opened here" in UserDefaults; every case uses a
/// thread key no other test or run has seen.
@MainActor
final class ChatThreadSeenTests: XCTestCase {
    private func entry(latestIsOwn: Bool, replies: Int = 1, isMine: Bool = true,
                       latestEventID: String? = "$reply") -> ChatThreadEntry {
        ChatThreadEntry(roomID: "!r:test", roomName: "Allgemein", isDirect: false,
                        rootEventID: "$never-opened-\(UUID().uuidString)", rootSender: .test,
                        root: ChatPreviewText(text: "Pinnen alt", mentions: []), replies: replies,
                        latestSender: .test, latest: ChatPreviewText(text: "Antwort", mentions: []),
                        latestIsOwn: latestIsOwn, lastActivity: Date(), isMine: isMine,
                        latestEventID: latestEventID)
    }

    /// The bug from CI run 47727618556: a thread never opened on this device whose newest reply is
    /// your own looks read, yet once its newest reply had loaded the swipe offered "Gelesen",
    /// marked it read, and the thread stayed in the list.
    func testYourOwnNewestReplyOffersHideNotRead() {
        let mine = entry(latestIsOwn: true)
        XCTAssertFalse(ChatThreadSeen.isUnread(mine), "the row shows it read")
        XCTAssertFalse(ChatThreadSeen.offersMarkRead(mine), "the swipe must offer Ausblenden")
    }

    func testSomeoneElsesNewReplyOffersRead() {
        XCTAssertTrue(ChatThreadSeen.offersMarkRead(entry(latestIsOwn: false)))
    }

    func testNotYourThreadOrNoReplyLoadedOffersHide() {
        XCTAssertFalse(ChatThreadSeen.offersMarkRead(entry(latestIsOwn: false, isMine: false)),
                       "the row never shows others' threads unread")
        XCTAssertFalse(ChatThreadSeen.offersMarkRead(entry(latestIsOwn: false, latestEventID: nil)))
    }
}
