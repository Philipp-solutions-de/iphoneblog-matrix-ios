import SwiftUI

/// The #one tab for everyone (Thorsten, 2026-11-16): members get the #one rooms; signed
/// out, a neutral sign-in; signed in without #one, "Nur für #one-Mitglieder" with the account
/// actions Apple asks for (there is no Ich tab for them). No price, no way to buy, no hint.
struct OneChatGate: View {
    @ObservedObject var router: Router
    let session: ChatSession?

    var body: some View {
        Group {
            if let session, router.isMember {
                OneChatTab(router: router, session: session)
            } else if let session {
                OneMembersOnly(session: session, router: router)
            } else {
                OneSignIn(router: router)
            }
        }
        // Teal inside, as everywhere (Thorsten, 2026-12-04: "zu viel rot"; Theme, "The #one
        // tint"): the tab bar tints the #one tab red, and that tint would reach every control here.
        .environment(\.oneTint, true)
        .tint(Theme.teal)
    }
}

/// Signed out (spec-ios.md "Screens (not a member)"): the "#" mark, "#one", one line and the
/// sign-in. No price, no buy hint, no "Mitglied werden", no link to the offer (App Store
/// reader rule).
struct OneSignIn: View {
    @ObservedObject var router: Router

    var body: some View {
        VStack(spacing: 0) {
            OneGateTitle()
            Spacer()
            VStack(spacing: 14) {
                OneMark()
                Text("#one").font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.ink)
                Text("Melde dich mit deinem iPhoneBlog-Konto an, um #one zu öffnen.")
                    .font(Theme.Font.reading)
                    .foregroundStyle(Theme.ink2)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("one.gate.text")
                Button { router.showSignIn = true } label: {
                    Text("Anmelden").frame(maxWidth: .infinity, minHeight: Theme.Size.buttonHeight)
                }
                // Neutral in #one (Kyrios, 2026-12-05).
                .buttonStyle(FilledButton(fill: Theme.neutralButton))
                .accessibilityIdentifier("one.signIn")
                .padding(.top, 8)
            }
            .padding(.horizontal, 28)
            Spacer()
            LegalLinks(router: router)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

/// Signed in without #one (spec): "Kein Zugang zu #one", the account's name, and a way to use
/// another account. Account deletion stays reachable as a quiet link: there is no Ich tab
/// for them (App Store 5.1.1(v)).
struct OneMembersOnly: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    @State private var confirmSwitch = false
    @State private var deleting = false

    var body: some View {
        VStack(spacing: 0) {
            OneGateTitle()
            Spacer()
            VStack(spacing: 14) {
                OneMark()
                Text("Kein Zugang zu #one").font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.ink)
                Text("Das Konto \(session.displayName ?? MentionsModel.localpart(session.userID)) hat keinen Zugang zu #one.")
                    .font(Theme.Font.reading)
                    .foregroundStyle(Theme.ink2)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("one.gate.text")
                Button { confirmSwitch = true } label: {
                    Text("Mit anderem Konto anmelden").frame(maxWidth: .infinity, minHeight: Theme.Size.smallButtonHeight)
                }
                .buttonStyle(OutlineButton(stroke: Theme.line, text: Theme.ink))
                .accessibilityIdentifier("one.signOut")
                .padding(.top, 8)
            }
            .padding(.horizontal, 28)
            Spacer()
            Button("Konto löschen") { deleting = true }
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.ink3)
                .accessibilityIdentifier("one.deleteAccount")
                .padding(.bottom, 10)
            LegalLinks(router: router)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .confirmationDialog("Auf diesem Gerät abmelden und mit einem anderen Konto anmelden?", isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button("Abmelden", role: .destructive) {
                Task {
                    await model.signOut()
                    router.tab = .chat
                    router.showSignIn = true
                }
            }
        }
        .sheet(isPresented: $deleting) { AccountDeletionSheet(model: model, router: router) }
    }
}

/// The large title "#one" at the top of the gates, in the #one red, as the hub has it (Thorsten, 2026-12-06).
private struct OneGateTitle: View {
    var body: some View {
        Text("#one")
            .font(Theme.Font.screenTitle)
            .foregroundStyle(Theme.coral)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The "#" mark in the #one red (Thorsten, 2026-12-06: it was teal).
private struct OneMark: View {
    var body: some View {
        Text("#")
            .font(.system(size: 40, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: Theme.Size.lockCircle, height: Theme.Size.lockCircle)
            .background(Theme.coral, in: RoundedRectangle(cornerRadius: 20))
            .accessibilityHidden(true)
    }
}

/// Datenschutz and Impressum, for those who have no Ich tab.
private struct LegalLinks: View {
    @ObservedObject var router: Router

    var body: some View {
        HStack(spacing: 18) {
            Button("Datenschutz") { if let url = URL(string: Brand.oauthPolicyURI) { router.presentedURL = url } }
            Button("Impressum") { if let url = URL(string: Brand.imprintURL) { router.presentedURL = url } }
        }
        .font(Theme.Font.footnote)
        .foregroundStyle(Theme.ink3)
        .padding(.bottom, 20)
    }
}

/// #one for members: the hub at the root (variant A, Thorsten 2026-11-18), with Chat, Videos and
/// an episode pushed on it. Chat is the room bar from room-nav variant A (Thorsten, 2026-11-17):
/// the #one rooms with their unread counts, the open room below. A tap switches rooms; Chat opens
/// the last room read; the bar's unread dots lead to the next room (no "Weiter" bar, Thorsten
/// 2026-11-20); the search looks in all rooms.
struct OneChatTab: View {
    @ObservedObject var router: Router
    @ObservedObject var session: ChatSession
    @ObservedObject private var episodes: EpisodesModel
    @ObservedObject private var players = EpisodePlayers.shared
    @ObservedObject private var connection = ConnectionStatus.shared

    init(router: Router, session: ChatSession) {
        self.router = router
        self.session = session
        episodes = session.episodes
    }

    var body: some View {
        NavigationStack(path: $router.chatPath) {
            OneHubView(session: session, router: router, episodes: episodes)
                .safeAreaInset(edge: .top) { PushPrimerSlot() }
                .modifier(OneNavigationBar())
                .navigationDestination(for: Router.ChatRoute.self) { route in
                    destination(route)
                        .modifier(OneNavigationBar())
                }
        }
        .task(id: session.isOneMember) { await session.loadOneRooms() }
        // A room the bar hides (#releases) is never the room the tab comes back to: once the chat
        // left the stack, or at launch, the bar's first room is the last one read.
        .onChange(of: session.oneRooms, initial: true) { forgetHiddenRoom() }
        .onChange(of: router.chatPath) { forgetHiddenRoom() }
        // Opening #one fetches the places watched on other devices (ADR-0001 §7).
        .task { await ProgressSync.shared.sync(force: false) }
        // Back online, or "Nochmal": the videos and rooms that did not load try again.
        .onChange(of: connection.cameBack) {
            Task {
                if episodes.error != nil || episodes.episodes.isEmpty { await episodes.load() }
                if session.oneRooms.isEmpty { await session.loadOneRooms() }
            }
        }
    }

    private func forgetHiddenRoom() {
        guard !router.chatPath.contains(.chat), let id = router.currentRoomID,
              let room = session.oneRooms.first(where: { $0.id == id }), !OneRoomBar.shows(room) else { return }
        router.currentRoomID = session.oneRooms.first(where: OneRoomBar.shows)?.id
    }

    @ViewBuilder
    private func destination(_ route: Router.ChatRoute) -> some View {
        switch route {
        case .chat:
            OneRoomView(session: session, router: router, screens: ChatScreens.element)
        case .videos:
            VideosView(episodes: episodes, router: router)
        case .episode(let episode):
            EpisodeView(episode: episode, player: players.player(for: episode), router: router) { [players] in
                // Only when the page left the stack, not when something covers it.
                if !router.chatPath.contains(.episode(episode)) { players.close(episode) }
            }
        case .room(let roomID):
            ChatScreens.element.roomScreen(roomID: roomID, host: session).id(roomID)
        case .thread(let thread):
            ResolvedThreadScreen(thread: thread, screens: ChatScreens.element, session: session, router: router)
        case .threads:
            ChatScreens.element.threadsScreen(host: session)
                .navigationTitle("Threads")
                .navigationBarTitleDisplayMode(.inline)
        case .video(let postID, let seconds, let page):
            SearchVideoPage(postID: postID, seconds: seconds, page: page, episodes: episodes, players: players, router: router)
        case .search(let roomIDs, let current):
            ChatSearchView(model: ChatSearchModel(session: session, roomIDs: roomIDs, current: current), router: router,
                           roomName: session.oneRooms.first { $0.id == current }?.name)
        }
    }
}

/// The room bar and the open room: in "one" on Element's views, in "two" on ours (`screens`).
struct OneRoomView: View {
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    @ObservedObject private var roomList: RoomListModel
    let screens: ChatScreenProviding

    init(session: ChatSession, router: Router, screens: ChatScreenProviding) {
        self.session = session
        self.router = router
        self.screens = screens
        roomList = session.rooms
    }

    /// The open room: the last one read, else the bar's first room.
    private var current: String? {
        if let id = router.currentRoomID, session.oneRooms.contains(where: { $0.id == id }) { return id }
        return barRooms.first?.id ?? session.oneRooms.first?.id
    }

    /// The rooms the bar offers (`OneRoomBar`); a room outside it, #releases opened from the hub,
    /// shows no bar at all.
    private var barRooms: [ChatSession.OneRoom] { session.oneRooms.filter(OneRoomBar.shows) }

    private func summary(_ id: String) -> RoomSummary? { roomList.rooms.first { $0.id == id } }

    var body: some View {
        VStack(spacing: 0) {
            if barRooms.contains(where: { $0.id == current }) {
                RoomBar(rooms: barRooms, current: current, summary: summary) { router.openRoom($0) }
            }
            if let current {
                screens.roomScreenUnderBar(roomID: current, host: session)
                    .id(current)
            } else {
                ProgressView().frame(maxHeight: .infinity)
            }
        }
        .background(Theme.background)
        .navigationTitle("Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The open room as the title, the chips back under the bar (Thorsten, 2026-12-06: the
            // chips beside back and search did not look right; "#allgemein" on top instead of "Chat").
            ToolbarItem(placement: .principal) {
                Text(session.oneRooms.first { $0.id == current }.map { "#" + $0.name } ?? "Chat")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { router.openSearch(in: session.oneRooms.map(\.id), current: current) } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel("In #one suchen")
                .accessibilityIdentifier("chat-search")
            }
        }
        .onAppear { if router.currentRoomID == nil, let current { router.currentRoomID = current } }
    }
}

/// The #one rooms as pills, tap only (no swipe between rooms): the open room with icon and name,
/// the others as icons with a dot for news; the open one counts its unread, with "@" for a
/// mention and 99+ as the cap. A room with news that is scrolled out of sight (many rooms) leaves
/// a teal dot at that edge.
private struct RoomBar: View {
    let rooms: [ChatSession.OneRoom]
    let current: String?
    let summary: (String) -> RoomSummary?
    let select: (String) -> Void

    @State private var frames: [String: CGRect] = [:]
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func unread(_ id: String) -> Int { summary(id)?.unreadMessages ?? 0 }

    private var hiddenNews: (left: Bool, right: Bool) {
        var left = false, right = false
        for room in rooms where unread(room.id) > 0 && room.id != current {
            guard let frame = frames[room.id] else { continue }
            if frame.minX < 0 { left = true }
            if frame.maxX > width { right = true }
        }
        return (left, right)
    }

    var body: some View {
        // One row across the width, as in Mail; with more rooms than fit, the row scrolls.
        ViewThatFits(in: .horizontal) {
            row.accessibilityIdentifier("one.roomBar")
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) { row }
                    .accessibilityIdentifier("one.roomBar")
                    .onChange(of: current) { _, id in
                        guard let id else { return }
                        if reduceMotion { proxy.scrollTo(id) } else { withAnimation { proxy.scrollTo(id) } }
                    }
            }
        }
        .coordinateSpace(name: "roomBar")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay(alignment: .leading) { if hiddenNews.left { edgeDot.padding(.leading, 3) } }
        .overlay(alignment: .trailing) { if hiddenNews.right { edgeDot.padding(.trailing, 3) } }
        .background(Theme.background)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var row: some View {
        HStack(spacing: 8) {
            ForEach(rooms) { room in
                chip(room)
                    .id(room.id)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("roomBar")) } action: { frames[room.id] = $0 }
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, 8)
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: current)
    }

    private var edgeDot: some View {
        Circle().fill(Theme.teal).frame(width: 8, height: 8)
            .accessibilityElement()
            .accessibilityLabel("Weitere Räume mit Neuem")
            .accessibilityIdentifier("one.roomBar.moreNews")
    }

    /// Like the category tabs in Apple Mail (Thorsten, 2026-12-06): the open room's pill shows
    /// its icon and name on the darker #one red (coralButton, 4.6:1 for the white text) and takes
    /// the rest of the row; every other room is a
    /// light capsule of one width with only its icon in grey and, with news, a dot at the icon's
    /// corner. Switching rooms grows the new pill and shrinks the old one.
    private func chip(_ room: ChatSession.OneRoom) -> some View {
        let selected = room.id == current
        let count = unread(room.id)
        let mentions = summary(room.id)?.unreadMentions ?? 0
        return Button { select(room.id) } label: {
            HStack(spacing: 6) {
                Image(systemName: OneRoomIcon.symbol(forRoom: room.name))
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 20)
                    .overlay(alignment: .topTrailing) {
                        if !selected && count > 0 {
                            Circle().fill(Theme.teal)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(Theme.roomPill, lineWidth: 1.5))
                                .offset(x: 3, y: -2)
                        }
                    }
                if selected {
                    Text("#\(room.name)")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                    if count > 0 { badge(count: count, mentions: mentions) }
                }
            }
            .foregroundStyle(selected ? .white : Theme.ink3)
            .padding(.horizontal, selected ? 14 : 0)
            .frame(width: selected ? nil : 48, height: 36)
            .frame(maxWidth: selected ? .infinity : nil)
            .background(selected ? Theme.coralButton : Theme.roomPill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .layoutPriority(selected ? 1 : 0)
        .accessibilityLabel(count > 0 ? "\(room.name), \(count) ungelesen" + (mentions > 0 ? ", Erwähnung" : "") : room.name)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("one-room")
    }

    /// The open room's unread count, "@" first for a mention, 99+ as the cap.
    private func badge(count: Int, mentions: Int) -> some View {
        HStack(spacing: 2) {
            if mentions > 0 { Text("@") }
            Text(count > 99 ? "99+" : "\(count)")
        }
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(Theme.coralText)
        .padding(.horizontal, 6)
        .frame(minWidth: 20, minHeight: 20)
        .background(Color.white, in: Capsule())
    }
}


/// One navigation bar for every screen in #one: opaque, in the page's colour. The room screen
/// set it and the hub under it did not, so a back swipe from a room changed the bar's look
/// halfway and the back button jumped to the screen's edge (phlp, #bugs 2026-12-04, "Der zurück
/// Pfeil springt an den Rand beim zurück swipen"). The Blog tab, whose swipe is smooth, sets it on
/// both of its screens.
private struct OneNavigationBar: ViewModifier {
    func body(content: Content) -> some View {
        content
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}
