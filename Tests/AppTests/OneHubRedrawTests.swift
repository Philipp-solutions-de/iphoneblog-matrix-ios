import IBChatKit
import SwiftUI
import XCTest
@testable import iphoneblog

/// The hub's tiles follow the marks (ios#551, C40): the room list tells of a change first, the hub
/// draws, and only then ChatNewsStore has the new mark. Nothing else redraws the hub after that.
@MainActor
final class OneHubRedrawTests: XCTestCase {
    private let room = "!a:x"

    /// Stands in for the room list the hub observes.
    private final class Rooms: ObservableObject { @Published var changes = 0 }
    private final class Drawn { var hub = 0, tiles: [ChatNews.Mark] = [] }

    private struct Hub: View {
        @ObservedObject var rooms: Rooms
        let store: ChatNewsStore
        let room: String
        let drawn: Drawn

        var body: some View {
            drawn.hub += 1
            return OneRoomTiles(items: {
                let mark = RoomSummary.mark(room, nil, news: store)
                drawn.tiles.append(mark)
                return [.init(id: room, name: "a", threads: false, mark: mark, accessibilityID: "a", open: {})]
            }, news: store)
        }
    }

    func testC40ATileFollowsAMarkThatComesAfterTheHubHasDrawn() async throws {
        var marked = false
        let store = ChatNewsStore(around: .init(isRoomMarked: { _ in marked }))
        var feed = ChatNewsFeed(userID: "@me:x")
        feed.setReadBase(Date(timeIntervalSince1970: 0))
        _ = feed.sync(["rooms": [room: ["timeline": [[String: Any]]()]]])
        store.show(feed, rooms: [room])

        let rooms = Rooms(), drawn = Drawn()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 400))
        window.rootViewController = UIHostingController(rootView: Hub(rooms: rooms, store: store, room: room, drawn: drawn))
        window.isHidden = false
        defer { window.isHidden = true }
        try await settle(window)
        XCTAssertEqual(drawn.tiles.last, ChatNews.Mark.none)

        marked = true
        rooms.changes += 1
        try await settle(window)
        XCTAssertEqual(drawn.tiles.last, ChatNews.Mark.none, "the hub has drawn before the store knows")

        let hub = drawn.hub, tiles = drawn.tiles.count
        store.refresh()
        try await settle(window)
        XCTAssertEqual(store.mark(roomID: room), .dot)
        XCTAssertEqual(drawn.tiles.last, .dot, "the tile shows the mark")
        XCTAssertEqual(drawn.hub, hub, "the hub, with its cover flow, is not drawn again")
        XCTAssertEqual(drawn.tiles.count, tiles + 1, "the tiles are drawn once")
    }

    private func settle(_ window: UIWindow) async throws {
        try await Task.sleep(for: .milliseconds(100))
        window.layoutIfNeeded()
    }
}
