import XCTest
@testable import iphoneblog

/// A push read elsewhere leaves the lock screen (ios#417): a delivered push goes once this
/// account's receipt (any device, the web too) covers its event, by ReadState's rule.
@MainActor
final class ReadPushesTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var state: ReadState!
    private var shelf: Shelf!
    private let room = "!room:test"
    private let other = "!other:test"
    private let root = "$root"

    /// The receipts the "SDK store" holds, by "room|thread", and the events' server times.
    private var stored: [String: [String]] = [:]
    private var times: [String: Date] = [:]

    /// Notification Center's delivered pushes, as the sweep sees them.
    final class Shelf: PushShelf {
        var pushes: [(id: String, userInfo: [AnyHashable: Any])] = []
        var removed: [String] = []
        func delivered() async -> [(id: String, userInfo: [AnyHashable: Any])] { pushes }
        func remove(_ ids: [String]) {
            removed += ids
            pushes.removeAll { ids.contains($0.id) }
        }
    }

    override func setUp() async throws {
        suite = "ReadPushesTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        state = ReadState(defaults: defaults)
        shelf = Shelf()
        stored = [:]
        times = [:]
        state.signIn(userID: "@me:test", receipts: { [unowned self] room, thread in
            stored[ReadState.key(room, thread)] ?? []
        }, eventTime: { [unowned self] _, event in times[event] })
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    /// A push as the extension leaves it: Sygnal's room and event, the thread root and the
    /// event's time when the extension knew them.
    private func push(_ id: String, room: String? = nil, event: String, root: String? = nil, time: Double?) -> (id: String, userInfo: [AnyHashable: Any]) {
        var info: [AnyHashable: Any] = ["room_id": room ?? self.room, "event_id": event, "unread_count": 1]
        if let root { info[PushActions.threadRootKey] = root }
        if let time { info[PushActions.eventTimeKey] = NSNumber(value: UInt64(time * 1000)) }
        return (id, info)
    }

    // MARK: The rule

    func testARoomPushGoesOnceTheRoomIsReadUpToItsEvent() async {
        shelf.pushes = [push("older", event: "$a", time: 100), push("at", event: "$b", time: 200), push("newer", event: "$c", time: 300)]
        state.merge(roomID: room, root: nil, at(200))
        let removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: false)
        XCTAssertEqual(Set(removed), ["older", "at"], "read up to $b: $a and $b are read, $c is not")
        XCTAssertEqual(shelf.pushes.map(\.id), ["newer"])
    }

    func testAThreadPushNeedsTheThreadsOwnOrTheUnthreadedReceipt() async {
        shelf.pushes = [push("reply", event: "$r", root: root, time: 200)]
        state.merge(roomID: room, root: nil, at(500))
        var removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: false)
        XCTAssertEqual(removed, [], "the room's main receipt does not read a thread")

        state.merge(roomID: room, root: root, at(200))
        removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: false)
        XCTAssertEqual(removed, ["reply"], "the thread's own receipt does")
    }

    func testTheUnthreadedReceiptReadsTheRoomAndItsThreads() async {
        shelf.pushes = [push("room", event: "$m", time: 100), push("reply", event: "$r", root: root, time: 150)]
        stored[ReadState.key(room, .unthreaded)] = ["$u"]
        times["$u"] = at(150)
        let removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: true)
        XCTAssertEqual(Set(removed), ["room", "reply"])
    }

    func testThePushOfAThreadsRootGoesWithTheRoomsTimeline() async {
        // The root itself is a message of the room's timeline (PushActions.Target).
        shelf.pushes = [push("root", event: root, root: root, time: 100)]
        state.merge(roomID: room, root: nil, at(100))
        let removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: false)
        XCTAssertEqual(removed, ["root"])
    }

    func testAReceiptInAnotherRoomLeavesThePush() async {
        shelf.pushes = [push("here", event: "$a", time: 100)]
        state.merge(roomID: other, root: nil, at(900))
        let removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: false)
        XCTAssertEqual(removed, [])
    }

    // MARK: Read elsewhere

    func testAReceiptFromTheWebThatTheSyncBroughtRemovesThePush() async {
        shelf.pushes = [push("web", event: "$w", time: 100), push("dm", room: other, event: "$d", time: 100)]
        var removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: true)
        XCTAssertEqual(removed, [], "no receipt yet")

        // The web reads the room; the sync puts its receipt in the SDK's store.
        stored[ReadState.key(room, .main)] = ["$w"]
        times["$w"] = at(100)
        removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: true)
        XCTAssertEqual(removed, ["web"], "the other room's push stays")
    }

    func testWithoutRefreshOnlyTheKnownStateCounts() async {
        shelf.pushes = [push("web", event: "$w", time: 100)]
        stored[ReadState.key(room, .main)] = ["$w"]
        times["$w"] = at(100)
        let removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: false)
        XCTAssertEqual(removed, [], "a sweep after a receipt was applied does not ask the store")
    }

    // MARK: The event's time

    func testAPushWithoutTheEventsTimeAsksTheServerOnce() async {
        // A push delivered by an older extension carries no time.
        shelf.pushes = [push("old", event: "$o", time: nil)]
        times["$o"] = at(100)
        state.merge(roomID: room, root: nil, at(100))
        let removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: false)
        XCTAssertEqual(removed, ["old"])
    }

    func testAPushWhoseTimeIsUnknownStays() async {
        shelf.pushes = [push("unknown", event: "$x", time: nil)]
        state.merge(roomID: room, root: nil, at(10_000))
        let removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: false)
        XCTAssertEqual(removed, [], "never guess: a push stays unless its event is known to be read")
    }

    func testTheEventTimeIsReadInMillisecondsAsNumberOrText() {
        XCTAssertEqual(ReadPushes.eventDate(from: [PushActions.eventTimeKey: NSNumber(value: 1_700_000_000_123)]),
                       Date(timeIntervalSince1970: 1_700_000_000.123))
        XCTAssertEqual(ReadPushes.eventDate(from: [PushActions.eventTimeKey: "1700000000123"]),
                       Date(timeIntervalSince1970: 1_700_000_000.123))
        XCTAssertNil(ReadPushes.eventDate(from: [:]))
        XCTAssertNil(ReadPushes.eventDate(from: [PushActions.eventTimeKey: "soon"]))
    }

    // MARK: What is not a message push

    func testOtherNotificationsStay() async {
        // "Antwort nicht gesendet" (PushActionHandler) has a room but no event; a push the
        // extension never saw has neither.
        shelf.pushes = [("not-sent", ["room_id": room, PushActions.threadRootKey: root]), ("bare", ["unread_count": 0])]
        state.merge(roomID: room, root: nil, at(10_000))
        state.merge(roomID: room, root: root, at(10_000))
        let removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: false)
        XCTAssertEqual(removed, [])
    }

    func testSignedOutNothingIsRemoved() async {
        shelf.pushes = [push("p", event: "$a", time: 100)]
        state.merge(roomID: room, root: nil, at(200))
        state.forgetAll()
        let removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: false)
        XCTAssertEqual(removed, [])
    }

    func testNothingDeliveredAsksNothing() async {
        var asked = 0
        state.signIn(userID: "@me:test", receipts: { _, _ in asked += 1; return [] }, eventTime: { _, _ in nil })
        let removed = await ReadPushes.sweep(state: state, shelf: shelf, refresh: true)
        XCTAssertEqual(removed, [])
        XCTAssertEqual(asked, 0)
    }
}
