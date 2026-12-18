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
        NavigationStack(path: $router.places.twoPath) {
            OneRoomView(session: session, router: router, screens: ChatScreens.own)
                .navigationDestination(for: Router.ChatRoute.self) { route in
                    chatRouteScreen(route, screens: ChatScreens.own, session: session, router: router)
                        .miniPlayerRoom(router)
                }
        }
        .task(id: session.isOneMember) { await session.loadOneRooms() }
        // The rooms are #one's: the #one red, as in "one" (Theme, "The #one tint").
        .environment(\.oneTint, true)
    }
}

#endif
