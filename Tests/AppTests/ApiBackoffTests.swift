import XCTest
@testable import iphoneblog

/// What pauses the app's own calls (ChatSession.countsAsOutage).
final class ApiBackoffTests: XCTestCase {
    func testOutagesCountAndCancelsDoNot() {
        XCTAssertTrue(ChatSession.countsAsOutage(.timedOut, status: 0))
        XCTAssertTrue(ChatSession.countsAsOutage(.notConnectedToInternet, status: 0))
        XCTAssertTrue(ChatSession.countsAsOutage(.badServerResponse, status: 502))
        XCTAssertFalse(ChatSession.countsAsOutage(.badServerResponse, status: 404))
        XCTAssertFalse(ChatSession.countsAsOutage(.cancelled, status: 0), "a search cancelled by the next keystroke paused every call")
        XCTAssertFalse(ChatSession.countsAsOutage(.userAuthenticationRequired, status: 0))
    }

    // MARK: Who waits (RequestPause, ios#614)

    private let list = "GET /notifications", counts = "GET /sync", start = Date(timeIntervalSince1970: 0)

    /// "Für dich" asks for a list that keeps failing, as soon as it may; the counts ask as
    /// `askServerCounts` does. Every failure of the list paused them too, and they never went out.
    func testOneAddressThatKeepsFailingDoesNotHoldBackTheCounts() {
        var pause = RequestPause()
        var now: TimeInterval = 0, countsAt: TimeInterval = 0.1, wait: TimeInterval = 1, listAsked = 0, sent: [TimeInterval] = []
        while now < 120 {
            let time = start.addingTimeInterval(now)
            if !pause.isPaused(list, at: time) {
                pause.failed(list, at: time, jitter: 1)
                listAsked += 1
            }
            if now >= countsAt {
                if pause.isPaused(counts, at: time) {
                    wait = ChatSession.serverCountsRetry(after: pause.end(for: counts).timeIntervalSince(time), previous: wait)
                    countsAt = now + wait
                } else {
                    pause.answered(counts)
                    sent.append(now)
                    (countsAt, wait) = (now + 5, 1)
                }
            }
            now += 0.25
        }
        XCTAssertLessThan(sent.first ?? .infinity, 5, "the counts did not go out in time")
        XCTAssertGreaterThan(sent.count, 20, "held back again later")
        XCTAssertLessThan(listAsked, 10, "the failing address itself is asked too often")
    }

    /// "Zum ersten Neuen" (ios#626): the reader's tap sends one call though its address and everybody
    /// wait, and only that one.
    func testATapSendsOneCallThroughThePause() {
        var pause = RequestPause()
        for second in 0..<6 { pause.failed(list, at: start.addingTimeInterval(TimeInterval(second)), jitter: 1) }
        pause.failed(counts, at: start.addingTimeInterval(5), jitter: 1)
        let now = start.addingTimeInterval(6)
        XCTAssertTrue(pause.isPaused(list, at: now) && pause.isPaused(counts, at: now), "void: nothing waits")
        pause.letThrough(list)
        XCTAssertFalse(pause.isPaused(list, at: now), "the tap's call waits")
        XCTAssertTrue(pause.isPaused(counts, at: now), "the tap lets others through too")
        pause.failed(list, at: now, jitter: 1)
        XCTAssertTrue(pause.isPaused(list, at: now.addingTimeInterval(10)), "after the tap's call failed the next one goes through too")
        pause.letThrough(list)
        pause.answered(list)
        pause.failed(list, at: now, jitter: 1)
        XCTAssertTrue(pause.isPaused(list, at: now), "an answered tap lets a later call through")
    }

    /// The same when two lists fail and the rest is well.
    func testTwoFailingAddressesDoNotHoldBackTheRestForLong() {
        var pause = RequestPause()
        pause.failed(list, at: start, jitter: 1)
        pause.failed("GET /rooms", at: start, jitter: 1)
        XCTAssertTrue(pause.isPaused(counts, at: start.addingTimeInterval(1.9)), "two failures and no answer: the server may be away")
        let after = start.addingTimeInterval(2.1)
        XCTAssertFalse(pause.isPaused(counts, at: after))
        XCTAssertTrue(pause.isPaused(list, at: after), "the ones that failed go first and pause all again")
        pause.answered(counts)
        for second in stride(from: 4.0, to: 60, by: 4) {
            let time = start.addingTimeInterval(second)
            pause.failed(list, at: time, jitter: 1)
            pause.failed("GET /rooms", at: time, jitter: 1)
            XCTAssertFalse(pause.isPaused(counts, at: time), "held back at \(second) s")
        }
    }

    /// What the pause is for: 20 models of an app whose server restarts, each asking when it may.
    func testAnOutageHoldsBackEverything() {
        var pause = RequestPause()
        let models = (0..<20).map { "GET /\($0)" }
        var calls = 0
        for step in 0..<240 {
            let time = start.addingTimeInterval(Double(step) / 4)
            for model in models where !pause.isPaused(model, at: time) {
                calls += 1
                pause.failed(model, at: time, jitter: 1)
            }
        }
        XCTAssertLessThan(calls, 20, "calls in the first minute without a server")
        let end = start.addingTimeInterval(60)
        XCTAssertTrue(pause.isPaused(counts, at: end), "one that never asked does not wait")
        pause.networkBack()
        XCTAssertFalse(pause.isPaused(models[0], at: end))
    }

    /// A 500 is an answer to one request; two of them and nothing else is an outage all the same.
    func testA500HoldsBackItsAddressAlone() {
        var pause = RequestPause()
        let soon = start.addingTimeInterval(0.5)
        pause.failed(list, isServerAway: false, at: start, jitter: 1)
        XCTAssertTrue(pause.isPaused(list, at: soon))
        XCTAssertFalse(pause.isPaused(counts, at: soon))
        pause.failed("GET /rooms", isServerAway: false, at: start, jitter: 1)
        XCTAssertTrue(pause.isPaused(counts, at: soon))
    }

    /// An outage after one address has failed alone for a while is still seen, and that one's
    /// recovery makes it one like any other.
    func testAnOutageIsSeenBesideAnAddressThatFailsAlone() {
        var pause = RequestPause()
        pause.failed(list, at: start, jitter: 1)
        pause.answered(counts)
        pause.failed(list, at: start.addingTimeInterval(10), jitter: 1)
        XCTAssertFalse(pause.isPaused(at: start.addingTimeInterval(10)))
        pause.failed(counts, at: start.addingTimeInterval(20), jitter: 1)
        XCTAssertTrue(pause.isPaused(at: start.addingTimeInterval(20.5)))
        pause.answered(list)
        pause.failed(list, at: start.addingTimeInterval(30), jitter: 1)
        XCTAssertTrue(pause.isPaused(at: start.addingTimeInterval(30.5)))
    }

    /// Who asks again waits past the others' head start, and never gets its own try refused unsent:
    /// that would count as a failure and double its wait without the server being asked.
    func testWhoAsksAgainIsNotRefusedUnsent() {
        for jitter in [0.8, 1, 1.2] {
            var pause = RequestPause()
            var now = start, wait: TimeInterval = 1
            for round in 1...6 {
                pause.failed(list, at: now, jitter: jitter)
                let earliest = now.addingTimeInterval(wait)
                repeat { now.addTimeInterval(0.25) } while now < earliest || pause.isPausedForRepeats(at: now)
                XCTAssertFalse(pause.isPaused(list, at: now), "refused unsent in round \(round), jitter \(jitter)")
                wait *= 2
            }
        }
        var pause = RequestPause()
        pause.failed(list, at: start, jitter: 1)
        XCTAssertTrue(pause.isPausedForRepeats(at: start.addingTimeInterval(1.5)))
        XCTAssertFalse(pause.isPaused(at: start.addingTimeInterval(1.5)), "the others go first")
    }

    func testAPageOrAFilterIsNoOtherAddress() {
        XCTAssertEqual(RequestPause.address("GET", "/a/b?from=1"), RequestPause.address("GET", "/a/b?from=2"))
        XCTAssertNotEqual(RequestPause.address("GET", "/a/b"), RequestPause.address("PUT", "/a/b"))
    }
}
