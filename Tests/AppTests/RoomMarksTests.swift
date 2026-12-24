import XCTest
#if canImport(iphoneblog)
@testable import iphoneblog
#endif

/// A room marked "ungelesen" (ios#551): here at once, put back when the server did not take it, and
/// a sync that is behind changes nothing (C40, C41).
@MainActor
final class RoomMarksTests: XCTestCase {
    private struct Offline: Error { }

    private let room = "!a:x"
    private var answers: [CheckedContinuation<Void, any Error>] = []
    private var sent: [Bool] = []
    private var shown: [Bool] = []

    private func make(patience: Duration = .seconds(60)) -> RoomMarks {
        RoomMarks(patience: patience) { [unowned self] _, marked in
            sent.append(marked)
            try await withCheckedThrowingContinuation { answers.append($0) }
        }
    }

    /// Lets the tasks run until `count` writes wait for their answer.
    private func waiting(_ count: Int) async {
        for _ in 0..<200 where answers.count < count { await Task.yield() }
        XCTAssertEqual(answers.count, count, "writes on their way")
    }

    private func answer(_ error: Error? = nil) {
        guard !answers.isEmpty else { return XCTFail("nothing was sent") }
        if let error { answers.removeFirst().resume(throwing: error) } else { answers.removeFirst().resume() }
    }

    func testC40AMarkShowsAtOnceAndStaysOverALateSync() async throws {
        let marks = make()
        let write = Task { try await marks.set(room, marked: true) }
        await waiting(1)
        XCTAssertTrue(marks.isMarked(room), "before the server has answered")
        marks.sync([])
        XCTAssertTrue(marks.isMarked(room), "a sync from before the mark")
        answer()
        try await write.value
        XCTAssertTrue(marks.isMarked(room), "taken, and the sync has not told yet")
        marks.sync([])
        XCTAssertTrue(marks.isMarked(room))
        marks.sync([room])
        XCTAssertTrue(marks.isMarked(room))
        marks.sync([])
        XCTAssertFalse(marks.isMarked(room), "read on another device afterwards")
    }

    func testC41AMarkThatCouldNotBeSentGoesAgain() async {
        let marks = make()
        for before in [false, true] {
            marks.sync(before ? [room] : [])
            let write = Task { try await marks.set(room, marked: !before) }
            await waiting(1)
            XCTAssertEqual(marks.isMarked(room), !before)
            answer(Offline())
            do {
                try await write.value
                XCTFail("the caller has to know, for the notice")
            } catch { XCTAssertTrue(error is Offline) }
            XCTAssertEqual(marks.isMarked(room), before, "as before")
        }
    }

    /// Marked unread, read again at once: the first one's echo must not bring the dot back.
    func testReadAgainAtOnceTheLateEchoOfTheMarkDoesNotShow() async throws {
        let marks = make()
        let mark = Task { try await marks.set(room, marked: true) }
        await waiting(1)
        let read = Task { try await marks.set(room, marked: false) }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(sent, [true], "one after the other: the later one has the last word on the server")
        XCTAssertFalse(marks.isMarked(room))
        answer()
        await waiting(1)
        XCTAssertFalse(marks.isMarked(room), "the first one is through")
        marks.sync([room])
        XCTAssertFalse(marks.isMarked(room), "its echo, the second still on its way")
        answer()
        try await mark.value
        try await read.value
        marks.sync([room])
        XCTAssertFalse(marks.isMarked(room), "its echo again")
        marks.sync([])
        XCTAssertFalse(marks.isMarked(room))
        marks.sync([room])
        XCTAssertTrue(marks.isMarked(room), "marked on another device afterwards")
    }

    /// Both are through before the sync has told of either: what it still says is from before both.
    func testBothEchoesLateNeitherShows() async throws {
        let marks = make()
        for marked in [true, false, false] {
            let write = Task { try await marks.set(room, marked: marked) }
            await waiting(1)
            answer()
            try await write.value
        }
        marks.sync([])
        marks.sync([room])
        XCTAssertFalse(marks.isMarked(room), "the first one's echo")
        marks.sync([])
        marks.sync([room])
        XCTAssertTrue(marks.isMarked(room), "marked on another device afterwards")
    }

    func testAFailedReadingAfterAMarkLeavesTheMark() async throws {
        let marks = make()
        let mark = Task { try await marks.set(room, marked: true) }
        await waiting(1)
        answer()
        try await mark.value
        let read = Task { try await marks.set(room, marked: false) }
        await waiting(1)
        XCTAssertFalse(marks.isMarked(room))
        answer(Offline())
        _ = await read.result
        XCTAssertTrue(marks.isMarked(room), "the server has the mark, though no sync has told")
    }

    /// Set here and taken away elsewhere, a sync may tell only the outcome.
    func testAnEchoThatNeverComesDoesNotKeepTheMarkForever() async throws {
        let marks = make(patience: .milliseconds(50))
        let write = Task { try await marks.set(room, marked: true) }
        await waiting(1)
        answer()
        try await write.value
        XCTAssertTrue(marks.isMarked(room))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(marks.isMarked(room))
    }
}
