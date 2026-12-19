import IBChatKit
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
        Binding(get: { router.places.foyerSelection }, set: { item in
            router.places.foyerPath = []
            router.places.foyerThread = nil
            router.places.foyerSelection = item
        })
    }

    /// The rooms as icons only, a rail beside the room (Thorsten, 2026-12-10); kept across starts.
    @AppStorage("ipad.foyerRail") private var railOnly = false
    #if DEBUG
    /// ios#460's design switch, the same as on the iPhone's hub (a long press on "#one" there).
    @AppStorage(OneRooms.Marks.key) private var marksRaw = OneRooms.Marks.today.rawValue
    private var marks: OneRooms.Marks { OneRooms.Marks(rawValue: marksRaw) ?? .today }
    #else
    private var marks: OneRooms.Marks { .today }
    #endif

    var body: some View {
        WideListDetail(title: "Foyer", listWidth: railOnly ? 76 : 240, railOnly: $railOnly,
                       detailIsCard: false) {
            List {
                ForEach(rooms) { room in
                    let item = Router.FoyerItem.room(room.id)
                    let chosen = router.places.foyerSelection == item
                    Button { selection.wrappedValue = item } label: {
                        FoyerRoomRow(room: room, summary: roomList.rooms.first { $0.id == room.id },
                                     iconOnly: railOnly, chosen: chosen, marks: marks)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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
                            FoyerRoomRow.ground(chosen: chosen, isNew: FoyerRoomRow.isNew(roomList.rooms.first { $0.id == room.id }),
                                                marks: marks)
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
        .onChange(of: session.oneRooms, initial: true) { chooseFirstRoom() }
    }

    /// The thread beside the room, with a close button where Slack has it.
    private func threadColumn(_ thread: Router.ThreadRoute) -> some View {
        NavigationStack {
            ResolvedThreadScreen(thread: thread, screens: ChatScreens.element, session: session, router: router)
                .id(thread)
                .miniPlayerRoom(router)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { router.places.foyerThread = nil } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Thread schließen")
                    }
                }
        }
    }

    /// Nothing chosen yet: the room last read in #one, else the first.
    private func chooseFirstRoom() {
        guard router.places.foyerSelection == nil else { return }
        let last = router.currentRoomID.flatMap { id in rooms.first { $0.id == id } }
        if let room = last ?? rooms.first { router.places.foyerSelection = .room(room.id) }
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
                .navigationTitle(room.map { FoyerRoomRow.hashName($0.name) } ?? "")
                .navigationBarTitleDisplayMode(.inline)
                .modifier(CardChat(cardLift: 0))
        case nil:
            ProgressView()
        }
    }

    private func destination(_ route: Router.ChatRoute) -> some View {
        chatRouteScreen(route, screens: ChatScreens.element, session: session, router: router)
    }
}

/// A room in the Foyer's sidebar: Philip's icon, the name, and its unread count ("@" for a mention).
private struct FoyerRoomRow: View {
    let room: ChatSession.OneRoom
    let summary: RoomSummary?
    var iconOnly = false
    var chosen = false
    var marks: OneRooms.Marks = .today

    private var name: String { room.name.hasPrefix("#") ? String(room.name.dropFirst()) : room.name }

    /// "#allgemein", as the web chat writes a room.
    static func hashName(_ name: String) -> String { name.hasPrefix("#") ? name : "#\(name)" }

    /// Philip's symbol, the same in every view (OneRoomIcon).
    private var icon: Image { OneRoomIcon.image(OneRoomIcon.symbol(forRoom: name)) }

    private var unread: Bool { Self.isNew(summary) }
    private var mentions: Int { summary?.unreadMentions ?? 0 }

    static func isNew(_ summary: RoomSummary?) -> Bool {
        (summary?.unreadMessages ?? 0) > 0 || (summary?.unreadMentions ?? 0) > 0 || summary?.isMarkedUnread == true
    }

    /// The row's ground: teal for the open room; in design B (ios#460) a frame round a room with news.
    @ViewBuilder static func ground(chosen: Bool, isNew: Bool, marks: OneRooms.Marks) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            shape.fill(chosen ? Theme.teal : .clear)
            if !chosen, isNew, marks == .border { shape.strokeBorder(Theme.teal, lineWidth: 2) }
            if !chosen, isNew, marks == .borderSoft { shape.strokeBorder(Theme.oneAccent.opacity(0.5), lineWidth: 2) }
            if !chosen, isNew, marks == .borderGrey { shape.strokeBorder(Theme.ink3, lineWidth: 2) }
            if !chosen, isNew, marks == .borderLight { shape.strokeBorder(OneRooms.lightFrame, lineWidth: 2) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }

    /// A mention's red bubble with the count only (ios#460); white with red on the open room.
    private func mentionBubble(_ size: CGFloat) -> some View {
        let red = marks == .c3 ? Theme.oneRed : marks == .borderSoft ? Theme.oneAccent.opacity(0.5) : marks == .borderGrey || marks == .borderLight ? Theme.oneAccent : Theme.coralButton
        return Text(OneRooms.count(mentions))
            .font(.system(size: size, weight: .bold).monospacedDigit())
            .foregroundStyle(chosen ? (marks == .c3 ? Theme.oneRed : Theme.coralButton) : .white)
            .padding(.horizontal, 6)
            .frame(minWidth: size + 8, minHeight: size + 8)
            .background(chosen ? Color.white : red, in: Capsule())
    }

    private var nameColor: Color {
        if chosen { return .white }
        switch marks {
        case .dim: return unread ? Theme.ink : Theme.ink3
        case .dot, .dotRed: return unread ? Theme.ink : Theme.ink2
        case .c3: return Theme.ink
        default: return .primary
        }
    }

    private var label: String {
        let name = Self.hashName(self.name)
        guard marks != .today else { return name }
        if mentions > 0 { return name + (mentions == 1 ? ", 1 Erwähnung" : ", \(mentions) Erwähnungen") }
        return unread ? name + ", neu" : name
    }

    var body: some View {
        if iconOnly {
            icon
                .font(.title3)
                .foregroundStyle(chosen ? .white : marks == .c3 ? Theme.ink2 : marks == .dim && !unread ? Theme.ink3 : Theme.teal)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .overlay(alignment: .topTrailing) {
                    if marks != .today, mentions > 0 {
                        mentionBubble(10).offset(x: 4, y: -4)
                    } else if unread, marks == .today || marks.isDot {
                        // C3: 10 pt, on the centre a one-digit bubble has (ios#460, 2026-12-18).
                        Circle().fill(chosen && marks != .today ? Color.white : marks.dotColor)
                            .frame(width: marks == .c3 ? 10 : 8, height: marks == .c3 ? 10 : 8)
                    }
                }
                .accessibilityLabel(label)
                .accessibilityIdentifier("foyer.room.\(name)")
        } else {
            row
        }
    }

    private var row: some View {
        Label {
            HStack {
                Text(Self.hashName(name))
                    .fontWeight(marks == .c3 ? .bold : marks.isDot && unread && !chosen ? .semibold : nil)
                    .foregroundStyle(nameColor)
                Spacer()
                if marks == .c3 {
                    // C3: dot and bubble centred in one 28 pt slot, so they line up from row to
                    // row (Thorsten, 2026-12-18: "Center above").
                    Group {
                        if mentions > 0 {
                            mentionBubble(12)
                        } else if unread {
                            Circle().fill(chosen ? Color.white : marks.dotColor).frame(width: 10, height: 10)
                        }
                    }
                    .frame(width: 28)
                } else if marks != .today {
                    if mentions > 0 {
                        mentionBubble(12)
                    } else if marks.isDot, unread {
                        Circle().fill(chosen ? Color.white : marks.dotColor).frame(width: 10, height: 10)
                    }
                } else if let summary, summary.unreadMentions > 0 {
                    Text("@").font(.subheadline.weight(.bold)).foregroundStyle(chosen ? .white : Theme.teal)
                } else if let summary, summary.unreadMessages > 0 {
                    // A count in a round badge, as Mail and Messages mark unread.
                    Text(summary.unreadMessages > 99 ? "99+" : "\(summary.unreadMessages)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(chosen ? Theme.teal : .white)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(chosen ? Color.white : Theme.teal, in: Capsule())
                }
            }
        } icon: {
            icon.font(.system(size: 16))
                .foregroundStyle(chosen ? .white : marks == .c3 ? Theme.ink2 : marks == .dim && !unread ? Theme.ink3 : .primary)
        }
        .foregroundStyle(chosen ? .white : .primary)
        .tint(chosen ? .white : Theme.teal)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityIdentifier("foyer.room.\(name)")
    }
}

#if DEBUG
/// ios#460: the Foyer's sidebar, as a list and as the icon rail, with a fixed mix of states for
/// the design page. Laid out as the List does (insets 22/14, Mail's hairline from the name on),
/// since ImageRenderer draws no List. Rendered by OneMarksGalleryTests.
struct FoyerMarksGallery: View {
    let marks: OneRooms.Marks

    private static let rooms: [(ChatSession.OneRoom, RoomSummary)] = [
        ("allgemein", 0, 0), ("software", 12, 0), ("entertainment", 4, 1), ("market", 9, 3), ("bugs", 0, 0), ("releases", 2, 0),
    ].map { name, unread, mentions in
        var summary = RoomSummary(id: name, name: name, isDirect: false)
        summary.unreadMessages = unread
        summary.sdkMentions = mentions
        return (ChatSession.OneRoom(id: name, name: name, topic: nil, locked: false), summary)
    }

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
                    FoyerRoomRow(room: pair.0, summary: pair.1, iconOnly: rail, chosen: chosen, marks: marks)
                        .padding(.leading, rail ? 8 : 22).padding(.trailing, rail ? 8 : 14)
                        .frame(minHeight: 44)
                        .background(
                            ZStack(alignment: .bottom) {
                                FoyerRoomRow.ground(chosen: chosen, isNew: FoyerRoomRow.isNew(pair.1), marks: marks)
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
                    ResolvedThreadScreen(thread: thread, screens: ChatScreens.element, session: session, router: router)
                        .modifier(CardChat())
                        .overlay(alignment: .topTrailing) { ThreadRoomLink(thread: thread, session: session, router: router) }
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
    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .navigationBar)
            // The card's colour behind it: in dark mode the top otherwise ran to black.
            .background(Theme.background)
            // 8 points above the card's top edge, whoever lifts: 8 points more left a white strip
            // and a hard line.
            .padding(.top, cardLift - 8)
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
