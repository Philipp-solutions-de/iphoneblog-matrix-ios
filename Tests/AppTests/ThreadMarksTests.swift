import XCTest
@testable import iphoneblog

/// Threads marked "ungelesen" (iOS #280): the same account data the web chat reads and writes
/// (chat-web src/markunread.ts, test/markunread.test.ts).
@MainActor
final class ThreadMarksTests: XCTestCase {
    func testTheEventTypeIsTheWebsOne() {
        XCTAssertEqual(ThreadMarks.eventType, "de.iphoneblog.marked_unread_threads")
    }

    func testJunkIsNoFlag() {
        XCTAssertEqual(ThreadMarks.roots(nil), [])
        XCTAssertEqual(ThreadMarks.roots([:]), [])
        XCTAssertEqual(ThreadMarks.roots(["roots": "$a"]), [])
        XCTAssertEqual(ThreadMarks.roots(["roots": ["$a", 3, "b", "$a", "$b"]]), ["$a", "$b"])
    }

    func testFlagGoesLastAndOtherKeysStay() {
        let content: [String: Any] = ["roots": ["$a", "$b"], "x": 1]
        let flagged = ThreadMarks.setting(content, root: "$a", marked: true)
        XCTAssertEqual(ThreadMarks.roots(flagged), ["$b", "$a"])
        XCTAssertEqual(flagged["x"] as? Int, 1)
        let cleared = ThreadMarks.setting(flagged, root: "$b", marked: false)
        XCTAssertEqual(ThreadMarks.roots(cleared), ["$a"])
        XCTAssertEqual(ThreadMarks.roots(ThreadMarks.setting(nil, root: "$new", marked: true)), ["$new"])
        XCTAssertEqual(ThreadMarks.roots(ThreadMarks.setting(nil, root: "$new", marked: false)), [])
    }

    func testOldestFlagsDropOffPastTheLimit() {
        let many = (0..<ThreadMarks.maxPerRoom).map { "$\($0)" }
        let roots = ThreadMarks.roots(ThreadMarks.setting(["roots": many], root: "$newest", marked: true))
        XCTAssertEqual(roots.count, ThreadMarks.maxPerRoom)
        XCTAssertEqual(roots.first, "$1")
        XCTAssertEqual(roots.last, "$newest")
    }

    func testPathIsTheRoomsAccountData() {
        XCTAssertEqual(ThreadMarks.path(userID: "@me:x.de", roomID: "!r:x.de"),
                       "/_matrix/client/v3/user/%40me%3Ax.de/rooms/%21r%3Ax.de/account_data/de.iphoneblog.marked_unread_threads")
        XCTAssertEqual(ThreadMarks.path(userID: "@me:x.de", roomID: "!a/b?c")?.contains("%21a%2Fb%3Fc"), true)
    }

    // Für dich's count no longer takes marks (a mark is Neu, ios#413): ForYouCountTests.
}
