import XCTest
@testable import iphoneblog

/// The rooms in the app icon's menu (RoomShortcuts.swift, hub#99).
@MainActor
final class RoomShortcutsTests: XCTestCase {
    private func room(_ name: String, locked: Bool = false) -> ChatSession.OneRoom {
        .init(id: "!\(name):x", name: name, topic: nil, locked: locked)
    }

    func testTheRoomBarsRoomsInItsOrder() {
        let items = RoomShortcuts.items(for: ["allgemein", "software", "entertainment", "market"].map { room($0) })
        XCTAssertEqual(items.map(\.localizedTitle), ["#allgemein", "#software", "#entertainment", "#market"])
        XCTAssertEqual(items.map(RoomShortcuts.roomID), ["!allgemein:x", "!software:x", "!entertainment:x", "!market:x"])
        XCTAssertTrue(items.allSatisfy { $0.icon != nil })
    }

    /// Without #one every room is locked: the menu names none.
    func testLockedRoomsAreLeftOut() {
        XCTAssertTrue(RoomShortcuts.items(for: [room("allgemein", locked: true), room("software", locked: true)]).isEmpty)
    }

    func testRoomsOutsideTheBarAndUnnamedOnesAreLeftOut() {
        let rooms = [room("bugs"), room("releases"), .init(id: "!a:x", name: ChatSession.unnamedOneRoom, topic: nil, locked: false),
                     .init(id: "!b:x", name: "!b:x", topic: nil, locked: false), room("market")]
        XCTAssertEqual(RoomShortcuts.items(for: rooms).map(\.localizedTitle), ["#market"])
    }

    func testAtMostFour() {
        XCTAssertEqual(RoomShortcuts.items(for: (1...6).map { room("raum\($0)") }).count, 4)
    }

    func testAnEntryOfAnotherKindOpensNothing() {
        XCTAssertNil(RoomShortcuts.roomID(of: UIApplicationShortcutItem(type: "other", localizedTitle: "x")))
    }
}
