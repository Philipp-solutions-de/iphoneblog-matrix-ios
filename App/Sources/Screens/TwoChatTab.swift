// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// Tab "two": the #one rooms on our own conversation views (App/Sources/OwnChat), beside "one" on
/// Element's, so both can be compared room by room (docs/architecture.md, "#two: our own chat
/// views"). The same room bar and the same open room as "one" (`Router.currentRoomID`); no hub.
struct TwoChatTab: View {
    @ObservedObject var router: Router
    @ObservedObject var session: ChatSession

    var body: some View {
        NavigationStack(path: $router.twoPath) {
            OneRoomView(session: session, router: router, screens: ChatScreens.own)
                .navigationDestination(for: Router.ChatRoute.self) { route in
                    destination(route).miniPlayerRoom(router)
                }
        }
        .task(id: session.isOneMember) { await session.loadOneRooms() }
        // The rooms are #one's: the #one red, as in "one" (Theme, "The #one tint").
        .environment(\.oneTint, true)
    }

    @ViewBuilder
    private func destination(_ route: Router.ChatRoute) -> some View {
        switch route {
        case .thread(let thread):
            ResolvedThreadScreen(thread: thread, screens: ChatScreens.own, session: session, router: router)
        case .threads:
            ChatScreens.own.threadsScreen(host: session)
                .navigationTitle("Threads")
                .navigationBarTitleDisplayMode(.inline)
        case .search(let roomIDs, let current):
            ChatSearchView(model: ChatSearchModel(session: session, roomIDs: roomIDs, current: current), router: router,
                           roomName: session.oneRooms.first { $0.id == current }?.name)
        case .room(let roomID):
            ChatScreens.own.roomScreen(roomID: roomID, host: session).id(roomID)
        case .chat, .videos, .episode, .video:
            // The hub's routes live in "one" only.
            EmptyView()
        }
    }
}

#endif
