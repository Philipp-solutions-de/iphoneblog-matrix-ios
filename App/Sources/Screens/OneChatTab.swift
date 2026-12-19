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
        OneGate(heading: "#one", text: "Melde dich mit deinem iPhoneBlog-Konto an, um #one zu öffnen.", router: router) {
            Button { router.showSignIn = true } label: {
                Text("Anmelden").frame(maxWidth: .infinity, minHeight: Theme.Size.buttonHeight)
            }
            // Neutral in #one (Kyrios, 2026-12-05).
            .buttonStyle(FilledButton(fill: Theme.neutralButton))
            .accessibilityIdentifier("one.signIn")
        }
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
        OneGate(heading: "Kein Zugang zu #one",
                text: "Das Konto \(session.displayName ?? MentionsModel.localpart(session.userID)) hat keinen Zugang zu #one.",
                router: router) {
            Button { confirmSwitch = true } label: {
                Text("Mit anderem Konto anmelden").frame(maxWidth: .infinity, minHeight: Theme.Size.smallButtonHeight)
            }
            .buttonStyle(OutlineButton(stroke: Theme.line, text: Theme.ink))
            .accessibilityIdentifier("one.signOut")
        } footer: {
            Button("Konto löschen") { deleting = true }
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.ink3)
                .accessibilityIdentifier("one.deleteAccount")
                .padding(.bottom, 10)
        }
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

/// The layout both gates share: the title, the "#" mark, a heading, one line, one button, and
/// the legal links at the foot, with `footer` above them.
private struct OneGate<Action: View, Footer: View>: View {
    let heading: String
    let text: String
    let router: Router
    let action: Action
    let footer: Footer

    init(heading: String, text: String, router: Router, @ViewBuilder action: () -> Action,
         @ViewBuilder footer: () -> Footer = { EmptyView() }) {
        self.heading = heading
        self.text = text
        self.router = router
        self.action = action()
        self.footer = footer()
    }

    var body: some View {
        VStack(spacing: 0) {
            OneGateTitle()
            Spacer()
            VStack(spacing: 14) {
                OneMark()
                Text(heading).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.ink)
                Text(text)
                    .font(Theme.Font.reading)
                    .foregroundStyle(Theme.ink2)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("one.gate.text")
                action
                    .padding(.top, 8)
            }
            .padding(.horizontal, 28)
            Spacer()
            footer
            LegalLinks(router: router)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

/// The large title "#one" at the top of the gates, in the #one red, as the hub has it (2026-12-06).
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
            Button("Datenschutz") { router.presentedURL = LegalPage.privacy.url }
            Button("Impressum") { router.presentedURL = LegalPage.imprint.url }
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
    /// Wide on an iPad's full screen and wide windows: the Mediathek (LayoutMode).
    @Environment(\.layoutMode) private var layout
    @Environment(\.scenePhase) private var scenePhase

    init(router: Router, session: ChatSession) {
        self.router = router
        self.session = session
        episodes = session.episodes
    }

    var body: some View {
        NavigationStack(path: $router.places.chatPath) {
            root
                .safeAreaInset(edge: .top) {
                    VStack(spacing: 0) {
                        RulesNoticeSlot { router.presentedURL = LegalPage.rules.url }
                    }
                }
                .modifier(OneNavigationBar())
                .navigationDestination(for: Router.ChatRoute.self) { route in
                    destination(route)
                        .modifier(OneNavigationBar())
                        .miniPlayerRoom(router)
                }
        }
        .task(id: session.isOneMember) { await session.loadOneRooms() }
        // An empty room list (an access outage on the server, issue 253) tries again whenever the
        // tab appears or the app comes back to the front.
        .onAppear { Task { await session.reloadOneRoomsIfEmpty() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await session.reloadOneRoomsIfEmpty() } }
        }
        // A room the bar hides (#releases) is never the room the tab comes back to: once the chat
        // left the stack, or at launch, the bar's first room is the last one read.
        .onChange(of: session.oneRooms, initial: true) { forgetHiddenRoom() }
        .onChange(of: router.places.chatPath) { forgetHiddenRoom() }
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
        guard !router.places.chatPath.contains(.chat), let id = router.currentRoomID,
              let room = session.oneRooms.first(where: { $0.id == id }), !OneRoomBar.shows(room) else { return }
        router.currentRoomID = session.oneRooms.first(where: OneRoomBar.shows)?.id
    }

    /// The Mediathek on an iPad in a regular-width window, else the hub with the cover flow. A
    /// window that turns compact (Split View, Stage Manager) changes the root and keeps what is
    /// pushed on it.
    @ViewBuilder
    private var root: some View {
        if layout.isWide {
            OneMediathekView(session: session, router: router, episodes: episodes)
        } else {
            // The stack's root keeps the mini player's room itself (ios#459): the room the tab
            // keeps on its NavigationStack did not reach the hub's scroll view, and its last row
            // of tiles stayed under the card.
            OneHubView(session: session, router: router, episodes: episodes)
                .miniPlayerRoom(router)
        }
    }

    @ViewBuilder
    private func destination(_ route: Router.ChatRoute) -> some View {
        switch route {
        case .chat:
            OneRoomView(session: session, router: router, screens: ChatScreens.element)
        case .videos:
            VideosView(episodes: episodes, router: router)
        default:
            // A thread over the room, which has no navigation bar: the thread's header is part of
            // its page, so the back swipe moves arrow, title and menu with it (#330).
            chatRouteScreen(route, screens: ChatScreens.element, session: session, router: router,
                            headerInPage: router.places.chatPath.firstIndex(of: route).map { $0 > 0 && router.places.chatPath[$0 - 1] == .chat } ?? false)
        }
    }
}

/// The screen of a step on a chat stack, the same in #one, the Foyer and "two": a room, a thread,
/// the Threads list, a search in rooms. The hub's own steps (Chat, Videos) are the #one tab's and
/// show nothing here. A function, not a view, so it draws as part of the tab that calls it.
@MainActor @ViewBuilder
func chatRouteScreen(_ route: Router.ChatRoute, screens: ChatScreenProviding, session: ChatSession, router: Router,
                     headerInPage: Bool = false) -> some View {
    switch route {
    case .room(let roomID):
        screens.roomScreen(roomID: roomID, host: session).id(roomID)
    case .thread(let thread):
        ResolvedThreadScreen(thread: thread, screens: screens, session: session, router: router, headerInPage: headerInPage)
    case .threads:
        screens.threadsScreen(host: session)
            .navigationTitle("Threads")
            .navigationBarTitleDisplayMode(.inline)
    case .search(let roomIDs, let current):
        ChatSearchView(model: ChatSearchModel(session: session, roomIDs: roomIDs, current: current), router: router,
                       roomName: session.oneRooms.first { $0.id == current }?.name)
    case .discussion(let root):
        DiscussionView(route: .thread(rootEventID: root), session: session, router: router)
    case .chat, .videos:
        EmptyView()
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
    /// gets the bar's back button and its name, without pills (ios#354).
    private var barRooms: [ChatSession.OneRoom] { session.oneRooms.filter(OneRoomBar.shows) }

    private func summary(_ id: String) -> RoomSummary? { roomList.rooms.first { $0.id == id } }

    /// The hidden "Pill-Stil" switch: a long press on the room's title (debug builds only).
    @AppStorage(RoomPillStyle.key) private var storedPillStyle = RoomPillStyle.standard.rawValue

    /// Debug builds follow the hidden switch; every other build shows the standard.
    private var pillStyle: RoomPillStyle {
        #if DEBUG
        RoomPillStyle(rawValue: storedPillStyle) ?? .standard
        #else
        .standard
        #endif
    }

    @ViewBuilder private var bar: some View {
        if barRooms.contains(where: { $0.id == current }) {
            RoomBar(rooms: barRooms, current: current, summary: summary, style: pillStyle,
                    menu: openVariants) { router.open(.room($0)) }
        } else if let room = session.oneRooms.first(where: { $0.id == current }) {
            // Without it, #releases and #bugs had no name and no way back but the edge swipe
            // (ios#354).
            RoomBar(rooms: [], current: current, summary: summary, style: pillStyle,
                    menu: openVariants, select: { router.open(.room($0)) }, outside: room)
        }
    }

    /// The Glass style's bar height, for the room's inset under it.
    @State private var floatingBarHeight: CGFloat = 0

    // MARK: Switching rooms

    /// The rooms on screen: the one shown and, while it loads, the next one, hidden. A switch
    /// used to throw the room away at once (`.id`), and the next one showed its spinner on a bare
    /// background before its messages popped in: the flash on every switch (2026-12-07). Now the
    /// last room stays up until the next one is ready, then they swap at once: no animation
    /// (Thorsten tried ten on 2026-12-07 and kept none; the pills carry the motion).
    @State private var layers: [String] = []
    /// The room in front, nil until the first one is set.
    @State private var front: String?
    /// The rooms whose screen has loaded.
    @State private var loaded: Set<String> = []

    private func show(_ id: String?) {
        guard let id else { layers = []; front = nil; return }
        guard let old = front else { layers = [id]; front = id; return }
        guard id != old else { layers = [id]; return }
        // A room still loading from an earlier tap is dropped; the one in front stays.
        layers = [old, id]
        if loaded.contains(id) { swap(to: id) }
    }

    private func ready(_ id: String) {
        loaded.insert(id)
        if id == layers.last, id != front { swap(to: id) }
    }

    private func swap(to id: String) {
        guard let old = front else { front = id; return }
        front = id
        layers.removeAll { $0 == old }
        loaded.remove(old)
    }

    private func layer(_ id: String) -> some View {
        let inFront = id == front
        let glassBar = pillStyle == .glass && barRooms.contains(where: { $0.id == id })
        return screens.roomScreenUnderFloatingBar(roomID: id, host: session, barHeight: glassBar ? floatingBarHeight : 0,
                                                  onReady: { ready(id) })
            .opacity(inFront ? 1 : 0)
            .zIndex(inFront ? 1 : 0)
            .allowsHitTesting(inFront)
            .accessibilityHidden(!inFront)
    }

    @ViewBuilder private var room: some View {
        if current != nil {
            ZStack {
                ForEach(layers, id: \.self) { layer($0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        } else {
            ProgressView().frame(maxHeight: .infinity)
        }
    }

    var body: some View {
        Group {
            switch pillStyle {
            case .teal:
                VStack(spacing: 0) {
                    bar
                    room
                }
            case .glass:
                // The bar floats over the room: the messages run on behind the glass, and the
                // inset keeps the oldest one reachable below it (2026-12-06).
                ZStack(alignment: .top) {
                    room
                    bar.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { floatingBarHeight = $0 }
                }
            }
        }
        .background(Theme.background)
        .onChange(of: current, initial: true) { _, id in show(id) }
        // The back button pushed onto the screens above this one.
        .navigationTitle("Foyer")
        // No bar above the pills (2026-12-07: "remove the top line"): the pills sit right under
        // the status bar, the open one naming the room; search is in the Suche tab, the hub one
        // tap on the "one" tab away.
        .toolbar(.hidden, for: .navigationBar)
        // Hiding the bar turned UIKit's back swipe off (its edge swipe gets no touches here
        // then): a swipe to the right from the left edge goes back to the hub.
        .background(InteractiveBackSwipe())
        #if DEBUG
        .sheet(isPresented: $showVariants) { variants }
        #endif
        .onAppear { if router.currentRoomID == nil, let current { router.currentRoomID = current } }
    }

    // MARK: Design variants (debug builds)

    #if DEBUG
    @State private var showVariants = false

    /// The pill style, to compare on the phone (2026-12-06). A long press on the open
    /// pill opens it: the title it sat on is gone, and a context menu on the pills would take the
    /// lens's long press.
    private var variants: some View {
        NavigationStack {
            Form {
                Picker("Pill-Stil", selection: $storedPillStyle) {
                    ForEach(RoomPillStyle.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
            }
            .navigationTitle("Varianten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { showVariants = false } }
            }
        }
        .presentationDetents([.medium, .large])
    }
    #endif

    private func openVariants() {
        #if DEBUG
        showVariants = true
        #endif
    }
}

/// The #one rooms as pills, tap only (no swipe between rooms), like the category tabs in Apple
/// Mail (2026-12-06): the open room's pill shows icon and name in teal and takes the rest
/// of the row; every other room is a light capsule of one width with its icon in grey and, with
/// news, a dot at the icon's corner. The open one counts its unread, with "@" for a mention and
/// 99+ as the cap. A room with news scrolled out of sight (many rooms) leaves a teal dot at that edge.
///
/// Smooth on a tap (Thorsten: "der Resize ruckelt"): every pill's width is computed here, not
/// measured, so nothing re-measures while it animates; one spring moves the teal capsule
/// (matchedGeometryEffect), resizes the pills and scrolls to the new one in one transaction; the
/// room below, a whole timeline to build, changes only as the spring arrives (0.28 s), so building
/// it never stalls the animation. No state is written per frame: the edge dots follow visibility
/// changes, not frames.
private struct RoomBar: View {
    let rooms: [ChatSession.OneRoom]
    let current: String?
    let summary: (String) -> RoomSummary?
    let style: RoomPillStyle
    /// A long press on the open pill: the design variants (debug builds).
    let menu: () -> Void
    let select: (String) -> Void
    /// A room the pills leave out (`OneRoomBar`): the back button and its name in their place.
    var outside: ChatSession.OneRoom? = nil

    /// The pill shown as open: moves at once on a tap; `current` follows after the spring.
    @State private var shown: String?
    @State private var width: CGFloat = 0
    @State private var visible: Set<String> = []
    /// Glass: raised on every pick, for the light tick.
    @State private var taps = 0
    /// Lens: where the finger is along the row while it holds and drags; nil otherwise.
    @State private var lensX: CGFloat?
    /// Lens: when it came up, and whether it ever left the open pill; held on the open pill
    /// alone, it is a long press there (the variants).
    @State private var lensSince: Date?
    @State private var lensMoved = false
    /// True while the lens is held. Resets on release and also when the scroll view cancels the
    /// drag, where `onEnded` never comes; the room under the lens is picked on that reset.
    @GestureState private var lensHeld = false
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The back button at the row's left goes back to the hub (the screen this one was pushed on).
    @Environment(\.dismiss) private var dismiss

    /// Teal: the pills' spring.
    private static let spring = Animation.spring(duration: 0.32, bounce: 0.12)
    /// Glass: one spring for all of it (2026-12-07): the teal glides, the old pill's label folds
    /// away while the new one's unfolds, and the lens settles, so width and text arrive together.
    static let glide = Animation.spring(duration: 0.45, bounce: 0.2)
    private static let roomDelay: TimeInterval = 0.28
    private static let height: CGFloat = 36
    /// The back button: the system's 44 pt bar button.
    private static let backSize: CGFloat = 44
    private static let spacing: CGFloat = 8
    /// The other rooms' pills: up to 96 when there is room, down to an icon-only 48, so the open
    /// pill and three others fit on an iPhone (2026-12-08: "four pills, make it fit").
    private static let inactive: ClosedRange<CGFloat> = 48...96
    private static let font = UIFont.systemFont(ofSize: 15, weight: .semibold)
    private static let badgeFont = UIFont.systemFont(ofSize: 12, weight: .bold)
    /// How much the lens magnifies the label under it.
    private static let lensZoom: CGFloat = 1.15
    /// How long the lens stays on the open pill for the long press, after it came up (0.25 s).
    private static let menuHold: TimeInterval = 0.45

    private var open: String? { shown ?? current }
    /// The lens and the gliding teal: Glass, without Reduce Motion.
    private var lensOn: Bool { style.isGlass && !reduceMotion }
    private func unread(_ id: String) -> Int { summary(id)?.unreadMessages ?? 0 }
    private func mentions(_ id: String) -> Int { summary(id)?.unreadMentions ?? 0 }

    // MARK: Widths

    private static func textWidth(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Label and padding of a room's open pill, without its count. The open pill has no icon
    /// (2026-12-08: "remove the icon for the active pill"): its name says which room it is.
    private static func labelWidth(_ room: ChatSession.OneRoom) -> CGFloat {
        14 + textWidth("#\(room.name)", font) + 14
    }

    private func badgeWidth(_ id: String) -> CGFloat {
        let count = unread(id)
        guard count > 0 else { return 0 }
        let text = (mentions(id) > 0 ? "@" : "") + (count > 99 ? "99+" : "\(count)")
        return 6 + max(20, Self.textWidth(text, Self.badgeFont) + 12)
    }

    /// What unfolds in the icon's place: the name and the count.
    private func revealWidth(_ room: ChatSession.OneRoom) -> CGFloat {
        Self.textWidth("#\(room.name)", Self.font) + badgeWidth(room.id)
    }

    /// One width for every other room, the same whichever room is open, so a tap resizes only the
    /// two pills that swap: what the widest open pill leaves, within `inactive`.
    private var inactiveWidth: CGFloat {
        guard rooms.count > 1 else { return Self.inactive.upperBound }
        let widest = rooms.map(Self.labelWidth).max() ?? 0
        let others = CGFloat(rooms.count - 1)
        let free = width - Self.spacing - Theme.Space.page - others * Self.spacing - widest
        // 6 points narrower than the room allows: the open pill gets what they give (Thorsten,
        // 2026-12-10: "the others a little smaller, the active one a little wider").
        return min(Self.inactive.upperBound, max(Self.inactive.lowerBound, (free / others).rounded(.down))) - 6
    }

    /// The open pill: what the row leaves beside three other pills. On a small iPhone or with
    /// Display Zoom that can be less than the name: the name ends in "…" rather than pushing the
    /// fourth pill off the row (2026-12-08), down to `minOpen`. A fifth room and more scroll.
    private var openWidth: CGFloat { openWidth(open) }

    /// The open pill never gets narrower than this: "#allg…" and a count still read.
    private static let minOpen: CGFloat = 84

    private func openWidth(_ open: String?) -> CGFloat {
        guard let open, rooms.contains(where: { $0.id == open }) else { return 0 }
        let others = CGFloat(min(rooms.count - 1, 3))
        let rest = width - Self.spacing - Theme.Space.page - others * (inactiveWidth + Self.spacing)
        return max(Self.minOpen, rest.rounded(.down))
    }

    /// Where a room's pill sits in the row (from the row's leading edge) with `open` open.
    private func span(of id: String?, open: String?) -> ClosedRange<CGFloat> {
        var x: CGFloat = 0
        for room in rooms {
            let w = room.id == open ? openWidth(open) : inactiveWidth
            if room.id == id { return x...(x + w) }
            x += w + Self.spacing
        }
        return 0...0
    }

    /// The room whose pill is under `x` along the row.
    private func room(at x: CGFloat) -> String? {
        rooms.first { span(of: $0.id, open: open).contains(x) }?.id
    }

    // MARK: Edge dots

    private var hiddenNews: (left: Bool, right: Bool) {
        let ids = rooms.map(\.id)
        guard let first = ids.firstIndex(where: visible.contains),
              let last = ids.lastIndex(where: visible.contains) else { return (false, false) }
        var left = false, right = false
        for (index, id) in ids.enumerated() where id != open && unread(id) > 0 && !visible.contains(id) {
            if index < first { left = true }
            if index > last { right = true }
        }
        return (left, right)
    }

    // MARK: Views

    var body: some View {
        // Back at the row's left (2026-12-08: "the back button in the pills row, at the left"),
        // as Mail puts it beside its category pills; the pills scroll beside it.
        HStack(spacing: 0) {
            backButton
                .padding(.leading, Theme.Space.page)
            if let outside {
                Text("#\(outside.name)")
                    .font(Font(Self.font))
                    .foregroundStyle(style.isGlass ? Color.primary : Theme.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: Self.backSize, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("one.roomBar.title")
            } else {
                pills
            }
        }
        // A gap under the status bar (2026-12-07); inside the fade, which still runs up behind it.
        .padding(.top, 15)
        // Teal: a solid bar with its hairline. Glass: "double glass" as in Mail's top area
        // (RoomBarGlass: lighter and fading out well below the pills since #257).
        // (2026-12-07): the system's bar material behind the status bar and the pills, so the
        // messages blur and dim as they run under it and the pills' own glass sits on a calm
        // strip, not on readable text. Its lower edge fades out. The material follows light and
        // dark, and turns solid with Reduce Transparency. (UIKit's scroll edge effect draws
        // nothing on the timeline: its table is flipped.)
        .background {
            if style == .teal {
                Theme.background.ignoresSafeArea(edges: .top)
            } else {
                RoomBarGlass()
            }
        }
        .overlay(alignment: .bottom) { if style == .teal { Rectangle().fill(Theme.line).frame(height: 1) } }
    }

    /// The system's back button as iOS 26 draws it in a navigation bar: a 44 pt glass circle with
    /// the backward chevron, larger than the pills (2026-12-08: "the original iOS back button").
    private var backButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.backward")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(style.isGlass ? Color.primary : Theme.ink)
                .frame(width: Self.backSize, height: Self.backSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(BackButtonSurface(glass: style.isGlass))
        .accessibilityLabel("Zurück")
        .accessibilityIdentifier("one.roomBar.back")
    }

    private var pills: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                GlassPills(glass: style.isGlass, spacing: Self.spacing) {
                    HStack(spacing: Self.spacing) {
                        ForEach(rooms) { room in
                            chip(room, proxy: proxy)
                                .id(room.id)
                                .onScrollVisibilityChange(threshold: 0.6) { seen in
                                    if seen { visible.insert(room.id) } else { visible.remove(room.id) }
                                }
                        }
                    }
                    .simultaneousGesture(lensGesture, including: lensOn ? .all : .subviews)
                    .onChange(of: lensHeld) { _, held in if !held { releaseLens(proxy) } }
                }
                // Outside the glass container, which draws its glass over what it holds: the teal
                // under the row, the open pill's label on top of it; the lens over everything.
                .background(alignment: .leading) { if lensOn { movingTealCapsule } }
                .overlay(alignment: .leading) { if let lensX { lens(at: lensX) } }
                // The back button sits at the left, one pill gap away.
                .padding(.leading, Self.spacing)
                .padding(.trailing, Theme.Space.page)
                .padding(.vertical, 8)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .sensoryFeedback(.impact(weight: .light), trigger: taps)
            .accessibilityIdentifier("one.roomBar")
            .onChange(of: current) { _, id in
                // Opened elsewhere (the hub, a mention): no spring, the pill is simply there.
                guard id != shown else { return }
                shown = id
                if let id { proxy.scrollTo(id) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay(alignment: .leading) { if hiddenNews.left { edgeDot.padding(.leading, 3) } }
        .overlay(alignment: .trailing) { if hiddenNews.right { edgeDot.padding(.trailing, 3) } }
    }

    private func tap(_ id: String, proxy: ScrollViewProxy) {
        guard id != open else { return }
        if style.isGlass { taps += 1 } // the light tick
        if reduceMotion {
            shown = id
            proxy.scrollTo(id)
            select(id)
            return
        }
        withAnimation(lensOn ? Self.glide : Self.spring) {
            shown = id
            proxy.scrollTo(id)
        }
        // The room once the pill has (almost) arrived: building a whole timeline during the
        // spring would stall it.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.roomDelay) { select(id) }
    }

    /// Glass: the open pill's teal glass on its own under the row, so it can glide.
    private var movingTealCapsule: some View {
        let range = span(of: open, open: open)
        return Group {
            if #available(iOS 26, *) {
                Color.clear.glassEffect(.regular, in: .capsule)
            } else {
                Capsule().fill(.ultraThinMaterial)
            }
        }
        .frame(width: max(0, range.upperBound - range.lowerBound), height: Self.height)
        .offset(x: range.lowerBound)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The lens, as on the iOS 26 tab bar: a glass capsule over the row where the finger is, with
    /// the label of the pill under it magnified inside, so it reads where a release lands. The
    /// pills under and beside it stay as they are.
    private func lens(at x: CGFloat) -> some View {
        let under = room(at: x).flatMap { id in rooms.first { $0.id == id } }
        let w = max(inactiveWidth + 24, (under.map(Self.labelWidth) ?? 0) * Self.lensZoom + 8)
        let h = Self.height + 12
        let end = span(of: rooms.last?.id, open: open).upperBound
        let left = min(max(x - w / 2, -Self.spacing + 4), end + Theme.Space.page - 4 - w)
        return ZStack {
            if #available(iOS 26, *) {
                Color.clear.glassEffect(.regular, in: .capsule)
            } else {
                Capsule().fill(.ultraThinMaterial)
            }
            if let under {
                HStack(spacing: 6) {
                    OneRoomIcon.image(OneRoomIcon.symbol(forRoom: under.name)).frame(width: 26)
                    Text("#\(under.name)").lineLimit(1).fixedSize()
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(style.isGlass ? Theme.ink : .white)
                .scaleEffect(Self.lensZoom)
                .id(under.id)
                .transition(.opacity)
            }
        }
        .frame(width: w, height: h)
        .offset(x: left)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    /// Lens: hold, then drag along the row; on release the pill under the finger opens.
    private var lensGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($lensHeld) { value, held, _ in
                if case .second(true, _) = value { held = true }
            }
            .onChanged { value in
                guard case let .second(true, drag?) = value else { return }
                let x = drag.location.x
                if lensX == nil { lensSince = Date(); lensMoved = false }
                withAnimation(lensX == nil ? .spring(duration: 0.25, bounce: 0.3) : .interactiveSpring) { lensX = x }
                if room(at: x) != open { lensMoved = true }
            }
    }

    /// The lens lets go: it settles on the glide spring while the room under it opens, the teal
    /// and the labels moving on the same spring.
    private func releaseLens(_ proxy: ScrollViewProxy) {
        guard let x = lensX else { return }
        let id = room(at: x)
        let held = lensSince.map { Date().timeIntervalSince($0) } ?? 0
        lensSince = nil
        withAnimation(Self.glide) { lensX = nil }
        if id == open, !lensMoved, held >= Self.menuHold { menu() }
        if let id { tap(id, proxy: proxy) }
    }

    private var edgeDot: some View {
        Circle().fill(Theme.teal).frame(width: 8, height: 8)
            .accessibilityElement()
            .accessibilityLabel("Weitere Räume mit Neuem")
            .accessibilityIdentifier("one.roomBar.moreNews")
    }

    private func chip(_ room: ChatSession.OneRoom, proxy: ScrollViewProxy) -> some View {
        let selected = room.id == open
        let count = unread(room.id)
        return Button { tap(room.id, proxy: proxy) } label: {
            PillLayout(unfolded: selected ? 1 : 0, closed: inactiveWidth, open: openWidth(room.id),
                       label: revealWidth(room), height: Self.height) {
                OneRoomIcon.image(OneRoomIcon.symbol(forRoom: room.name))
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 26)
                    .overlay(alignment: .topTrailing) {
                        if !selected && count > 0 {
                            Circle().fill(Theme.teal)
                                .frame(width: 7, height: 7)
                                .overlay { if style == .teal { Circle().stroke(Theme.roomPill, lineWidth: 1.5) } }
                                .offset(x: 3, y: -2)
                                .transition(.opacity)
                        }
                    }
            } text: {
                HStack(spacing: 6) {
                    Text("#\(room.name)")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    // The count stays whole; the name gives way.
                    if count > 0 { badge(count: count, mentions: mentions(room.id)).fixedSize().layoutPriority(1) }
                }
                .accessibilityHidden(true)
            }
            // Glass: no teal on the open pill, its name in ink on clear glass (Thorsten, 2026-12-10).
            .foregroundStyle(style.isGlass ? (selected ? Theme.ink : Theme.ink2) : selected ? .white : Theme.ink3)
            .clipShape(Capsule())
            .modifier(PillSurface(style: style, selected: selected, bare: lensOn, id: room.id, namespace: pill))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // Without the lens (Teal, Reduce Motion), a plain long press on the open pill.
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in if room.id == open { menu() } },
                             including: lensOn ? .subviews : .all)
        .accessibilityLabel(count > 0 ? "\(room.name), \(count) ungelesen" + (mentions(room.id) > 0 ? ", Erwähnung" : "") : room.name)
        // The open pill is the screen's heading now that the title above it is gone.
        .accessibilityAddTraits(selected ? [.isSelected, .isButton, .isHeader] : .isButton)
        .accessibilityIdentifier("one-room")
    }

    /// The open room's unread count, "@" first for a mention, 99+ as the cap.
    private func badge(count: Int, mentions: Int) -> some View {
        HStack(spacing: 2) {
            if mentions > 0 { Text("@") }
            Text(count > 99 ? "99+" : "\(count)")
        }
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(Theme.roomPillOpen)
        .padding(.horizontal, 6)
        .frame(minWidth: 20, minHeight: 20)
        .background(Color.white, in: Capsule())
    }
}

/// A pill: its icon and, beside it, its label, both laid out anew on every frame from one value,
/// `unfolded` (0 closed, 1 open), which the pill's spring moves (2026-12-07: "how and when the
/// text appears makes no sense yet"). The pill's width and the label's room come from it
/// together, so the old pill's label folds away while the new one's unfolds, with the widths;
/// the text fades in whole over the last 30 % only, never before the pill has room for it. (An
/// implicit width animation next to a per-frame label slot drifted apart: the label slid over the
/// icon.)
private struct PillLayout<Icon: View, Label: View>: View, Animatable {
    var unfolded: CGFloat
    let closed: CGFloat
    let open: CGFloat
    let label: CGFloat
    let height: CGFloat
    @ViewBuilder let icon: Icon
    @ViewBuilder let text: Label

    var animatableData: CGFloat {
        get { unfolded }
        set { unfolded = newValue }
    }

    var body: some View {
        let share = min(max(unfolded, 0), 1)
        HStack(spacing: 0) {
            // The icon folds away as the name unfolds: the open pill shows the name alone. Not
            // clipped to its slot: #allgemein's two bubbles are wider than 20 pt and lost both
            // sides (#303). It has faded out before the slot is much narrower than the glyph, the
            // name stays hidden until 70 %, and the pill's capsule clips whatever is left.
            icon
                // 26 pt: the two bubbles of #allgemein are wider than 20 and were cut (Thorsten,
                // 2026-12-10).
                .frame(width: 26 * (1 - share))
                .opacity(Double(max(0, 1 - share / 0.3)))
            // The name's room inside the open pill (14 pt padding each side); a narrower pill
            // ends the name in "…" (small iPhones, Display Zoom).
            text
                .frame(width: min(label, max(0, open - 28)) * share, alignment: .leading)
                .opacity(Double(max(0, (share - 0.7) / 0.3)))
        }
        // The pill itself follows the spring with its overshoot.
        .frame(width: max(closed, closed + (open - closed) * unfolded), height: height)
    }
}



/// The room bar's design variants (2026-12-06). Debug builds pick one with a long press
/// on the room's title (or `-roomPillStyle <raw value>` at launch); every other build shows
/// `.standard`.
enum RoomPillStyle: String, CaseIterable, Identifiable {
    /// Teal on a solid bar.
    case teal
    /// Liquid Glass (iOS 26): the pills float over the messages, which run on behind them.
    case glass
    static let key = "roomPillStyle"
    static let standard = RoomPillStyle.glass
    var id: String { rawValue }
    var isGlass: Bool { self != .teal }
    var title: String {
        switch self {
        case .teal: "1 · Teal"
        case .glass: "2 · Glass (Standard)"
        }
    }
}

/// The glass band behind the status bar and the room pills (#225). Testers, 2026-12-08 (#257):
/// "Mehr Transparenz beim Glas hinter den Pills. Das Glas soll auch weiter nach unten gehen.
/// Nicht an den Pills enden." So a thin material, which lets the messages show through, fully
/// there only behind the status bar, thinning over the pills and fading out `fadeBelow` under
/// them instead of ending at their lower edge. Reduce Transparency turns the material solid.
struct RoomBarGlass: View {
    /// How far below the pill row the band fades out.
    static let fadeBelow: CGFloat = 48

    var body: some View {
        Rectangle().fill(.ultraThinMaterial)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                         .init(color: .black.opacity(0.85), location: 0.35),
                                         .init(color: .black.opacity(0.55), location: 0.65),
                                         .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .padding(.bottom, -Self.fadeBelow)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .ignoresSafeArea(edges: .top)
    }
}

/// Glass pills share one container, so neighbours merge and the open one morphs (iOS 26).
private struct GlassPills<Content: View>: View {
    let glass: Bool
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        if glass, #available(iOS 26, *) {
            // Spacing 0: the pills never blend. At the HStack's own spacing neighbours merged
            // into one shape, which drew a second, darker edge around the open pill.
            GlassEffectContainer(spacing: 0) { content }
        } else {
            content
        }
    }
}

/// A pill's capsule. Teal: grey, and the open one teal, the teal capsule moving between pills.
/// Glass: Liquid Glass, the open one tinted teal, morphing between pills; before iOS 26 thin
/// material with the teal capsule.
private struct PillSurface: ViewModifier {
    let style: RoomPillStyle
    let selected: Bool
    /// The teal travels on its own under the row (glide, drop, lens): the open pill has no surface.
    var bare = false
    let id: String
    let namespace: Namespace.ID


    func body(content: Content) -> some View {
        if style.isGlass, #available(iOS 26, *) {
            if bare {
                // Every pill keeps its glass modifier, the open one with no glass at all (the
                // teal glides under it): taking the glass away made the container morph it from
                // pill to pill with a copy of the label in it, ghosts in the glide (2026-12-07).
                // The swap is not animated either: an animated change from none to glass faded
                // the old pill's glass in as a blur over the row.
                // No `.interactive()`: its glow under the finger blurred the row in the glide;
                // the lens is the feedback.
                content.animation(nil) { $0.glassEffect(selected ? .identity : .regular, in: .capsule) }
            } else {
                content
                    // The teal translucent too, as glass: an opaque tint made a solid pill.
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .glassEffectID(id, in: namespace)
            }
        } else if bare, selected {
            content
        } else {
            content.background {
                ZStack {
                    if style.isGlass {
                        Capsule().fill(.ultraThinMaterial)
                    } else {
                        Capsule().fill(Theme.roomPill)
                    }
                    if selected, !style.isGlass {
                        Capsule().fill(Theme.roomPillOpen)
                            .matchedGeometryEffect(id: "open", in: namespace)
                    }
                }
            }
        }
    }
}

/// The back button's surface: Liquid Glass like the pills (iOS 26), else thin material or the
/// teal style's grey.
struct BackButtonSurface: ViewModifier {
    let glass: Bool

    func body(content: Content) -> some View {
        if glass, #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: .circle)
        } else if glass {
            content.background(Circle().fill(.ultraThinMaterial))
        } else {
            content.background(Circle().fill(Theme.roomPill))
        }
    }
}

/// Back from a room without the navigation bar, as iOS does it (#289, Thorsten 2026-12-09:
/// "Yes, like iOS"): the room follows the finger from the left edge with the hub beneath it,
/// springs back when let go early, and closes when let go far enough or with a flick. SwiftUI
/// turns the system's interactive pop off with a hidden bar; this turns it back on while the
/// room is on screen and gives the old delegate back when it leaves. It replaced a strip at the
/// left edge that closed the room after 60 pt without following the finger (2026-12-07).
struct InteractiveBackSwipe: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        private weak var navigation: UINavigationController?
        private weak var previousDelegate: UIGestureRecognizerDelegate?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            take()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            take() // the hosting controller may join the navigation controller only now
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            guard let pop = navigation?.interactivePopGestureRecognizer, pop.delegate === self else { return }
            pop.delegate = previousDelegate
        }

        private func take() {
            guard let navigation = navigationController, let pop = navigation.interactivePopGestureRecognizer else { return }
            if pop.delegate !== self {
                previousDelegate = pop.delegate
                pop.delegate = self
            }
            pop.isEnabled = true
            self.navigation = navigation
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            (navigation?.viewControllers.count ?? 0) > 1 && navigation?.transitionCoordinator == nil
        }

        /// The edge swipe wins over the timeline's own pans (a reply swipe starts further in).
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gestureRecognizer === navigation?.interactivePopGestureRecognizer
        }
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
