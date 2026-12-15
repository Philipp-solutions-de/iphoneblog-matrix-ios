@testable import IBChatKit
import XCTest

/// The Threads list's left swipe: "Gelesen" for a thread the row shows unread, else "Ausblenden"
/// (Thorsten, 2026-12-06). ChatThreadSeen caches where the receipts stand in UserDefaults; every
/// case uses a thread key no other test or run has seen.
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

    // MARK: One unread rule (#275)

    private func others(at time: Date) -> ChatThreadEntry {
        ChatThreadEntry(roomID: "!r:test", roomName: "Allgemein", isDirect: false,
                        rootEventID: "$receipt-\(UUID().uuidString)", rootSender: .test,
                        root: ChatPreviewText(text: "Frage", mentions: []), replies: 2,
                        latestSender: .test, latest: ChatPreviewText(text: "Antwort", mentions: []),
                        latestIsOwn: false, lastActivity: time, isMine: true, latestEventID: "$reply")
    }

    /// Read on the web, never opened here: the receipt covers the newest reply, so the badge
    /// must not count it (the row already showed it read).
    func testAReceiptCoveringTheNewestReplyIsRead() {
        let reply = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(ChatThreadSeen.isUnread(others(at: reply), receipt: reply))
        XCTAssertFalse(ChatThreadSeen.isUnread(others(at: reply), receipt: reply.addingTimeInterval(60)))
    }

    func testAReplyAfterTheReceiptIsUnread() {
        let reply = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(ChatThreadSeen.isUnread(others(at: reply), receipt: reply.addingTimeInterval(-1)))
        XCTAssertTrue(ChatThreadSeen.isUnread(others(at: reply), receipt: nil), "never read anywhere")
    }

    /// ios#379: a receipt the server never got is taken back, so the thread is unread again here,
    /// as it is on the web.
    func testAnUndoneReceiptLeavesTheThreadUnread() {
        let entry = others(at: Date(timeIntervalSince1970: 1_000))
        ChatThreadActivity.shared.noteReceipt(roomID: entry.roomID, rootEventID: entry.rootEventID,
                                              upTo: entry.lastActivity)
        XCTAssertFalse(ChatThreadSeen.isUnread(entry, receipt: nil), "read at once")
        ChatThreadActivity.shared.undoReceipt(roomID: entry.roomID, rootEventID: entry.rootEventID, to: nil)
        XCTAssertTrue(ChatThreadSeen.isUnread(entry, receipt: nil))
    }

    /// ios#378: sign-out forgets the account's thread receipts, so the next account starts clean.
    func testSignOutForgetsTheReceipts() {
        let entry = others(at: Date(timeIntervalSince1970: 1_000))
        ChatThreadActivity.shared.noteReceipt(roomID: entry.roomID, rootEventID: entry.rootEventID,
                                              upTo: entry.lastActivity)
        XCTAssertNotNil(ChatThreadSeen.cached(key: entry.id))
        ChatThreadSeen.forgetAll()
        XCTAssertNil(ChatThreadSeen.cached(key: entry.id))
        XCTAssertTrue(ChatThreadSeen.isUnread(entry, receipt: nil))
    }

    /// ios#378: the cache is one per account.
    func testTheCacheIsPerAccount() {
        let entry = others(at: Date(timeIntervalSince1970: 1_000))
        ChatThreadActivity.shared.ownUserID = "@a:test"
        defer { ChatThreadActivity.shared.ownUserID = "" }
        ChatThreadActivity.shared.noteReceipt(roomID: entry.roomID, rootEventID: entry.rootEventID,
                                              upTo: entry.lastActivity)
        XCTAssertNotNil(ChatThreadSeen.cached(key: entry.id))
        ChatThreadActivity.shared.ownUserID = "@b:test"
        XCTAssertNil(ChatThreadSeen.cached(key: entry.id), "another account sees nothing of it")
    }

    /// ios#378: the cache keeps only the newest receipts.
    func testTheCacheKeepsTheNewest() {
        let all = ["old": 1.0, "mid": 2.0, "new": 3.0]
        XCTAssertEqual(ChatThreadSeen.pruned(all, limit: 2), ["mid": 2.0, "new": 3.0])
        XCTAssertEqual(ChatThreadSeen.pruned(all, limit: 5), all)
    }

    /// hub#54: opening a thread reads nothing by itself. Only a receipt does, and the web sees the
    /// same receipt. Before, "opened here" made a thread read on the phone that the web kept unread.
    func testOpeningAloneReadsNothing() {
        let entry = others(at: Date(timeIntervalSince1970: 1_000))
        ChatThreadActivity.shared.opened(roomID: entry.roomID, rootEventID: entry.rootEventID)
        XCTAssertTrue(ChatThreadSeen.isUnread(entry, receipt: Date(timeIntervalSince1970: 500)))
    }

    /// The receipt this device sent reads the thread at once, before the sync brings it back,
    /// and an older lookup that answers later does not move it back.
    func testOwnReceiptReadsAtOnceAndNeverMovesBack() {
        let entry = others(at: Date(timeIntervalSince1970: 1_000))
        let activity = ChatThreadActivity.shared
        activity.setReceipt(Date(timeIntervalSince1970: 500), key: entry.id, entry: entry)
        XCTAssertTrue(ChatThreadSeen.isUnread(entry))
        activity.noteReceipt(roomID: entry.roomID, rootEventID: entry.rootEventID, upTo: entry.lastActivity)
        XCTAssertFalse(ChatThreadSeen.isUnread(entry), "read up to the reply the receipt names")
        activity.setReceipt(Date(timeIntervalSince1970: 600), key: entry.id, entry: entry)
        XCTAssertEqual(activity.receipt(key: entry.id), entry.lastActivity, "an older answer must not move it back")
        XCTAssertFalse(ChatThreadSeen.isUnread(entry))
        XCTAssertEqual(ChatThreadSeen.cached(key: entry.id), entry.lastActivity, "kept for the next launch")
    }

    /// The badge path: a thread that looks unread gets its receipt looked up, even when no row
    /// of it was ever on screen, and from then on it reads as read everywhere.
    func testTheBadgeLooksUpReceiptsOfThreadsThatLookUnread() async throws {
        let activity = ChatThreadActivity.shared
        let entry = others(at: Date(timeIntervalSince1970: 1_000))
        XCTAssertTrue(ChatThreadSeen.isUnread(entry))
        let previous = activity.fetchReadMark
        defer { activity.fetchReadMark = previous }
        var asked = 0
        activity.fetchReadMark = { _, root in
            if root == entry.rootEventID { asked += 1 }
            return entry.lastActivity
        }
        activity.checkReadMarks([entry])
        activity.checkReadMarks([entry]) // same newest reply: asked once
        for _ in 0..<50 where activity.receipt(key: entry.id) == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(activity.receipt(key: entry.id), entry.lastActivity)
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(ChatThreadSeen.isUnread(entry), "badge, Für dich and row now agree: read")
    }

    /// hub#54, read on the web: Für dich asks again for the receipts of threads that look unread,
    /// and keeps asking for a while, since the web's receipt reaches the app by sync a moment
    /// after it was sent. Before, a thread read on the web stayed unread in Für dich and its badge.
    func testARecheckFindsAReceiptTheSyncBringsLater() async throws {
        let activity = ChatThreadActivity.shared
        let entry = others(at: Date(timeIntervalSince1970: 2_000))
        activity.update(activity.threads, unreadInvolved: 1, involved: [entry.id: entry.lastActivity])
        let previous = activity.fetchReadMark
        defer { activity.fetchReadMark = previous }
        var asked = 0
        activity.fetchReadMark = { _, root in
            guard root == entry.rootEventID else { return nil }
            asked += 1
            return asked == 1 ? nil : entry.lastActivity // not synced yet, then there
        }
        activity.recheckReadMarks()
        for _ in 0..<100 where ChatThreadSeen.isUnread(entry) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(ChatThreadSeen.isUnread(entry), "the receipt read on the web reads the thread here")
        XCTAssertEqual(asked, 2, "asked again once the first answer had nothing")
    }

    /// A thread marked "ungelesen" (here or on the web, iOS #280) shows unread and offers "Gelesen",
    /// whoever's it is; opening it takes the flag away.
    func testAMarkedThreadShowsUnreadAndOpeningClearsIt() {
        let theirs = entry(latestIsOwn: true, isMine: false)
        XCTAssertFalse(ChatThreadSeen.showsUnread(theirs))
        let marks = ChatThreadMarks.shared
        var cleared: [(String, String, Bool)] = []
        marks.set = { cleared.append(($0, $1, $2)) }
        defer { marks.marked = []; marks.set = nil }
        marks.marked = [theirs.id]
        XCTAssertTrue(ChatThreadSeen.showsUnread(theirs))
        XCTAssertTrue(ChatThreadSeen.offersMarkRead(theirs))
        ChatThreadActivity.shared.opened(roomID: theirs.roomID, rootEventID: theirs.rootEventID)
        XCTAssertEqual(cleared.count, 1)
        XCTAssertEqual(cleared.first?.2, false)
        // Not marked: opening writes nothing.
        marks.marked = []
        ChatThreadActivity.shared.opened(roomID: theirs.roomID, rootEventID: theirs.rootEventID)
        XCTAssertEqual(cleared.count, 1)
    }
}
