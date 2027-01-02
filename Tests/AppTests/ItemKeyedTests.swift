@testable import IBChatKit
import XCTest

/// Row state per message (Shim/RowState.swift, ios#520): a reused timeline cell shows another
/// message, which must not see the previous message's value.
final class ItemKeyedTests: XCTestCase {
    func testAValueStaysWithItsKey() {
        var expanded = ItemKeyed(false)
        expanded["a"] = true
        XCTAssertTrue(expanded["a"])
    }

    func testAnotherKeyReadsTheInitialValue() {
        var expanded = ItemKeyed(false)
        expanded["a"] = true
        XCTAssertFalse(expanded["b"], "a reused row starts collapsed")
    }

    func testWritingForAnotherKeyForgetsTheFirst() {
        var previews = ItemKeyed<[String: Int]>([:])
        previews["a"]["x"] = 1
        previews["b"]["y"] = 2
        XCTAssertEqual(previews["b"], ["y": 2], "the new message's value starts from the initial value")
        XCTAssertEqual(previews["a"], [:], "only one message's value is kept")
    }

    func testNoKeyIsPlainState() {
        var value = ItemKeyed(0)
        value[nil] = 3
        XCTAssertEqual(value[nil], 3)
        XCTAssertEqual(value["a"], 0)
    }

    func testAnUnsetStatusFallsBackToTheMessage() {
        // TimelineStyler's delivery status: unset (nil) means the message's own status.
        var statuses = ItemKeyed<Int??>(nil)
        statuses["a"] = .some(3)
        XCTAssertEqual(statuses["a"], .some(3))
        XCTAssertEqual(statuses["b"] ?? 7, 7, "another message shows its own status")
    }
}
