import XCTest
@testable import iphoneblog

/// When the #one tab asks for its rooms again (issue 253): an empty list, as an access outage on
/// the server leaves it, always reloads; a list with rooms, locked or not, never does.
@MainActor
final class OneRoomsReloadTests: XCTestCase {
    private func room(_ id: String, locked: Bool = false) -> ChatSession.OneRoom {
        .init(id: id, name: id, topic: nil, locked: locked)
    }

    func testEmptyListReloads() {
        XCTAssertTrue(ChatSession.oneRoomsNeedReload([]))
    }

    func testRoomsDoNotReload() {
        XCTAssertFalse(ChatSession.oneRoomsNeedReload([room("!a:example.org"), room("!b:example.org")]))
    }

    func testAnEmptyLoadKeepsTheShownRooms() {
        // The retry 30 s after start-up found no rooms and emptied the tab: a spinner (red-main-2).
        let shown = [room("!a:example.org"), room("!b:example.org")]
        XCTAssertEqual(ChatSession.oneRooms(loaded: [], shown: shown), shown)
    }

    func testALoadWithRoomsReplacesTheShownOnes() {
        let loaded = [room("!c:example.org")]
        XCTAssertEqual(ChatSession.oneRooms(loaded: loaded, shown: [room("!a:example.org")]), loaded)
        XCTAssertEqual(ChatSession.oneRooms(loaded: [], shown: []), [])
    }

    func testLockedRoomsDoNotReload() {
        // A non-member sees the rooms locked: that list is right and needs no second load.
        XCTAssertFalse(ChatSession.oneRoomsNeedReload([room("!a:example.org", locked: true)]))
    }

    /// The server without the rooms endpoint answers 404, and the space's listing was slow: a member's
    /// empty list is asked for again (ios#607). Without #one it is right, and the asking ends.
    func testAMembersEmptyListIsNoAnswer() {
        XCTAssertFalse(ChatSession.isOneRoomsAnswer(answered: true, rooms: [], isMember: true))
        XCTAssertTrue(ChatSession.isOneRoomsAnswer(answered: true, rooms: [], isMember: false))
        XCTAssertTrue(ChatSession.isOneRoomsAnswer(answered: true, rooms: [room("!a:example.org")], isMember: true))
        // Rooms from the last launch, and the endpoint has not answered yet: its topics and order are missing.
        XCTAssertFalse(ChatSession.isOneRoomsAnswer(answered: false, rooms: [room("!a:example.org")], isMember: true))
    }
}

/// The guard on the space listing (issue 253): a listing that never returns gives up after the
/// limit, so a member of an empty space is still a member; one that returns keeps its rooms.
final class SpaceListingTimeoutTests: XCTestCase {
    func testListingThatHangsGivesUp() async {
        let hangs = Task<[String], Never> {
            try? await Task.sleep(for: .seconds(60))
            return ["!late:example.org"]
        }
        let start = ContinuousClock.now
        let result = await ChatSession.value(of: hangs, within: .milliseconds(200))
        XCTAssertNil(result)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5))
        hangs.cancel()
    }

    func testListingThatReturnsKeepsItsRooms() async {
        let quick = Task<[String], Never> { ["!a:example.org", "!b:example.org"] }
        let result = await ChatSession.value(of: quick, within: .seconds(5))
        XCTAssertEqual(result, ["!a:example.org", "!b:example.org"])
    }

    func testASlowListingKeepsTheKnownOrder() {
        XCTAssertEqual(ChatSession.spaceOrder(listed: nil, known: ["!a:example.org"]), ["!a:example.org"])
        XCTAssertEqual(ChatSession.spaceOrder(listed: [], known: ["!a:example.org"]), [])
        XCTAssertEqual(ChatSession.spaceOrder(listed: ["!b:example.org"], known: ["!a:example.org"]), ["!b:example.org"])
    }

    func testEmptySpaceIsAnEmptyList() async {
        let empty = Task<[String], Never> { [] }
        let result = await ChatSession.value(of: empty, within: .seconds(5))
        XCTAssertEqual(result, [])
    }
}
