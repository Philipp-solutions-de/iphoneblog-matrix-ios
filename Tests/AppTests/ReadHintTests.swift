import XCTest
@testable import iphoneblog

/// C43 (ios#551): a thread marked "ungelesen" on one device shows on the others. The hint says that
/// a mark changed; it is written once per action and answered by one request.
@MainActor
final class ReadHintTests: XCTestCase {
    private var stored: Int?
    private var written: [Int] = [], requests = 0
    private var fails = false

    private func hint() -> ReadHint {
        ReadHint(every: .milliseconds(5), clock: { Date(timeIntervalSince1970: 100) }, stored: { [unowned self] in stored },
                 write: { [unowned self] ts in
                     written.append(ts)
                     if fails { throw URLError(.notConnectedToInternet) }
                 }, changed: { [unowned self] in requests += 1 })
    }

    private func looks() async throws { try await Task.sleep(for: .milliseconds(100)) }

    // MARK: Writing

    /// "Alles gelesen": every room and thread at the same time, each with its own requests.
    func testOneActionWritesOnceHoweverManyThreadsItReads() async {
        let hint = hint()
        let all = (1...5).map { n in
            Task { @MainActor in
                await hint.action {
                    try? await Task.sleep(for: .milliseconds(5 * n))
                    hint.markWritten()
                }
            }
        }
        for one in all { await one.value }
        XCTAssertEqual(written, [100_000])
    }

    func testAnActionThatChangesNoMarkWritesNothing() async {
        let hint = hint()
        await hint.action { hint.markWritten() }
        await hint.action { }
        XCTAssertEqual(written.count, 1)
    }

    /// Different is what counts, so two writes in the same millisecond must differ.
    func testEveryWriteDiffersFromTheOneBefore() async {
        let hint = hint()
        await hint.action { hint.markWritten() }
        await hint.action { hint.markWritten() }
        XCTAssertEqual(Set(written).count, 2, "\(written)")
    }

    func testAFailedHintIsNotSentAgain() async throws {
        let hint = hint()
        fails = true
        await hint.action { hint.markWritten() }
        hint.setInFront(true)
        try await looks()
        hint.setInFront(false)
        XCTAssertEqual(written.count, 1)
        XCTAssertEqual(requests, 0)
    }

    // MARK: Reading

    func testAHintFromAnotherDeviceAsksOnce() async throws {
        let hint = hint()
        stored = 500
        hint.setInFront(true)
        try await looks()
        XCTAssertEqual(requests, 0, "an old hint: the start asks anyway")
        // The other device's clock is behind: different counts, not newer.
        stored = 400
        try await looks()
        XCTAssertEqual(requests, 1)
        hint.setInFront(false)
        try await looks()
        stored = 300
        try await looks()
        XCTAssertEqual(requests, 1, "not in front")
    }

    func testTheFirstHintOfAnAccountAsks() async throws {
        let hint = hint()
        hint.setInFront(true)
        try await looks()
        stored = 7
        try await looks()
        hint.setInFront(false)
        XCTAssertEqual(requests, 1)
    }

    /// Back in front, or just started, the server is asked anyway; the store hears of the hint later.
    func testAHintTheLastAnswerBroughtAsksNothingMore() async throws {
        let hint = hint()
        stored = 1
        hint.setInFront(true)
        try await looks()
        hint.answered(2)
        try await looks()
        XCTAssertEqual(requests, 0, "the store is behind")
        stored = 2
        try await looks()
        XCTAssertEqual(requests, 0)
        stored = 3
        try await looks()
        hint.setInFront(false)
        XCTAssertEqual(requests, 1)
    }

    func testItsOwnWriteAsksNothing() async throws {
        let hint = hint()
        hint.setInFront(true)
        try await looks()
        await hint.action { hint.markWritten() }
        hint.answered(5) // an answer from before the write
        stored = written.last
        try await looks()
        hint.setInFront(false)
        XCTAssertEqual(written.count, 1)
        XCTAssertEqual(requests, 0)
    }

    func testWhatTheEntrySays() {
        XCTAssertEqual(ReadHint.ts(["ts": 1_700_000_000_123]), 1_700_000_000_123)
        XCTAssertNil(ReadHint.ts(["ts": "soon"]))
        XCTAssertNil(ReadHint.ts(nil))
    }

    // MARK: The threads' marks

    func testAMarkIsHintedAtAfterItsRoomHasIt() async {
        for (flagFails, expected) in [(false, ["GET flags", "PUT flags", "PUT hint"]), (true, ["GET flags", "PUT flags"])] {
            var log: [String] = []
            let marks = ThreadMarks()
            marks.hint = ReadHint(stored: { nil }, write: { _ in log.append("PUT hint") }, changed: { })
            marks.attach(.init(userID: "@me:x", api: { method, _, _ in
                log.append(method + " flags")
                if method == "PUT", flagFails { throw URLError(.notConnectedToInternet) }
                return Data("{}".utf8)
            }, notice: { _ in }))
            await marks.set(roomID: "!r:x", root: "$a", marked: true)
            XCTAssertEqual(log, expected)
        }
    }
}
