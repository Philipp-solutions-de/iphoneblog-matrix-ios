import SwiftUI

/// The wide layout's chat tabs (an iPad's regular-width window, `Router.wide`; Thorsten,
/// 2026-12-10), as the web chat has them: the Foyer (the #one rooms in a list, the open one beside
/// it), Threads, and the Mediathek. Native, Element's views for room and thread, as in
/// "one". A compact window has "one" instead: the room bar, the hub.
///
/// The Foyer: the rooms beside the open one (WideListDetail).
struct FoyerTab: View {
    @ObservedObject var router: Router
    @ObservedObject var session: ChatSession
    @ObservedObject private var roomList: RoomListModel

    init(router: Router, session: ChatSession) {
        self.router = router
        self.session = session
        roomList = session.rooms
    }

    /// The rooms a member can open, in #one's order.
    private var rooms: [ChatSession.OneRoom] { session.oneRooms.filter { !$0.locked } }

    /// A new choice in the sidebar starts its detail from the top.
    private var selection: Binding<Router.FoyerItem?> {
        Binding(get: { router.foyerSelection }, set: { item in
            router.foyerPath = []
            router.foyerSelection = item
        })
    }

    var body: some View {
        WideListDetail(listWidth: 300) {
            List(selection: selection) {
                ForEach(rooms) { room in
                    FoyerRoomRow(room: room, summary: roomList.rooms.first { $0.id == room.id })
                        .tag(Router.FoyerItem.room(room.id))
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        } detail: {
            NavigationStack(path: $router.foyerPath) {
                detailRoot
                    .navigationDestination(for: Router.ChatRoute.self) { route in
                        destination(route).miniPlayerRoom(router)
                    }
            }
        }
        .tint(Theme.teal)
        .task(id: session.isOneMember) { await session.loadOneRooms() }
        .onChange(of: session.oneRooms, initial: true) { chooseFirstRoom() }
    }

    /// Nothing chosen yet: the room last read in #one, else the first.
    private func chooseFirstRoom() {
        guard router.foyerSelection == nil else { return }
        let last = router.currentRoomID.flatMap { id in rooms.first { $0.id == id } }
        if let room = last ?? rooms.first { router.foyerSelection = .room(room.id) }
    }

    @ViewBuilder private var detailRoot: some View {
        switch router.foyerSelection {
        case .room(let id)?:
            let room = rooms.first { $0.id == id }
            ChatScreens.element.roomScreen(roomID: id, host: session)
                .id(id)
                .navigationTitle(room.map { FoyerRoomRow.hashName($0.name) } ?? "")
                .navigationBarTitleDisplayMode(.inline)
        case nil:
            ProgressView()
        }
    }

    @ViewBuilder private func destination(_ route: Router.ChatRoute) -> some View {
        switch route {
        case .thread(let thread):
            ResolvedThreadScreen(thread: thread, screens: ChatScreens.element, session: session, router: router)
        case .room(let id):
            ChatScreens.element.roomScreen(roomID: id, host: session).id(id)
        case .search(let roomIDs, let current):
            ChatSearchView(model: ChatSearchModel(session: session, roomIDs: roomIDs, current: current), router: router,
                           roomName: session.oneRooms.first { $0.id == current }?.name)
        default:
            EmptyView()
        }
    }
}

/// A room in the Foyer's sidebar: Philip's icon, the name, and its unread count ("@" for a mention).
private struct FoyerRoomRow: View {
    let room: ChatSession.OneRoom
    let summary: RoomSummary?

    private var name: String { room.name.hasPrefix("#") ? String(room.name.dropFirst()) : room.name }

    /// "#allgemein", as the web chat writes a room.
    static func hashName(_ name: String) -> String { name.hasPrefix("#") ? name : "#\(name)" }

    /// Philip's symbol; our own asset ones (`room.software`) draw nothing in a list's label, so
    /// the Foyer takes the web chat's cube for them.
    private var icon: Image {
        let symbol = OneRoomIcon.symbol(forRoom: name)
        return OneRoomIcon.custom.contains(symbol) ? Image(systemName: "cube") : Image(systemName: symbol)
    }

    var body: some View {
        Label {
            HStack {
                Text(Self.hashName(name))
                Spacer()
                if let summary, summary.unreadMentions > 0 {
                    Text("@").font(.subheadline.weight(.bold)).foregroundStyle(Theme.teal)
                } else if let summary, summary.unreadMessages > 0 {
                    Text(summary.unreadMessages > 99 ? "99+" : "\(summary.unreadMessages)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            icon
        }
        .accessibilityIdentifier("foyer.room.\(name)")
    }
}

/// Threads: every thread you take part in, newest activity first, beside the open one, as the
/// web chat has it (Thorsten, 2026-12-10). A tap in the list opens the thread on the right
/// (Router.openThread → `threadsSelection`).
struct ThreadsTab: View {
    @ObservedObject var router: Router
    @ObservedObject var session: ChatSession

    var body: some View {
        WideListDetail(listWidth: 400) {
            ChatScreens.element.threadsScreen(host: session)
        } detail: {
            NavigationStack {
                if let thread = router.threadsSelection {
                    ResolvedThreadScreen(thread: thread, screens: ChatScreens.element, session: session, router: router)
                        .id(thread)
                        .miniPlayerRoom(router)
                } else {
                    ContentUnavailableView("Kein Thread offen", systemImage: "bubble.left.and.text.bubble.right",
                                           description: Text("Wähle links einen Thread."))
                }
            }
        }
        .tint(Theme.teal)
    }
}

/// The Mediathek: its shelves and "Alle", in a tab of its own. An episode opens in the
/// page layer over every tab (Router.watching).
struct MediathekTab: View {
    @ObservedObject var router: Router
    @ObservedObject var session: ChatSession

    var body: some View {
        NavigationStack(path: $router.mediathekPath) {
            OneMediathekView(session: session, router: router, episodes: session.episodes)
                .navigationDestination(for: Router.ChatRoute.self) { route in
                    if case .videos = route {
                        VideosView(episodes: session.episodes, router: router).miniPlayerRoom(router)
                    }
                }
        }
        .task { await ProgressSync.shared.sync(force: false) }
    }
}

/// The wide layout's list tabs (Foyer, Threads, Für dich), as iPadOS 26 draws a list beside its
/// detail under a floating tab bar (Thorsten, 2026-12-10: "the iOS solution"): one surface up to
/// the top, the list as an inset panel with rounded corners below the tab bar, the open item
/// beside it. Nothing of either reaches into the tab bar's row.
struct WideListDetail<ListContent: View, Detail: View>: View {
    var listWidth: CGFloat = 360
    @ViewBuilder var list: () -> ListContent
    @ViewBuilder var detail: () -> Detail

    /// The floating tab bar's height below the status bar, plus a gap.
    static var tabBarClearance: CGFloat { 62 }

    var body: some View {
        HStack(spacing: 12) {
            list()
                .padding(.top, 8)
                .frame(width: listWidth)
                .background(Theme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .modifier(PanelGlass())
            detail()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .padding(.horizontal, 12)
        // Below the floating tab bar, which does not count into this view's safe area.
        .padding(.top, Self.tabBarClearance)
        .padding(.bottom, 12)
        .background(Theme.background.ignoresSafeArea())
    }
}

/// The panel's edge: Liquid Glass on iOS 26 and later, a hairline before.
private struct PanelGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        } else {
            content.overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.quaternary))
        }
    }
}
