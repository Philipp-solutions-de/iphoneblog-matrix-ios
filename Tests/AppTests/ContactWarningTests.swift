import IBChatKit
import XCTest

/// What counts as contact details before a message goes out (ChatContactWarning).
@MainActor
final class ContactWarningTests: XCTestCase {
    func testFindsEmailAndPhoneNumbers() {
        XCTAssertEqual(ChatContactWarning.contactData(in: "Schreib mir: tim.b@example.org"), ["tim.b@example.org"])
        for number in ["+49 170 1234567", "0170/1234567", "089-123 456 78", "+4917012345678", "0170 123 45 67"] {
            XCTAssertEqual(ChatContactWarning.contactData(in: "Ruf an: \(number) bis 18 Uhr"), [number], number)
        }
        XCTAssertEqual(ChatContactWarning.contactData(in: "a@b.de oder 0170 1234567"), ["a@b.de", "0170 1234567"])
    }

    func testLeavesOrdinaryTextAlone() {
        for text in ["Menütest 1794903369", "Am 01.12.2026 um 18:30", "Kostet 1.299 €", "iPhone 17 Pro mit 256 GB",
                     "@thorsten:iphoneblog.de hat recht", "https://www.iphoneblog.de/2026/08/17/titel/",
                     "Ticket 12345678", "Die PLZ ist 83278", "Version 0.5.7"] {
            XCTAssertEqual(ChatContactWarning.contactData(in: text), [], text)
        }
    }
}

/// A thread row's count (ChatThreadCount): "Noch keine Antworten" only without replies and repliers.
@MainActor
final class ThreadCountTests: XCTestCase {
    func testTheServersCountWins() {
        XCTAssertEqual(ChatThreadCount.replies(server: 7, timeline: 3, repliers: 3), 7)
        XCTAssertEqual(ChatThreadCount.replies(server: nil, timeline: 4, repliers: 2), 4)
    }

    /// Thorsten's screenshot: three repliers, "Noch keine Antworten" (a failed fetch had stored 0).
    func testRepliersNeverShowZero() {
        XCTAssertEqual(ChatThreadCount.replies(server: 0, timeline: 0, repliers: 3), 3)
        XCTAssertEqual(ChatThreadCount.replies(server: nil, timeline: 0, repliers: 0), 0)
    }

    /// v1.0.0-rc3: a message whose empty thread had been opened showed a card "Noch keine
    /// Antworten" in the channel. No card once the server says 0 and nothing knows a reply.
    func testNoCardForAThreadWithoutReplies() {
        XCTAssertFalse(ChatThreadCount.hasThread(server: 0, timeline: 0, repliers: 0, latestReplyKnown: false))
        // The server has not answered yet: the card stays (replies the SDK has not loaded).
        XCTAssertTrue(ChatThreadCount.hasThread(server: nil, timeline: 0, repliers: 0, latestReplyKnown: false))
        // Any sign of a reply keeps it.
        XCTAssertTrue(ChatThreadCount.hasThread(server: 2, timeline: 0, repliers: 0, latestReplyKnown: false))
        XCTAssertTrue(ChatThreadCount.hasThread(server: 0, timeline: 1, repliers: 0, latestReplyKnown: false))
        XCTAssertTrue(ChatThreadCount.hasThread(server: 0, timeline: 0, repliers: 1, latestReplyKnown: false))
        XCTAssertTrue(ChatThreadCount.hasThread(server: 0, timeline: 0, repliers: 0, latestReplyKnown: true))
    }

    // MARK: "N neu"

    private let me = "@me:example.org"
    private let bea = "@bea:example.org"
    private let dom = "@dom:example.org"
    private func at(_ minute: Double) -> Date { Date(timeIntervalSince1970: 1_000_000 + minute * 60) }
    private func reply(_ sender: String, _ minute: Double) -> ChatThreadCount.Reply { .init(senderID: sender, date: at(minute)) }

    /// Read at minute 3: the two replies after it are new, the ones before are not.
    func testCountsOthersRepliesAfterTheReadMark() {
        let log = [reply(bea, 5), reply(dom, 4), reply(bea, 3), reply(dom, 1)]
        XCTAssertEqual(ChatThreadCount.newReplies(log, ownUserID: me, readUpTo: at(3), followed: true), 2)
    }

    /// Your own reply reads the thread up to it, and is never new itself.
    func testOwnReplyCountsAsRead() {
        let log = [reply(bea, 6), reply(me, 5), reply(dom, 4)]
        XCTAssertEqual(ChatThreadCount.newReplies(log, ownUserID: me, readUpTo: at(1), followed: true), 1)
        XCTAssertEqual(ChatThreadCount.newReplies(log, ownUserID: me, readUpTo: nil, followed: false), 1)
        XCTAssertEqual(ChatThreadCount.newReplies([reply(me, 5)], ownUserID: me, readUpTo: nil, followed: true), 0)
    }

    /// The newer mark wins: a receipt from the web after the last local open, or the other way round.
    func testNewestReadMarkWins() {
        let log = [reply(bea, 9), reply(dom, 7), reply(bea, 2)]
        XCTAssertEqual(ChatThreadCount.newReplies(log, ownUserID: me, readUpTo: at(8), followed: true), 1)
        XCTAssertEqual(ChatThreadCount.newReplies(log, ownUserID: me, readUpTo: at(9), followed: true), 0)
    }

    /// Zero new when everything is read; a thread you never read shows all others' replies only if you follow it.
    func testNeverReadThread() {
        let log = [reply(bea, 2), reply(dom, 1)]
        XCTAssertEqual(ChatThreadCount.newReplies(log, ownUserID: me, readUpTo: nil, followed: true), 2)
        XCTAssertEqual(ChatThreadCount.newReplies(log, ownUserID: me, readUpTo: nil, followed: false), 0)
        XCTAssertEqual(ChatThreadCount.newReplies([], ownUserID: me, readUpTo: nil, followed: true), 0)
    }
}
