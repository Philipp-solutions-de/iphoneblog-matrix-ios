import IBChatKit
import SwiftUI

/// The wide layout's chat tabs (an iPad's regular-width window, `Router.wide`; Thorsten,
/// 2026-12-10), as the web chat has them: the Foyer (the #one rooms in a list, the open one beside
/// it), Threads, and the Mediathek. Native, Element's views for room and thread, as in
/// "one". A compact window has "one" instead: the room bar, the hub.
///
/// The Foyer: the rooms, and "Direkt" above them (hub#234), beside the open one (WideListDetail).
struct FoyerTab: View {
    @ObservedObject var router: Router
    @ObservedObject var session: ChatSession
    @ObservedObject private var roomList: RoomListModel

    init(router: Router, session: ChatSession) {
        self.router = router
        self.session = session
        roomList = session.rooms
    }

    @ObservedObject private var news = ChatNewsStore.shared
    private func mark(_ room: ChatSession.OneRoom) -> ChatNews.Mark {
        RoomSummary.mark(room.id, roomList.rooms.first { $0.id == room.id }, news: news)
    }

    /// The rooms the Foyer lists, in #one's order (`OneRoomList`).
    private var rooms: [ChatSession.OneRoom] { OneRoomList.rooms(session.oneRooms, in: .foyer) }

    private func catchUpRow(_ wayIn: CatchUpWayIn) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "square.stack").font(.system(size: 17)).foregroundStyle(wayIn.hasNews ? Theme.ink2 : Theme.ink3).frame(width: 28)
                .accessibilityHidden(true)
            if !railOnly {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Aufholen").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                    // The line keeps its height while there is nothing to say.
                    Text(wayIn.line ?? " ").font(.system(size: 13)).foregroundStyle(Theme.ink3).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, railOnly ? 0 : 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: railOnly ? .center : .leading)
        .background(Theme.surface, in: CardShape.shape)
        .contentShape(CardShape.shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(wayIn.spoken)
    }

    /// "Direkt" (hub#234): a row like a room's, set off from them by the space below it. With what it
    /// opened on top, a tap leads back to its list, as a room's row leads back to the room.
    private var directRow: some View {
        let chosen = router.places.foyerSelection == .directs, below: CGFloat = 12
        return Button { router.openDirects() } label: {
            FoyerRow.direct(mark: router.directMark, iconOnly: railOnly, chosen: chosen)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 0, leading: railOnly ? 8 : 22, bottom: below, trailing: railOnly ? 8 : 14))
        .listRowSeparator(.hidden)
        .listRowBackground(FoyerRow.ground(chosen: chosen).padding(.bottom, below))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// A new choice in the sidebar starts its detail from the top.
    private var selection: Binding<Router.FoyerItem?> {
        Binding(get: { router.places.foyerSelection }, set: { router.chooseInFoyer($0) })
    }

    /// The rooms as icons only, a rail beside the room (Thorsten, 2026-12-10); kept across starts.
    @AppStorage("ipad.foyerRail") private var railOnly = false
    @ObservedObject private var steps = ChatSteps.shared

    var body: some View {
        WideListDetail(title: "Foyer", listWidth: railOnly ? 76 : 240, railOnly: $railOnly,
                       detailIsCard: false) {
            List {
                // Aufholen (hub#202), the iPad's way in: above the rooms, always in its place (ios#639).
                let catchUp = CatchUpGroups.wayIn(news, session.catchUpPlaces)
                Group {
                    if catchUp.hasNews {
                        Button { router.openCatchUp() } label: { catchUpRow(catchUp) }.buttonStyle(.plain)
                    } else {
                        catchUpRow(catchUp)
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: railOnly ? 8 : 14, bottom: 10, trailing: railOnly ? 8 : 14))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("foyer.catchup")
                if router.hasDirects { directRow }
                ForEach(rooms) { room in
                    let item = Router.FoyerItem.room(room.id)
                    let chosen = router.places.foyerSelection == item
                    Button { selection.wrappedValue = item } label: {
                        FoyerRow.room(room, mark: mark(room),
                                      step: steps.room(room.id), iconOnly: railOnly, chosen: chosen)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if !room.locked {
                            RoomMarkMenu(roomID: room.id, mark: mark(room), anyNews: rooms.contains { mark($0) != .none },
                                         setMark: { session.markRoom(room.id, unread: $0) }, readAll: { session.markAllRoomsRead() })
                        }
                    }
                    // The two steps the room is not on (ChatSteps); a full swipe changes nothing, so
                    // a room is never muted by accident. The rail is too narrow for it.
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !room.locked, !railOnly, steps.actions != nil, let step = steps.room(room.id) {
                            ForEach(ChatStep.swipeOrder(from: step), id: \.self) { choice in
                                Button { steps.choose(choice, roomID: room.id) } label: { Label(choice.title, systemImage: choice.symbol) }
                                    .tint(choice == .followed ? Theme.ink3 : Theme.ink2)
                                    .accessibilityIdentifier("foyer.swipe.\(choice.rawValue)")
                            }
                        }
                    }
                    // The rail: the same inset on both sides, so the icon sits in the middle of its pill
                    // (Thorsten, 2026-12-10).
                    .listRowInsets(EdgeInsets(top: 0, leading: railOnly ? 8 : 22, bottom: 0, trailing: railOnly ? 8 : 14))
                    // Our own hairlines, not the list's: those did not follow the selection, and
                    // a grey line stayed above and below the teal room (Thorsten, 2026-12-10).
                    .listRowSeparator(.hidden)
                    // The open room on a rounded teal ground, as Mail marks its open message; a
                    // hairline from the name on, as Mail draws it, but none touching the teal.
                    .listRowBackground(
                        ZStack(alignment: .bottom) {
                            FoyerRow.ground(chosen: chosen)
                            if !railOnly, !chosen, !nextIsChosen(room), room.id != rooms.last?.id {
                                Rectangle().fill(Color(.separator))
                                    .frame(height: 1 / 3)
                                    .padding(.leading, 58)
                                    .padding(.trailing, 14)
                            }
                        }
                    )
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        } detail: {
            GeometryReader { box in
            HStack(spacing: 0) {
                NavigationStack(path: $router.places.foyerPath) {
                    detailRoot
                        .miniPlayerRoom(router)
                        .navigationDestination(for: Router.ChatRoute.self) { route in
                            destination(route).miniPlayerRoom(router)
                        }
                }
                // No lift: a pushed thread's bar stands in the card as it is; lifted, its back
                // button was cut off at the card's top edge (#423). The room, without a bar,
                // goes above that edge itself (CardChat).
                .modifier(WideCard(liftsBar: true, barLift: 0))
                .environment(\.chatNoticeIsBeside, router.places.foyerThread != nil)
                if let thread = router.places.foyerThread {
                    // Room 55, thread 45 (Thorsten, 2026-12-10), each a card.
                    threadColumn(thread)
                        // No lift here either: it cut the title off at the top (#423).
                        .modifier(WideCard(liftsBar: true, barLift: 0))
                        .padding(.leading, WideListDetail<EmptyView, EmptyView>.gap)
                        .frame(width: box.size.width * 0.45)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.snappy, value: router.places.foyerThread)
            }
            // The rules on the first visit (ios#491): the Foyer is the iPad's #one, as the #one
            // tab is the iPhone's (OneChatTab); above the room, until "Verstanden".
            .safeAreaInset(edge: .top, spacing: 0) {
                RulesNoticeSlot { router.presentedURL = LegalPage.rules.url }
            }
        }
        // Landscape: a thread opens in a column beside the room (Slack); narrower, on top of it.
        .onGeometryChange(for: Bool.self) { $0.size.width >= 1150 } action: { roomy in
            router.foyerThreadColumn = roomy
            if !roomy, let thread = router.places.foyerThread {
                router.places.foyerThread = nil
                router.places.foyerPath.append(.thread(thread))
            }
        }
        .tint(Theme.teal)
        .task(id: session.isOneMember) { await session.loadOneRooms() }
        .onChange(of: session.oneRooms, initial: true) { router.openFirstFoyerRoom(in: rooms) }
        // "Direkt" was open and went (hub#234): a room takes its place.
        .onChange(of: router.places.foyerSelection == nil) { _, isEmpty in
            if isEmpty { router.openFirstFoyerRoom(in: rooms) }
        }
    }

    /// The thread beside the room, with a close button where Slack has it.
    private func threadColumn(_ thread: Router.ThreadRoute) -> some View {
        NavigationStack {
            ResolvedThreadScreen(thread: thread, screens: ChatScreens.element, session: session, router: router,
                                 headerInPage: true, close: { router.places.foyerThread = nil })
                .id(thread)
                .miniPlayerRoom(router)
        }
    }

    /// Whether the room under this one is the chosen one: then no hairline between them.
    private func nextIsChosen(_ room: some Identifiable) -> Bool {
        guard let i = rooms.firstIndex(where: { $0.id as AnyHashable == room.id as AnyHashable }),
              rooms.indices.contains(i + 1) else { return false }
        return router.places.foyerSelection == .room(rooms[i + 1].id)
    }

    @ViewBuilder private var detailRoot: some View {
        switch router.places.foyerSelection {
        case .room(let id)?:
            let room = rooms.first { $0.id == id }
            // No name and topic over the room: the sidebar names it (Thorsten, 2026-12-10). The
            // bar is gone too; the chat keeps a few points below the card's top edge, past the
            // card's lift (WideCard). The title stays for the back button of a pushed thread.
            ChatScreens.element.roomScreen(roomID: id, host: session)
                .id(id)
                .environment(\.chatRoomHeaderHidden, true)
                .navigationTitle(room.map { FoyerRow.hashName($0.name) } ?? "")
                .navigationBarTitleDisplayMode(.inline)
                .modifier(CardChat(cardLift: 0))
        case .directs?:
            // No title here either: the sidebar's row names it.
            DirectsScreen(session: session, router: router)
                .contentMargins(.top, 16, for: .scrollContent)
                .modifier(CardChat(cardLift: 0))
        case nil:
            ProgressView()
        }
    }

    private func destination(_ route: Router.ChatRoute) -> some View {
        chatRouteScreen(route, screens: ChatScreens.element, session: session, router: router, headerInPage: true)
    }
}

/// A row in the Foyer's sidebar: an icon, the name, and its mark. A room, or "Direkt" above them.
private struct FoyerRow: View {
    let title: String
    let icon: Image
    let id: String
    /// VoiceOver's name and mark.
    let spoken: String
    let mark: ChatNews.Mark
    var step: ChatStep? = nil
    let iconOnly: Bool
    let chosen: Bool

    /// A room, with Philip's symbol, the same in every view (OneRoomIcon).
    static func room(_ room: ChatSession.OneRoom, mark: ChatNews.Mark, step: ChatStep? = nil, iconOnly: Bool, chosen: Bool) -> FoyerRow {
        let name = room.name.hasPrefix("#") ? String(room.name.dropFirst()) : room.name
        return FoyerRow(title: hashName(name), icon: OneRoomIcon.image(OneRoomIcon.symbol(forRoom: name)), id: "foyer.room.\(name)",
                        spoken: NewsMark.spoken(hashName(name), mark), mark: mark, step: step, iconOnly: iconOnly, chosen: chosen)
    }

    /// "Direkt" (hub#234), with the symbol of #one's tile.
    static func direct(mark: ChatNews.Mark, iconOnly: Bool, chosen: Bool) -> FoyerRow {
        FoyerRow(title: DirectMessagesTexts.title, icon: Image(systemName: "bubble.left"), id: "foyer.direct",
                 spoken: DirectMessagesTexts.spoken(mark), mark: mark, iconOnly: iconOnly, chosen: chosen)
    }

    /// "#allgemein", as the web chat writes a room.
    static func hashName(_ name: String) -> String { name.hasPrefix("#") ? name : "#\(name)" }

    /// The row's ground: teal for the open one.
    static func ground(chosen: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(chosen ? Theme.teal : .clear)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
    }

    private func sign(_ size: CGFloat) -> some View { NewsMark(mark: mark, font: size, dot: 10, onTeal: chosen) }
    private var label: String {
        [spoken, ChatStepSign.spoken(step)].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        if iconOnly {
            icon
                .font(.title3)
                .foregroundStyle(chosen ? .white : Theme.ink2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .overlay(alignment: .topTrailing) {
                    // The dot on the centre a one-digit bubble has (C3, 2026-12-18).
                    if case .mentions = mark { sign(10).offset(x: 4, y: -4) } else { sign(10) }
                }
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        } else {
            row
        }
    }

    /// C3: grey icon, the name bold and ink for read and new; the dot or the bubble centred in
    /// one 28 pt slot, so they line up from row to row (Thorsten, 2026-12-18: "Center above").
    private var row: some View {
        Label {
            HStack {
                Text(title)
                    .fontWeight(.bold)
                    .foregroundStyle(chosen ? .white : step == .muted ? Theme.ink3 : Theme.ink)
                ChatStepSign(step: step).foregroundStyle(chosen ? .white : Theme.ink3)
                Spacer()
                sign(12).frame(width: 28)
            }
        } icon: {
            icon.font(.system(size: 16))
                .foregroundStyle(chosen ? .white : Theme.ink2)
        }
        .foregroundStyle(chosen ? .white : .primary)
        .tint(chosen ? .white : Theme.teal)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

#if DEBUG
/// ios#460: the Foyer's sidebar, as a list and as the icon rail, with a fixed mix of states for
/// the design page. Laid out as the List does (insets 22/14, Mail's hairline from the name on),
/// since ImageRenderer draws no List. Rendered by OneMarksGalleryTests.
struct FoyerMarksGallery: View {
    private static let rooms: [(ChatSession.OneRoom, ChatNews.Mark)] = [
        ("allgemein", .none), ("software", .dot), ("entertainment", .mentions(1)), ("market", .mentions(3)), ("bugs", .none), ("releases", .dot),
    ].map { (name: String, mark: ChatNews.Mark) in (ChatSession.OneRoom(id: name, name: name, topic: nil, locked: false), mark) }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            card(width: 240, title: "Foyer", rail: false)
            card(width: 76, title: " ", rail: true)
        }
        .padding(16)
        .background(Color(.systemGroupedBackground))
    }

    private func card(width: CGFloat, title: String, rail: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.largeTitle.bold()).padding(.horizontal, 20).padding(.bottom, 12)
            VStack(spacing: 0) {
                ForEach(Array(Self.rooms.enumerated()), id: \.offset) { index, pair in
                    let chosen = index == 0
                    FoyerRow.room(pair.0, mark: pair.1, iconOnly: rail, chosen: chosen)
                        .padding(.leading, rail ? 8 : 22).padding(.trailing, rail ? 8 : 14)
                        .frame(minHeight: 44)
                        .background(
                            ZStack(alignment: .bottom) {
                                FoyerRow.ground(chosen: chosen)
                                if !rail, !chosen, index != Self.rooms.count - 1 {
                                    Rectangle().fill(Color(.separator)).frame(height: 1 / 3)
                                        .padding(.leading, 58).padding(.trailing, 14)
                                }
                            }
                        )
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 22)
        .frame(width: width, height: 420, alignment: .top)
        .background(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x1C1C1E) : .white }))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}
#endif

/// Threads: every thread you take part in, newest activity first, beside the open one, as the
/// web chat has it (Thorsten, 2026-12-10). A tap in the list opens the thread on the right
/// (Router.open → `places.threadsSelection`).
struct ThreadsTab: View {
    @ObservedObject var router: Router
    @ObservedObject var session: ChatSession
    /// The list's density, the same setting as its toolbar button on iPhone (ChatThreadsList).
    @AppStorage("threads.compact") private var compact = false

    var body: some View {
        WideListDetail(title: "Threads", listWidth: 380, accessory: AnyView(densitySwitch)) {
            ChatScreens.element.threadsScreen(host: session)
                .environment(\.chatSelectedThread, router.places.threadsSelection?.rootEventID)
        } detail: {
            NavigationStack {
                if let thread = router.places.threadsSelection {
                    ResolvedThreadScreen(thread: thread, screens: ChatScreens.element, session: session, router: router,
                                         onCard: true)
                        .id(thread)
                        .transition(.identity)
                        .miniPlayerRoom(router)
                } else {
                    ContentUnavailableView("Kein Thread offen", systemImage: "bubble.left.and.text.bubble.right",
                                           description: Text("Wähle links einen Thread."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.background)
                }
            }
            .animation(nil, value: router.places.threadsSelection)
        }
        .tint(Theme.teal)
    }

    /// Cards or two-line rows: on iPhone in the list's navigation bar, which this layout has not
    /// (#381). It shows the view a tap switches to.
    private var densitySwitch: some View {
        Button { compact.toggle() } label: {
            Image(systemName: compact ? "rectangle.grid.1x2" : "list.bullet")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(compact ? "Ausführlich anzeigen" : "Kompakt anzeigen")
        .accessibilityIdentifier("threads.density")
    }
}

/// The Mediathek: its shelves and "Alle", in a tab of its own. An episode opens in the
/// page layer over every tab (Router.watching).
struct MediathekTab: View {
    @ObservedObject var router: Router
    @ObservedObject var session: ChatSession

    var body: some View {
        NavigationStack(path: $router.places.mediathekPath) {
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

/// The wide layout's list tabs (Foyer, Threads, Für dich) as cards, as Settings draws grouped
/// content on iPadOS (Thorsten, 2026-12-10): the grouped background up to the top, the tab bar
/// floating above, the list and the open item each a rounded card in `Theme.background`.
struct WideListDetail<ListContent: View, Detail: View>: View {
    var title: String
    var listWidth: CGFloat = 360
    /// Set: the list can fold to an icon rail, by the button beside its title.
    var railOnly: Binding<Bool>? = nil
    /// False: the detail draws its own cards (the Foyer's room and thread column).
    var detailIsCard = true
    /// Beside the title: the list's own controls, which iPhone has in the navigation bar this
    /// layout lacks (#381), such as the Threads list's density switch.
    var accessory: AnyView? = nil
    @ViewBuilder var list: () -> ListContent
    @ViewBuilder var detail: () -> Detail

    /// Between the cards and round them.
    static var gap: CGFloat { 16 }

    /// The floating tab bar's height below the status bar, plus a gap.
    static var tabBarClearance: CGFloat { 62 }
    /// The status bar's height, beside which the floating tab bar stands.
    private static var statusBar: CGFloat { 24 }

    /// Narrow (an iPad mini in portrait): the list takes 40 % of the row (`LayoutMode`, ios#424).
    @Environment(\.layoutMode) private var layout
    /// The row the list and the detail share: the width less the margins and the gap between.
    @State private var row: CGFloat = 0

    /// The safe area's top as measured: iPadOS sometimes counts the floating tab bar into it and
    /// sometimes not, which doubled the gap above the cards now and then (Thorsten, 2026-12-10).
    @State private var safeTop: CGFloat = 24

    /// From the safe area's top to just below the tab bar, whichever way iPadOS counted it.
    private var clearance: CGFloat {
        // Counted in (portrait does, sometimes landscape): the safe area ends at the bar, so a
        // gap; not counted: from the status bar down past the bar.
        safeTop > Self.statusBar + 20 ? Self.gap : Self.statusBar + Self.tabBarClearance - safeTop
    }

    @ViewBuilder private var header: some View {
        let folded = railOnly?.wrappedValue ?? false
        HStack(alignment: .firstTextBaseline) {
            Text(folded ? " " : title)
                .font(.largeTitle.bold())
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHidden(folded)
            if let accessory, !folded {
                Spacer(minLength: 8)
                accessory
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    /// The fold handle sits on the hairline, halfway down, as a small round chevron: it moves the
    /// line it stands on (Thorsten, 2026-12-10: "on the separating line").
    @ViewBuilder private var foldHandle: some View {
        if let railOnly {
            Button { withAnimation(.snappy) { railOnly.wrappedValue.toggle() } } label: {
                Image(systemName: railOnly.wrappedValue ? "chevron.compact.right" : "chevron.compact.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 44)
                    .background(Color(.secondarySystemBackground), in: Capsule())
                    .overlay(Capsule().stroke(Color(.separator), lineWidth: 0.5))
                    .contentShape(Rectangle().inset(by: -11))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(railOnly.wrappedValue ? "Räume ausklappen" : "Räume einklappen")
        }
    }

    var body: some View {
        HStack(spacing: Self.gap) {
            VStack(alignment: .leading, spacing: 4) {
                header
                list().modifier(EdgeFade(top: false, bottom: true))  // its top is the fixed title
            }
            // The title sits clear of the card's rounded top, as Settings sets its large titles.
            .padding(.top, 22)
            .frame(width: layout.sidebarWidth(listWidth, row: row, folded: railOnly?.wrappedValue ?? false))
            .frame(maxHeight: .infinity, alignment: .top)
            .modifier(WideCard())
            .animation(.snappy, value: listWidth)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("wide.list")
            // The fold handle stands in the gap between the cards.
            .overlay(alignment: .trailing) { foldHandle.offset(x: Self.gap / 2 + 11) }
            .zIndex(1)
            detail()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(WideCard(on: detailIsCard, liftsBar: true))
        }
        .padding(.horizontal, Self.gap)
        .padding(.top, clearance)
        .padding(.bottom, Self.gap)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { safeTop = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width - 3 * Self.gap } action: { row = $0 }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}

/// One card of the wide layout: our background, rounded as the system's grouped cards.
/// Content that scrolls to a card's edge fades and blurs in there instead of ending in a hard cut
/// (Thorsten, 2026-12-10): 40 points of fade along a smooth curve, since a straight ramp shows
/// where it ends. Fixed content keeps clear of it with its own padding.
struct EdgeFade: ViewModifier {
    var top = true
    var bottom = true
    static let fade: CGFloat = 40

    /// Clear to opaque along a smoothstep curve.
    private static let ramp: [Gradient.Stop] = (0...8).map { i in
        let t = Double(i) / 8
        return .init(color: .black.opacity(t * t * (3 - 2 * t)), location: t)
    }
    private static var rampDown: [Gradient.Stop] { ramp.reversed().map { .init(color: $0.color, location: 1 - $0.location) } }

    func body(content: Content) -> some View {
        content
            .mask {
                VStack(spacing: 0) {
                    if top { LinearGradient(stops: Self.ramp, startPoint: .top, endPoint: .bottom).frame(height: Self.fade) }
                    Color.black
                    if bottom { LinearGradient(stops: Self.rampDown, startPoint: .top, endPoint: .bottom).frame(height: Self.fade) }
                }
            }
        // No material band: its tint drew a grey strip, light even in dark mode (Thorsten,
        // 2026-12-10: "just blur and transparency").
    }
}

/// A chat at the top of an iPad card, laid out as the Foyer's room, the lead (Thorsten,
/// 2026-12-10): no bar, the messages from the card's top edge, fading in there (the timeline's
/// own fade, under the floating date). The list beside it names what is open.
struct CardChat: ViewModifier {
    /// What the card around it lifts its content by (WideCard.barLift).
    var cardLift: CGFloat = 24
    /// 8 points above the card's top edge, whoever lifts: 8 points more left a white strip
    /// and a hard line.
    var top: CGFloat { cardLift - 8 }
    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .navigationBar)
            // The card's colour behind it: in dark mode the top otherwise ran to black.
            .background(Theme.background)
            .padding(.top, top)
    }
}

/// Where the round buttons stand on an iPad card without a navigation bar: this far below its top edge
/// and in from its sides, clear of the rounded corner.
enum CardEdge {
    static let top: CGFloat = 12
    static let side: CGFloat = 16
}

/// The line at the top of a page on such a card: the way back, the title, the page's own buttons. One for
/// a thread, a conversation and a request, so that their buttons stand in one place, whole in the card
/// (hub#254).
struct CardHeader<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 8) { content() }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, CardEdge.side)
            .padding(.top, CardEdge.top)
            .padding(.bottom, 4)
            .background(Theme.background)
    }
}

/// A page with a CardHeader at the top of a card. It begins at the card's top edge; CardChat, for messages
/// that run up to that edge, begins above it and cut a header's buttons off (hub#254).
struct CardPage<Header: View>: ViewModifier {
    /// What the card around it lifts its content by (WideCard.barLift).
    var cardLift: CGFloat = 0
    /// Over a list: a swipe from the card's left edge leads back to it.
    var goesBack = true
    @ViewBuilder let header: () -> Header

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            CardHeader(content: header)
            content
        }
        .toolbar(.hidden, for: .navigationBar)
        .background(Theme.background)
        .background { if goesBack { InteractiveBackSwipe() } }
        .padding(.top, cardLift)
    }
}

struct WideCard: ViewModifier {
    var on = true
    /// A navigation bar at the card's top: iPadOS 26 gives it a top margin meant for the screen's
    /// edge, which inside a card leaves the title a bar too low (Thorsten, 2026-12-10). Lifted by
    /// that margin only: more cut the bar's round buttons to a teal arc (the thread's ✕).
    var liftsBar = false
    var barLift: CGFloat = 24
    func body(content: Content) -> some View {
        if on {
            content
                .padding(.top, liftsBar ? -barLift : 0)
                // A chat in a card fades in at its top, rooms and threads alike (Thorsten,
                // 2026-12-10: "the same at the top of Threads").
                .environment(\.chatTimelineTopFade, liftsBar ? EdgeFade.fade : 0)
                // The floating tab bar hands its height to the bars inside as a top inset; the
                // card already stands below it, so the room's title would sit a bar too low.
                .ignoresSafeArea(.container, edges: .top)
                .background(Theme.background)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        } else {
            content
        }
    }
}
