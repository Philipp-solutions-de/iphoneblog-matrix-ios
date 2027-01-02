//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// "Direkt" (hub#234): the list behind the iPhone's tile in #one and the row in the Foyer's sidebar, and
// what a row of it opens, on top of it.

#if DIRECT_MESSAGES
import SwiftUI

/// Behind the tile "Direkt" and the Foyer's row.
struct DirectsScreen: View {
    let session: ChatSession
    @ObservedObject var router: Router
    @State private var startsNew = false

    var body: some View {
        // "Neue Nachricht" finds people with the member search: without it there is none.
        ConversationsList(session: session, direct: session.directMessages, model: session.forYou, router: router,
                          startNew: router.hasMemberSearch ? { startsNew = true } : nil)
            .background(Theme.background)
            .modifier(PageHeader(on: router.wide, goesBack: false) { cardHeader })
            .navigationTitle(DirectMessagesTexts.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if router.hasMemberSearch {
                    ToolbarItem(placement: .topBarTrailing) { NewMessageButton { startsNew = true } }
                }
            }
            .onChange(of: router.hasMemberSearch) { if !router.hasMemberSearch { startsNew = false } }
            .sheet(isPresented: $startsNew) { NewMessageSheet(session: session, direct: session.directMessages, router: router) }
    }

    /// The Foyer's card has no bar: the title as on the card beside it, in one line with it, and
    /// "Neue Nachricht" at its height (hub#255).
    private var cardHeader: some View {
        CardTitle(DirectMessagesTexts.title)
            .accessibilityIdentifier("directs.title")
            .padding(.trailing, 44 + 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, CardTitle.side)
            .overlay(alignment: .trailing) {
                if router.hasMemberSearch { NewMessageButton(onCard: true) { startsNew = true }.padding(.trailing, CardEdge.side) }
            }
            .padding(.top, CardTitle.top)
            .padding(.bottom, CardTitle.bottom)
            .background(Theme.background)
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
                               card: router.wide ? 0 : nil, goesBack: true)
        }
    }
}

extension View {
    /// The title of a screen that a row opened: in the bar on iPhone; on the Foyer's card, which has no
    /// bar, above the content, with the way back.
    @ViewBuilder func directTitle(_ title: String, wide: Bool) -> some View {
        if wide {
            background(Theme.background)
                .modifier(PageHeader {
                    CardHeader {
                        PageBackButton(id: "direct.back")
                        Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                            .accessibilityAddTraits(.isHeader)
                            .frame(maxWidth: .infinity)
                        // As wide as the way back: the title stands in the card's middle.
                        Color.clear.frame(width: 44, height: 1)
                    }
                })
        } else {
            navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        }
    }
}
#endif
