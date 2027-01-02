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

    /// C41 (ios#551): marking read fails, so the thread's mark comes back, and the reader is told,
    /// as for "ungelesen".
    func testC41AFailedMarkingComesBackWithANotice() async {
        for flag in [true, false] {
            var notices: [String] = [], fails = false
            let marks = ThreadMarks()
            let stored = try? JSONSerialization.data(withJSONObject: ["roots": flag ? [String]() : ["$a"]])
            marks.attach(.init(userID: "@me:x", api: { method, _, _ in
                if method == "PUT", fails { throw URLError(.notConnectedToInternet) }
                return method == "GET" ? stored ?? Data() : Data("{}".utf8)
            }, notice: { notices.append($0) }))
            if !flag {
                await marks.set(roomID: "!r:x", root: "$a", marked: true)
                XCTAssertTrue(marks.isMarked(roomID: "!r:x", root: "$a"))
            }
            fails = true
            await marks.set(roomID: "!r:x", root: "$a", marked: flag)
            XCTAssertEqual(marks.isMarked(roomID: "!r:x", root: "$a"), !flag, "the mark is as before, marking \(flag)")
            XCTAssertEqual(notices.count, 1, "the reader is told, marking \(flag)")
        }
    }

    // Für dich's count no longer takes marks (a mark is Neu, ios#413): ForYouCountTests.
}
