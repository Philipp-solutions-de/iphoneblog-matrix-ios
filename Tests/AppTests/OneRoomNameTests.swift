import XCTest
@testable import iphoneblog

/// A #one room pill never shows a room ID (issue 363): the name falls back from the server's name
/// to the SDK's, then to the name kept from before, then to a placeholder, and the sync's name
/// replaces the placeholder once it has one.
@MainActor
final class OneRoomNameTests: XCTestCase {
    private let id = "!G_m_mHVTGWy9kzczO2xw"
    private let idWithServer = "!abc:example.org"

    func testFirstReadableCandidateWins() {
        XCTAssertEqual(ChatSession.oneRoomName(id: id, candidates: ["Allgemein", "Other"], stored: "Old"), "Allgemein")
    }

    func testEmptyNameFallsToNextCandidate() {
        // A room made in Element: the server sends "", the SDK knows the name.
        XCTAssertEqual(ChatSession.oneRoomName(id: id, candidates: ["", nil, "Allgemein"], stored: nil), "Allgemein")
    }

    func testIDIsNeverAName() {
        // The room list and the SDK give the ID for a room the sync has not named yet.
        XCTAssertEqual(ChatSession.oneRoomName(id: id, candidates: [id, id], stored: nil), ChatSession.unnamedOneRoom)
        XCTAssertEqual(ChatSession.oneRoomName(id: idWithServer, candidates: [idWithServer], stored: nil),
                       ChatSession.unnamedOneRoom)
        XCTAssertEqual(ChatSession.oneRoomName(id: id, candidates: ["#\(id)"], stored: nil), ChatSession.unnamedOneRoom)
    }

    func testStoredNameBeforePlaceholder() {
        XCTAssertEqual(ChatSession.oneRoomName(id: id, candidates: [nil, id], stored: "Allgemein"), "Allgemein")
    }

    func testStoredIDIsNotKept() {
        // A list saved by an earlier build may hold the ID as the name.
        XCTAssertEqual(ChatSession.oneRoomName(id: id, candidates: [id], stored: id), ChatSession.unnamedOneRoom)
    }

    func testPlaceholderIsNotReadable() {
        XCTAssertFalse(ChatSession.isReadableRoomName(ChatSession.unnamedOneRoom, id: id))
        XCTAssertFalse(ChatSession.isReadableRoomName("  ", id: id))
        XCTAssertTrue(ChatSession.isReadableRoomName("Allgemein", id: id))
    }

    func testSyncNamesUnnamedRoom() {
        let list = [ChatSession.OneRoom(id: id, name: ChatSession.unnamedOneRoom, topic: nil, locked: false)]
        let named = ChatSession.named(list, from: [RoomSummary(id: id, name: "Allgemein", isDirect: false)])
        XCTAssertEqual(named.first?.name, "Allgemein")
    }

    func testSyncWithoutNameKeepsPlaceholder() {
        let list = [ChatSession.OneRoom(id: id, name: ChatSession.unnamedOneRoom, topic: nil, locked: false)]
        let named = ChatSession.named(list, from: [RoomSummary(id: id, name: id, isDirect: false)])
        XCTAssertEqual(named.first?.name, ChatSession.unnamedOneRoom)
    }

    func testSyncDoesNotRenameNamedRoom() {
        // The server's name stays; the sync may hold an older one.
        let list = [ChatSession.OneRoom(id: id, name: "Allgemein", topic: nil, locked: false)]
        let named = ChatSession.named(list, from: [RoomSummary(id: id, name: "Old", isDirect: false)])
        XCTAssertEqual(named.first?.name, "Allgemein")
    }
}
