import Combine
@testable import IBChatKit
import XCTest

/// The stream a room's and a thread's rows are built from loses no update (hub#142).
@MainActor
final class EveryValueTests: XCTestCase {
    /// A thread opens empty; while its first rows are built, "start reached" and then its messages
    /// arrive. With Combine's own `values` the messages never came, and the page stayed blank.
    func testTheLastOfTwoUpdatesDuringTheWorkArrives() async {
        let messages = CurrentValueSubject<[String], Never>([])
        let paging = CurrentValueSubject<String, Never>("paginating")
        let updates = messages.combineLatest(paging).merge(with: Empty(completeImmediately: false))
        let (workDone, finishWork) = AsyncStream<Void>.makeStream()
        let working = expectation(description: "works on the first update")
        let arrived = expectation(description: "the messages arrive")
        var seen: [String] = []

        let reader = Task {
            for await (messages, paging) in updates.everyValue {
                seen.append("\(messages.joined()) \(paging)")
                if seen.count == 1 {
                    working.fulfill()
                    for await _ in workDone { break }
                }
                if !messages.isEmpty { arrived.fulfill() }
            }
        }
        await fulfillment(of: [working], timeout: 5)
        paging.send("start reached")
        messages.send(["Hallo"])
        finishWork.yield()

        await fulfillment(of: [arrived], timeout: 5)
        reader.cancel()
        XCTAssertEqual(seen, [" paginating", " start reached", "Hallo start reached"])
    }
}
