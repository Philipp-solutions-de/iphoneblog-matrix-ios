//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// How far down the reader could read, from the app's trace of its rows (Tests/UITests/RowTrace.swift):
// what the UI tests hold the read replies against.

import XCTest

final class RowTraceTests: XCTestCase {
    private let replies = (1...12).map { "$\($0)" }

    /// The first new reply's top at `y`, at `time`; every reply is 40 points high.
    private func picture(_ time: Int, _ y: Int, list: Int = 1) -> String {
        "\(time) \(list)" + replies.enumerated().map { "\t\($1) \(y + $0 * 40) \(y + $0 * 40 + 40)" }.joined()
    }

    private func furthest(_ pictures: [String], until end: Int) -> Int {
        RowTrace.furthestRest(of: replies, in: pictures.joined(separator: "\n"), from: 100, to: 700, until: end)
    }

    /// It rests down to 9, is read, and moves on by itself: 9 counts, not the 7 of the end.
    func testARestBeforeTheLastPictureCounts() {
        XCTAssertEqual(furthest([picture(0, 340), picture(900, 420)], until: 9000), 9)
        XCTAssertEqual(furthest([picture(0, 420)], until: 9000), 7)
    }

    /// The counterexample: replies that only passed by. Whoever reads them reads too much.
    func testWhatOnlyPassedByDoesNotCount() {
        let passing = [picture(0, 420), picture(1000, 380), picture(1100, 340), picture(1200, 300), picture(1300, 260), picture(1400, 420)]
        XCTAssertEqual(furthest(passing, until: 9000), 7)
        XCTAssertEqual(furthest([picture(0, 420), picture(1000, 260), picture(1150, 420)], until: 9000), 7, "150 ms are no rest")
        XCTAssertEqual(furthest([picture(0, 420), picture(1000, 260), picture(1200, 420)], until: 9000), 11)
    }

    /// Further down than the first new reply nothing is read yet.
    func testARestWithoutTheFirstNewReplyDoesNotCount() {
        XCTAssertEqual(furthest([picture(0, 60), picture(5000, 420)], until: 9000), 7)
        XCTAssertEqual(furthest([picture(0, 60)], until: 9000), 0)
    }

    /// Rows that have come to rest and then vanish for a moment, or slide: every such picture is named.
    func testTheRowsThatDoNotStayAreNamed() throws {
        let rest = picture(1000, 340)
        XCTAssertEqual(RowTrace.unrest(of: ["$1", "$5"], in: [picture(900, 200), rest, picture(9000, 341)].joined(separator: "\n")), [])
        XCTAssertEqual(RowTrace.unrest(of: ["$1", "$5"], in: [picture(900, 200), rest].joined(separator: "\n")), [], "it ends at rest")
        XCTAssertEqual(RowTrace.unrest(of: ["$1", "$5"], in: [rest, "1100 1", picture(1200, 340), "2000 1\t$5 500 540"].joined(separator: "\n")),
                       ["2000: $1 is gone"], "before they rest nothing counts")
        XCTAssertEqual(RowTrace.unrest(of: ["$1"], in: [rest, picture(2000, 355), picture(2100, 340)].joined(separator: "\n")), ["2000: $1 by 15"])
        XCTAssertEqual(RowTrace.unrest(of: ["$1"], in: [rest, picture(2000, 355)].joined(separator: "\n"), until: 1900), [])
        XCTAssertNil(RowTrace.unrest(of: ["$1", "$99"], in: [rest, picture(9000, 340)].joined(separator: "\n")))
    }

    /// Where a row is now: the last picture of each list counts, and a list that is gone has none.
    func testThePlaceNow() {
        let text = "1 1\t$a 100 140\t$b 140 180\n2 2\t$c 10 50\n3 1\t$b 200 240\n4 2"
        XCTAssertEqual(RowTrace.place(of: "$b", in: text), 200...240)
        XCTAssertNil(RowTrace.place(of: "$a", in: text))
        XCTAssertNil(RowTrace.place(of: "$c", in: text))
    }
}
