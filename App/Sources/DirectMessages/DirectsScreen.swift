//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// "Direkt" (hub#234): the list behind the iPhone's tile in #one, the iPad's tab with the list beside
// what a row opened, and what a row opens.

#if DIRECT_MESSAGES
import SwiftUI

/// iPhone: behind the tile "Direkt".
struct DirectsScreen: View {
    let session: ChatSession
    let router: Router

    var body: some View {
        ConversationsList(session: session, direct: session.directMessages, model: session.forYou, router: router)
            .background(Theme.background)
            .navigationTitle("Direkt")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// What a row opened: a conversation, "Anfragen", one request, or the reader's own.
struct DirectScreen: View {
    let route: Router.DirectRoute
    let session: ChatSession
    let router: Router

    var body: some View {
        let direct = session.directMessages
        switch route {
        case .requests:
            RequestsScreen(session: session, direct: direct, router: router)
        case .request(let id):
            RequestScreen(id: id, session: session, direct: direct, router: router)
        case .sent(let id):
            SentRequestScreen(id: id, session: session, direct: direct, router: router)
        case .conversation(let roomID, let eventID):
            ConversationScreen(roomID: roomID, eventID: eventID, screens: ChatScreens.element, session: session, router: router,
                               card: router.wide ? 24 : nil)
        }
    }
}

/// iPad: the tab "Direkt", the list with the open one beside it, as Threads has it.
struct DirectTab: View {
    @ObservedObject var router: Router
    let session: ChatSession

    var body: some View {
        WideListDetail(title: DirectMessagesTexts.title, listWidth: 380) {
            ConversationsList(session: session, direct: session.directMessages, model: session.forYou, router: router)
        } detail: {
            NavigationStack {
                if let open = router.places.directSelection {
                    DirectScreen(route: open, session: session, router: router)
                        .id(open.place)
                        .transition(.identity)
                        .miniPlayerRoom(router)
                } else {
                    ContentUnavailableView("Nichts offen", systemImage: "bubble.left", description: Text("Wähle links ein Gespräch."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.background)
                }
            }
            .animation(nil, value: router.places.directSelection)
        }
        .tint(Theme.teal)
    }
}
#endif
