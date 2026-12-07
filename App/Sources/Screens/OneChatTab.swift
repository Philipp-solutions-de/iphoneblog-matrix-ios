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
                    live: transition == .live && !reduceMotion,
                    anchor: { pillAnchor = UnitPoint(x: $0, y: 0) },
                    preview: { previewID = $0 }, menu: openVariants) { router.openRoom($0) }
        }
    }

    /// The Glass style's bar height, for the room's inset under it.
    @State private var floatingBarHeight: CGFloat = 0

    // MARK: Switching rooms

    /// The hidden "Raumwechsel" switch, beside the pill style (debug builds only).
    @AppStorage(RoomTransition.key) private var storedTransition = RoomTransition.standard.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var transition: RoomTransition {
        #if DEBUG
        RoomTransition(rawValue: storedTransition) ?? .standard
        #else
        .standard
        #endif
    }

    /// The rooms on screen: the one shown and, while it loads, the next one, hidden. A switch
    /// used to throw the room away at once (`.id`), and the next one showed its spinner on a bare
    /// background before its messages popped in: the flash on every switch (2026-12-07). Now the
    /// last room stays up until the next one is ready, then they swap.
    @State private var layers: [String] = []
    /// The room in front, nil until the first one is set.
    @State private var front: String?
    /// The rooms whose screen has loaded.
    @State private var loaded: Set<String> = []
    /// "Live unter der Lupe": the room under the held lens, shown before it opens; nil otherwise.
    @State private var previewID: String?
    /// The last room shown under the lens: going back from it fades, it does not frost.
    @State private var previewed: String?
    /// "Aus der Pille": where the tapped pill sits along the bar, the new room's anchor.
    @State private var pillAnchor = UnitPoint.top
    /// "Milchglas": the blur over the rooms while they swap under it.
    @State private var frost: CGFloat = 0
    /// +1: the new room's pill is right of the old one, so it comes in from the right.
    @State private var direction: CGFloat = 1
    @State private var roomSize: CGSize = .zero

    private static let fade = Animation.easeInOut(duration: 0.2)
    private static let soft = Animation.easeInOut(duration: 0.25)
    /// The room bar's spring, so the room moves with the pills.
    private static let slideSpring = Animation.spring(duration: 0.32, bounce: 0.12)
    /// How far a room slides, of the screen's width: enough to read as a direction.
    private static let slideShare: CGFloat = 0.3
    /// The pill's own spring: the room moves with the teal and the labels.
    private static let pillSpring = RoomBar.glide
    /// "Milchglas": blur in, swap under it, sharpen; about 0.3 s in all.
    private static let frostIn: TimeInterval = 0.12
    private static let frostOut = Animation.easeOut(duration: 0.18)
    private static let frostRadius: CGFloat = 18

    /// The room to show: the open one, or with "Live unter der Lupe" the one under the lens.
    private var target: String? { transition == .live ? (previewID ?? current) : current }
    /// A room under the lens is showing that is not (yet) the open one: it is dimmed.
    private var previewing: Bool { transition == .live && previewID != nil && previewID != current }

    /// The transition in effect: Reduce Motion makes every moving one a plain fade.
    private var effect: RoomTransition {
        guard reduceMotion else { return transition }
        return transition == .none ? .none : .fade
    }

    private func show(_ id: String?) {
        guard let id else { layers = []; front = nil; return }
        guard let old = front else { layers = [id]; front = id; return } // the first: no transition
        guard id != old else { layers = [id]; return }
        let order = barRooms.map(\.id)
        if let from = order.firstIndex(of: old), let to = order.firstIndex(of: id) {
            direction = to > from ? 1 : -1
        } else {
            direction = 1
        }
        // A room still loading from an earlier tap is dropped; the one in front stays.
        layers = [old, id]
        if loaded.contains(id) { swap(to: id) }
    }

    private func ready(_ id: String) {
        loaded.insert(id)
        if id == layers.last, id != front { swap(to: id) }
    }

    private func swap(to id: String) {
        let old = front
        switch effect {
        case .none: front = id
        case .fade: withAnimation(Self.fade) { front = id }
        case .soft: withAnimation(Self.soft) { front = id }
        case .slide: withAnimation(Self.slideSpring) { front = id }
        case .pill, .rise, .stack, .cascade: withAnimation(Self.pillSpring) { front = id }
        case .frost, .live:
            // Live: to and from a room under the lens only fades; everything else frosts.
            if transition == .live && (previewID != nil || old == previewed) {
                withAnimation(Self.fade) { front = id }
            } else {
                withAnimation(.easeIn(duration: Self.frostIn)) { frost = Self.frostRadius }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.frostIn) {
                    if layers.last == id { front = id }
                    withAnimation(Self.frostOut) { frost = 0 }
                }
            }
        }
        if previewID == nil { previewed = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard front == id, let old else { return }
            layers.removeAll { $0 == old }
            loaded.remove(old)
        }
    }

    /// How far below its place a room waits to come in.
    private static func lift(_ effect: RoomTransition, height: CGFloat) -> CGFloat {
        switch effect {
        case .rise: 16
        case .stack: height
        case .cascade: 12
        default: 0
        }
    }

    private func layer(_ id: String) -> some View {
        let fx = effect
        let inFront = id == front
        let incoming = !inFront && id == layers.last && layers.count > 1
        let outgoing = !inFront && !incoming
        let shift = fx == .slide ? roomSize.width * Self.slideShare * direction : 0
        let scale: CGFloat = switch fx {
        case .soft where !inFront: 0.98
        case .pill where incoming: 0.92
        case .stack where outgoing: 0.95
        default: 1
        }
        let glassBar = pillStyle == .glass && barRooms.contains(where: { $0.id == id })
        return screens.roomScreenUnderFloatingBar(roomID: id, host: session, barHeight: glassBar ? floatingBarHeight : 0,
                                                  onReady: { ready(id) })
            // Opaque, so a room over another (Stapel) hides it.
            .background(Theme.background)
            .mask { if fx == .cascade { CascadeMask(shown: inFront) } else { Rectangle() } }
            .overlay { Color.black.opacity(fx == .stack && outgoing ? 0.4 : 0).allowsHitTesting(false) }
            .opacity(inFront || (fx == .stack && outgoing) ? 1 : 0)
            .blur(radius: fx == .soft && !inFront ? 6 : 0)
            .scaleEffect(scale, anchor: fx == .pill ? pillAnchor : .center)
            .offset(x: inFront ? 0 : incoming ? shift : -shift,
                    y: incoming ? Self.lift(fx, height: roomSize.height) : 0)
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
            .onGeometryChange(for: CGSize.self) { $0.size } action: { roomSize = $0 }
            .blur(radius: frost)
            .overlay {
                Color.black.opacity(previewing ? 0.35 : 0)
                    .allowsHitTesting(false)
                    .animation(Self.fade, value: previewing)
            }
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
        .onChange(of: target, initial: true) { _, id in show(id) }
        .onChange(of: previewID) { _, id in if let id { previewed = id } }
        // The back button pushed onto the screens above this one.
        .navigationTitle("Chat")
        // No bar above the pills (2026-12-07: "remove the top line"): the pills sit right under
        // the status bar, the open one naming the room; search is in the Suche tab, the hub one
        // tap on the "one" tab away.
        .toolbar(.hidden, for: .navigationBar)
        // Hiding the bar turned UIKit's back swipe off (its edge swipe gets no touches here
        // then): a swipe to the right from the left edge goes back to the hub.
        .overlay(alignment: .leading) { BackSwipeEdge() }
        #if DEBUG
        .sheet(isPresented: $showVariants) { variants }
        #endif
        .onAppear { if router.currentRoomID == nil, let current { router.currentRoomID = current } }
    }

    // MARK: Design variants (debug builds)

    #if DEBUG
    @State private var showVariants = false

    /// Pill style and room switch, to compare on the phone (2026-12-06). A long press on the open
    /// pill opens it: the title it sat on is gone, and a context menu on the pills would take the
    /// lens's long press.
    private var variants: some View {
        NavigationStack {
            Form {
                Picker("Pill-Stil", selection: $storedPillStyle) {
                    ForEach(RoomPillStyle.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
                Picker("Raumwechsel", selection: $storedTransition) {
                    ForEach(RoomTransition.allCases) { Text($0.title).tag($0.rawValue) }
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
    /// "Live unter der Lupe": the room under the held lens shows below before it opens.
    let live: Bool
    /// Where the tapped pill sits, as a share of the bar's width ("Aus der Pille").
    let anchor: (CGFloat) -> Void
    /// The room under the held lens as it moves, nil when it lets go (live only).
    let preview: (String?) -> Void
    /// A long press on the open pill: the design variants (debug builds).
    let menu: () -> Void
    let select: (String) -> Void

    /// The pill shown as open: moves at once on a tap; `current` follows after the spring.
    @State private var shown: String?
    @State private var width: CGFloat = 0
    @State private var visible: Set<String> = []
    /// Glass: raised on every pick, for the light tick.
    @State private var taps = 0
    /// Lens: where the finger is along the row while it holds and drags; nil otherwise.
    @State private var lensX: CGFloat?
    /// Lens: the room under it, to tell the room below only when that changes.
    @State private var lensRoom: String?
    /// Lens: when it came up, and whether it ever left the open pill; held on the open pill
    /// alone, it is a long press there (the variants).
    @State private var lensSince: Date?
    @State private var lensMoved = false
    /// True while the lens is held. Resets on release and also when the scroll view cancels the
    /// drag, where `onEnded` never comes; the room under the lens is picked on that reset.
    @GestureState private var lensHeld = false
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Teal: the pills' spring.
    private static let spring = Animation.spring(duration: 0.32, bounce: 0.12)
    /// Glass: one spring for all of it (2026-12-07): the teal glides, the old pill's label folds
    /// away while the new one's unfolds, and the lens settles, so width and text arrive together.
    static let glide = Animation.spring(duration: 0.45, bounce: 0.2)
    private static let roomDelay: TimeInterval = 0.28
    private static let height: CGFloat = 36
    private static let spacing: CGFloat = 8
    /// The other rooms' pills: twice the icon-only 48 when there is room, never under 64.
    private static let inactive: ClosedRange<CGFloat> = 64...96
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

    /// Icon, label and padding of a room's open pill, without its count.
    private static func labelWidth(_ room: ChatSession.OneRoom) -> CGFloat {
        14 + 20 + 6 + textWidth("#\(room.name)", font) + 14
    }

    private func badgeWidth(_ id: String) -> CGFloat {
        let count = unread(id)
        guard count > 0 else { return 0 }
        let text = (mentions(id) > 0 ? "@" : "") + (count > 99 ? "99+" : "\(count)")
        return 6 + max(20, Self.textWidth(text, Self.badgeFont) + 12)
    }

    /// What unfolds beside the icon: the gap, the name and the count.
    private func revealWidth(_ room: ChatSession.OneRoom) -> CGFloat {
        6 + Self.textWidth("#\(room.name)", Self.font) + badgeWidth(room.id)
    }

    /// One width for every other room, the same whichever room is open, so a tap resizes only the
    /// two pills that swap: what the widest open pill leaves, within `inactive`.
    private var inactiveWidth: CGFloat {
        guard rooms.count > 1 else { return Self.inactive.upperBound }
        let widest = rooms.map(Self.labelWidth).max() ?? 0
        let others = CGFloat(rooms.count - 1)
        let free = width - 2 * Theme.Space.page - others * Self.spacing - widest
        return min(Self.inactive.upperBound, max(Self.inactive.lowerBound, (free / others).rounded(.down)))
    }

    /// The open pill: the rest of the row, at least its label and count.
    private var openWidth: CGFloat { openWidth(open) }

    private func openWidth(_ open: String?) -> CGFloat {
        guard let open, let room = rooms.first(where: { $0.id == open }) else { return 0 }
        let others = CGFloat(rooms.count - 1)
        let rest = width - 2 * Theme.Space.page - others * (inactiveWidth + Self.spacing)
        return max(Self.labelWidth(room) + badgeWidth(open), rest.rounded(.down))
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
                .padding(.horizontal, Theme.Space.page)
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
        // A gap under the status bar (2026-12-07); inside the fade, which still runs up behind it.
        .padding(.top, 15)
        // Teal: a solid bar with its hairline. Glass: no bar, the pills float over a fade, so a
        // message running under them dims instead of showing its own outline, which beside the
        // pills read as a second bar (a thread card's capsule, 2026-12-07).
        .background {
            if style == .teal {
                Theme.background.ignoresSafeArea(edges: .top)
            } else {
                LinearGradient(stops: [.init(color: Theme.background.opacity(0.85), location: 0),
                                       .init(color: Theme.background.opacity(0.6), location: 0.7),
                                       .init(color: Theme.background.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .padding(.bottom, -8)
                    .allowsHitTesting(false)
                    // Up under the status bar too: the messages run on behind both.
                    .ignoresSafeArea(edges: .top)
            }
        }
        .overlay(alignment: .bottom) { if style == .teal { Rectangle().fill(Theme.line).frame(height: 1) } }
    }

    /// `now`: the room opens at once (it is already showing, live under the lens).
    private func tap(_ id: String, proxy: ScrollViewProxy, now: Bool = false) {
        guard id != open else { return }
        if style.isGlass { taps += 1 } // the light tick
        let pill = span(of: id, open: open)
        if width > 0 { anchor((Theme.Space.page + (pill.lowerBound + pill.upperBound) / 2) / width) }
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
        if now { select(id); return }
        // The room once the pill has (almost) arrived: building a whole timeline during the
        // spring would stall it.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.roomDelay) { select(id) }
    }

    /// Glass: the open pill's teal glass on its own under the row, so it can glide.
    private var movingTealCapsule: some View {
        let range = span(of: open, open: open)
        return Group {
            if #available(iOS 26, *) {
                Color.clear.glassEffect(.regular.tint(Theme.roomPillOpen.opacity(PillSurface.openTint)), in: .capsule)
            } else {
                Capsule().fill(Theme.roomPillOpen)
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
        let left = min(max(x - w / 2, -Theme.Space.page + 4), end + Theme.Space.page - 4 - w)
        return ZStack {
            if #available(iOS 26, *) {
                Color.clear.glassEffect(.regular.tint(Theme.roomPillOpen.opacity(0.3)), in: .capsule)
            } else {
                Capsule().fill(.ultraThinMaterial)
            }
            if let under {
                HStack(spacing: 6) {
                    Image(systemName: OneRoomIcon.symbol(forRoom: under.name)).frame(width: 20)
                    Text("#\(under.name)").lineLimit(1).fixedSize()
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 1.5, y: 0.5)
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
                let under = room(at: x)
                if under != open { lensMoved = true }
                if under != lensRoom {
                    lensRoom = under
                    if live { preview(under) }
                }
            }
    }

    /// The lens lets go: it settles on the glide spring while the room under it opens, the teal
    /// and the labels moving on the same spring.
    private func releaseLens(_ proxy: ScrollViewProxy) {
        guard let x = lensX else { return }
        let id = room(at: x)
        let held = lensSince.map { Date().timeIntervalSince($0) } ?? 0
        lensRoom = nil
        lensSince = nil
        withAnimation(Self.glide) { lensX = nil }
        if id == open, !lensMoved, held >= Self.menuHold { menu() }
        if let id { tap(id, proxy: proxy, now: live) }
        if live { preview(nil) }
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
                Image(systemName: OneRoomIcon.symbol(forRoom: room.name))
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 20)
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
                    if count > 0 { badge(count: count, mentions: mentions(room.id)) }
                }
                .padding(.leading, 6)
                .accessibilityHidden(true)
            }
            .foregroundStyle(selected ? .white : style.isGlass ? Theme.ink2 : Theme.ink3)
            .shadow(color: selected && style.isGlass ? .black.opacity(0.45) : .clear, radius: 1.5, y: 0.5)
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
            icon
            text
                .fixedSize()
                .frame(width: label * share, alignment: .leading)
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

/// How the room below changes on a switch (2026-12-07), in the debug menu beside the pill style,
/// to try on the phone. Every one swaps only once the next room has its messages, so none
/// flashes, and Reduce Motion makes every moving one a plain fade. No swipe between rooms:
/// sideways belongs to swipe-to-reply.
enum RoomTransition: String, CaseIterable, Identifiable {
    /// The rooms swap at once.
    case none
    /// A short cross-fade.
    case fade
    /// A fade with a light blur and a 0.98 → 1 scale.
    case soft
    /// The new room slides in from the side of its pill, with the room bar's spring.
    case slide
    /// The new room grows out of the tapped pill (0.92 → 1, anchored there) as it fades in.
    case pill
    /// The new room rises 16 pt into place as it fades in, like a sheet settling.
    case rise
    /// The old room sinks back (0.95) and dims; the new one slides over it from below, a card.
    case stack
    /// Frosted glass: the rooms blur hard, swap under the blur and sharpen, about 0.3 s.
    case frost
    /// The new room comes in from the bottom band by band, 30 ms apart.
    case cascade
    /// While the lens is held, the room under it already shows below, dimmed; letting go opens
    /// it, going back shows the open one again. A tap swaps under the frost.
    case live
    static let key = "roomTransition"
    static let standard = RoomTransition.frost
    var id: String { rawValue }
    var title: String {
        let name = switch self {
        case .none: "a · Ohne"
        case .fade: "b · Überblenden"
        case .soft: "c · Weich"
        case .slide: "d · Schieben"
        case .pill: "e · Aus der Pille"
        case .rise: "f · Heben"
        case .stack: "g · Stapel"
        case .frost: "h · Milchglas"
        case .cascade: "i · Kaskade"
        case .live: "j · Live unter der Lupe"
        }
        return "Raum: " + name + (self == .standard ? " (Standard)" : "")
    }
}

/// Kaskade: the room shown in bands from the bottom up, 30 ms apart, so its lines come in one
/// after another (the timeline is UIKit; its bubbles cannot be moved one by one from here).
private struct CascadeMask: View {
    let shown: Bool
    private static let band: CGFloat = 56

    var body: some View {
        GeometryReader { geo in
            let count = max(1, Int((geo.size.height / Self.band).rounded(.up)))
            VStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { index in
                    Rectangle()
                        .opacity(shown ? 1 : 0)
                        .animation(shown ? .easeOut(duration: 0.2).delay(Double(count - 1 - index) * 0.03)
                                         : .easeOut(duration: 0.15), value: shown)
                }
            }
        }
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

    /// The open pill's teal, light enough to let the messages through (2026-12-07: "even more
    /// transparent"); its white label keeps a thin shadow for contrast over what runs behind.
    static let openTint = 0.45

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
                    .glassEffect(selected ? .regular.tint(Theme.roomPillOpen.opacity(Self.openTint)).interactive() : .regular.interactive(), in: .capsule)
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
                    if selected {
                        Capsule().fill(Theme.roomPillOpen)
                            .matchedGeometryEffect(id: "open", in: namespace)
                    }
                }
            }
        }
    }
}

/// Back from a room without the navigation bar (2026-12-07): a narrow strip at the screen's left
/// edge, where a swipe to the right goes back, as the system's back swipe did with the bar. Not
/// interactive: it goes back once the finger has moved far enough.
private struct BackSwipeEdge: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Color.clear
            .frame(width: 16)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 12).onEnded { drag in
                if drag.translation.width > 60, abs(drag.translation.height) < drag.translation.width { dismiss() }
            })
            .accessibilityHidden(true)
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
