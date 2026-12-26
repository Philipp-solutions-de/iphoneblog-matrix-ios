import IBChatKit
import SwiftUI

/// The tab bar (preview 1): Blog, #one-Chat, @Mentions (signed in only), Ich.
/// Signed out, the app opens on Blog, readable without an account; sign-in is offered where
/// writing starts. Signed in, it opens #one (the iPad's wide layout: the Mediathek), then the tab
/// the reader chose last (Router.openSignedInLaunch, ios#541).
struct MainView: View {
    @ObservedObject private var connection = ConnectionStatus.shared
    /// Unread counts on the tabs in teal, not the system red: red is only for #one
    /// (Theme.swift, the colour rule); with "one" selected they turn red (TabBadgeTint).
    init(router: Router, session: ChatSession?) {
        self.router = router
        self.session = session
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        for item in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            item.normal.badgeBackgroundColor = UIColor(Theme.badge)
            item.selected.badgeBackgroundColor = UIColor(Theme.badge)
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        UITabBarItem.appearance().badgeColor = UIColor(Theme.badge)
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    /// Wide on an iPad's full screen and wide windows: the wide tabs (Router.wide).
    @Environment(\.layoutMode) private var layout
    @State private var confirmReadAll = false
    /// A search hit's place, opened as the search overlay closes.
    @State private var searchTarget: Router.SearchTarget?
    /// The window's width, for `LayoutMode` (an iPad mini's portrait is narrow, ios#424).
    @State private var windowWidth: CGFloat?
    @ObservedObject var router: Router
    /// Nil while signed out.
    let session: ChatSession?

    var body: some View {
        tabs
        .environment(\.windowWidth, windowWidth)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        // A hit opens where it lives (its tab); a link goes to Safari, as links from the blog do.
        .onAppear {
            // The Picture in Picture window's restore button: the episode's page again, above
            // the screen the reader is on (#243).
            EpisodePlayers.shared.restore = { [router] episode, _ in router.openEpisode(episode) }
            // The server refused the episodes (no #one, or signed out): an episode's page that
            // is open closes, so none stays on screen (#264).
            EpisodesModel.onRefusal = { [router] in
                router.watching = nil
                router.videoRequest = nil
            }
            router.openSearchHit = { [router] hit in
                searchTarget = Router.target(for: hit, chat: session != nil && router.isMember)
                openSearchTarget()
            }
        }
        // The selected tab in teal, the selected "one" in the #one red (Philip's point, approved;
        // Thorsten's #one tint, 2026-11-20). Only the selected item takes the tint.
        .tint(isOneTab ? Theme.coral : Theme.teal)
        // The episode that plays, above the tab bar on every tab (MiniPlayer).
        .modifier(MiniPlayerHost(players: EpisodePlayers.shared, router: router))
        // The video page, above the tabs, the tab bar and the mini player (VideoPageLayer).
        .overlay { VideoPageLayer(router: router) }
        // Somewhere else is opened while an episode's page lies on top (a push, a link, a
        // search hit): the page minimizes first, as its chevron does, so what opened shows
        // (docs/players.md, "Leaving a page").
        .modifier(MinimizesPageOnNavigation(router: router))
        .onChange(of: router.tab) { old, new in
            router.minimizePage()
            if new == .search {
                if old != .search {
                    router.tabBeforeSearch = old
                    // From another tab the search starts anew: an empty field, no post over it (hub#207).
                    model.siteSearch.startOver()
                    router.places.searchPath = []
                }
                model.siteSearch.opened(from: searchRoom(before: old))
            }
        }
        // Its unread badges teal everywhere, the one tab's too (Kyrios, 2026-12-05; TabBadgeTint).
        .background(TabBadgeTint(isOne: isOneTab, counts: "\(router.forYouBadge) \(router.oneDot) \(router.threadsMark) \(router.directMark)",
                                 chatMarked: router.threadsMark != .none || router.directMark != .none))
        // A long press on "Für dich": everything read, while there is something (haptic).
        .background {
            if let session, router.isMember {
                // Blog, one, (two,) Für dich: the third slot, the fourth with tab two. Wide:
                // Mediathek, Blog, Foyer, Threads, (Direkt,) Für dich (ios#413: on both sizes).
                TabLongPress(index: Self.forYouSlot + (router.wide ? (router.hasDirects ? 3 : 2) : 0), title: "Für dich") {
                    guard router.forYouBadge > 0 else { return }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    confirmReadAll = true
                }
                .frame(width: 0, height: 0)
            }
        }
        // Asked first (Thorsten, 2026-11-19): a long press by accident cleared everything.
        .confirmationDialog("Alle als gelesen markieren?", isPresented: $confirmReadAll, titleVisibility: .visible) {
            Button("Alle als gelesen markieren") {
                guard let session else { return }
                Task {
                    await session.forYou.markAllRead()
                    router.notice = "Alles als gelesen markiert."
                }
            }
            .accessibilityIdentifier("foryou.confirmReadAll")
            Button("Abbrechen", role: .cancel) { }
        }
        // Sync stops in the background and starts again in front (ChatSession).
        .onChange(of: scenePhase) { _, phase in
            guard let session else { return }
            switch phase {
            case .background: Task { await session.enterBackground() }
            case .active:
                Task { await session.enterForeground() }
                // A refusal while the app was away is noticed (EpisodesModel.playbackConfirmed).
                Task { await session.episodes.loadOnForeground() }
            default: break
            }
        }
        .onChange(of: session == nil) { _, signedOut in
            if signedOut, router.tab == .forYou { router.tab = .blog }
        }
        // A chat link tapped anywhere in the app (a message, the blog) opens in the app, not in
        // Safari; anything else where the setting says (LinkOpener, hub#190).
        .environment(\.openURL, OpenURLAction { url in
            if !model.open(url) { LinkOpener.open(url) }
            return .handled
        })
        .sheet(item: $router.presentedURL) { url in
            // The blog's own pages in a web view the app steers (no way to buy, 3.1.3(f)); the rest in
            // Safari's, which only the beta app has: in the live app they leave it (Router.presentedURL).
            if BlogPageSheet.shows(url) {
                BlogPageSheet(url: url)
            }
            #if BETA_APP
            if !BlogPageSheet.shows(url), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                SafariView(url: url).ignoresSafeArea()
            }
            #endif
        }
        // A person: from a tap on a name, an avatar or a mention; a long press shares at once.
        .sheet(item: $router.profile) { person in
            if let session { ProfileSheet(person: person, session: session, router: router) }
        }
        .sheet(item: $router.gifPick) { request in
            if let session {
                GIFPickerView(session: session, send: request.send)
                    .presentationDragIndicator(.visible)
            }
        }
        // Aufholen (hub#202): full screen, over every tab, on the iPhone and the iPad.
        .fullScreenCover(isPresented: $router.catchUpOpen) {
            if let session { CatchUpView(session: session, router: router) }
        }
        .sheet(item: $router.moderation) { request in
            if let session { ModerationSheet(request: request, session: session) }
        }
        // The search sends the reader's token: the server decides what they may see.
        .task(id: session?.userID) {
            if let session {
                model.siteSearch.setAccount(token: { [weak session] in await MainActor.run { try? session?.client.session().accessToken } },
                                            refresh: { [weak session] in _ = try? await session?.client.displayName() })
            } else {
                model.siteSearch.setAccount(token: nil, refresh: { })
            }
        }
        .sheet(isPresented: $router.showSignIn) {
            SignInView()
                .environmentObject(model)
                .presentationDragIndicator(.visible)
        }
        // No network or a weak one: said above the tab bar on every tab (phlp, 2026-12-05).
        .overlay(alignment: .bottom) {
            ConnectionBanner { ConnectionStatus.shared.retryNow() }
                .padding(.bottom, 90)
                .animation(.default, value: connection.state)
        }
        .overlay(alignment: .bottom) {
            if let notice = router.notice {
                Text(notice)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, connection.state == .good ? 90 : 160)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task {
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation { router.notice = nil }
                    }
            }
        }
        .animation(.default, value: router.notice)
        // "Raum ist stumm", with "Rückgängig" (ChatSteps.choose), on every tab.
        .overlay(alignment: .bottom) {
            ChatStepNoticeBar().padding(.bottom, connection.state == .good ? 90 : 160)
        }
        #if DEBUG
        .modifier(ShownToUITests(router: router))
        #endif
    }

    /// Blog, one, (two,) Für dich, Suche, Ich: "Ich" at the far right with the search before it
    /// (Thorsten, 2026-12-06), so the search is a plain tab, not iOS's search tab, which always
    /// stands apart at the end. Signed out or without #one: Blog, one, Suche. Never more than 5
    /// (Router.Tab).
    ///
    /// Wide (an iPad's regular-width window, a member): Mediathek, Blog, Foyer, Threads, Direkt
    /// (hub#234, while direct messages are on), Für dich, the search loupe, and Ich as the profile button: the web chat's sections plus the Mediathek,
    /// in the system's tab bar at the top, not a sidebar (Thorsten, 2026-12-10).
    private var tabs: some View {
        // Through select(_:): the system sets the selection again when the selected tab is
        // tapped, which the Blog tab answers on the iPad (ios#371).
        TabView(selection: Binding(get: { router.tab }, set: { router.select($0) })) {
            // Wide: the Mediathek first, and where the app opens (Thorsten, 2026-12-10).
            if let session, router.wide {
                Tab("Mediathek", systemImage: "tv", value: Router.Tab.mediathek) {
                    LazyTab(.mediathek, router: router) { MediathekTab(router: router, session: session) }
                }
            }
            Tab("Blog", systemImage: "doc.richtext", value: Router.Tab.blog) {
                LazyTab(.blog, router: router) { BlogTab(router: router, session: session, web: model.blogWeb) }
            }
            // #one for everyone: the rooms for members, otherwise sign-in or "Nur für
            // #one-Mitglieder". Für dich and Ich for members only (Thorsten, 2026-11-16/17).
            // One "#": the big symbol; the label says "one" (Thorsten, 2026-11-20).
            if let session, router.wide {
                // The Foyer has no badge: in portrait its room goes to Threads' mark when there is
                // one, else "Für dich" had no place in the bar (ios#551). With "Direkt" it has none.
                Tab(Self.roomForBadge("Foyer", wide: router.threadsMark == .none && !router.hasDirects), systemImage: "sofa", value: Router.Tab.foyer) {
                    LazyTab(.foyer, router: router) { FoyerTab(router: router, session: session) }
                }
                Tab(Self.roomForBadge("Threads", wide: router.threadsMark != .none, withDirects: router.hasDirects), systemImage: "bubble.left.and.text.bubble.right",
                    value: Router.Tab.threads) {
                    LazyTab(.threads, router: router) { ThreadsTab(router: router, session: session) }
                }
                .badge(Self.badge(router.threadsMark))
                .accessibilityLabel(NewsMark.spoken("Threads", router.threadsMark))
                if router.hasDirects {
                    Tab(Self.roomForBadge(DirectMessagesTexts.title, wide: true, withDirects: true), systemImage: "bubble.left",
                        value: Router.Tab.direct) {
                        LazyTab(.direct, router: router) { DirectTab(router: router, session: session) }
                    }
                    .badge(Self.badge(router.directMark))
                    .accessibilityLabel(DirectMessagesTexts.spoken(router.directMark))
                }
            } else {
                Tab("one", systemImage: "number", value: Router.Tab.chat) {
                    LazyTab(.chat, router: router) { OneChatGate(router: router, session: session) }
                }
                .badge(Self.badge(router.oneDot ? .dot : .none))
            }
            if let session, router.isMember {
                Tab(Self.roomForBadge("Für dich", wide: router.wide, withDirects: router.wide && router.hasDirects), systemImage: "bell", value: Router.Tab.forYou) {
                    LazyTab(.forYou, router: router) { ForYouView(session: session, model: session.forYou, router: router) }
                }
                .badge(router.forYouBadge)
            }
            if !Self.searchAsRole {
                Tab("Suche", systemImage: "magnifyingglass", value: Router.Tab.search) { searchScreen }
            }
            if let session, router.isMember, !router.wide {
                Tab("Ich", systemImage: "person", value: Router.Tab.me) {
                    LazyTab(.me, router: router) { MeView(session: session, prefs: session.notificationPrefs, router: router) }
                }
            }
            // On iPhone the search is the round glass button at the far right of the bar, apart
            // from the tabs (iOS 26 search tab; testers' decision 2026-12-07, #237). iPad keeps
            // it as a tab before Ich.
            if Self.searchAsRole {
                // Without a title and symbol of its own: with them the system drew it as a fifth
                // tab in the row (iOS 27), not as the round button apart.
                Tab(value: Router.Tab.search, role: .search) { searchScreen }
            }
        }
        // On iPhone the search field belongs to the tab view, so the bar sets the search button
        // apart and turns into the field when it is chosen (iOS 26/27 search tab, #237).
        .modifier(TabViewSearch(model: model.siteSearch, enabled: Self.searchAsRole))
        .onChange(of: LayoutMode.wideTabs(layout, member: router.isMember, signedIn: session != nil), initial: true) { _, wide in
            router.wide = wide
        }
        .onAppear { router.blogHome = { [weak web = model.blogWeb] in web?.goHome() } }
        // Wide: "Ich" is the profile button at the top right, level with the tab bar.
        .overlay(alignment: .topTrailing) {
            // Not over the search field the tab bar turns into (Thorsten, 2026-12-10).
            if let session, router.wide, router.tab != .search {
                ProfileButton(session: session) { router.showMe = true }
                    .padding(.trailing, 24)
                    .padding(.top, 6)
            }
        }
        .sheet(isPresented: $router.showMe) {
            if let session {
                MeView(session: session, prefs: session.notificationPrefs, router: router)
                    .environmentObject(model)
                    // A card on the iPad, not the sheet's see-through glass (Thorsten, 2026-12-10).
                    .presentationBackground(Theme.group)
                    .presentationCornerRadius(26)
            }
        }
    }

    /// The search as the bar's search button (iPhone) rather than a tab of its own (iPad).
    /// The iPad too (Thorsten, 2026-12-10): there the search role draws a loupe at the bar's end,
    /// as Apple's own iPad apps do, instead of the word "Suche" that overflowed the top bar.
    private static var searchAsRole: Bool { true }

    /// The Threads tab's mark: the mentions' number, or an empty badge as the dot, both red
    /// (TabBadgeTint).
    static func badge(_ mark: ChatNews.Mark) -> Text? {
        switch mark {
        case .none: nil
        case .dot: Text(verbatim: " ")
        case .mentions(let count, _): Text(verbatim: NewsMark.count(count))
        }
    }

    /// The iPad's top tab bar pins a badge to its label's corner, where it touches the next tab;
    /// it has no setting for the room. An en space after the title gives the pill that room
    /// (Thorsten, 2026-12-10). VoiceOver reads past it.
    ///
    /// The system makes that bar about 605 pt wide at most, in any window, and puts what is over
    /// behind a ">" (measured on iPadOS 27, 2026-12-26). With "Direkt" three titles have a badge, and
    /// three en spaces took "Für dich" out of sight on every iPad. So each has half the room then, a
    /// mark or not: the bar stays as wide when one comes.
    static func roomForBadge(_ title: String, wide: Bool, withDirects: Bool = false) -> String {
        withDirects ? title + "\u{2005}" : wide ? title + "\u{2002}" : title
    }

    /// The room the search was opened from: #one's room on screen when the search tab came from
    /// the #one tab (hub#53).
    private func searchRoom(before tab: Router.Tab) -> SearchRoom? {
        guard tab == .chat, let id = router.roomOnScreen else { return nil }
        let name = session?.oneRooms.first { $0.id == id }?.name ?? ""
        return SearchRoom(id: id, name: name.hasPrefix("#") ? String(name.dropFirst()) : name)
    }

    private var searchScreen: some View {
        SiteSearchTabScreen(model: model.siteSearch, router: router, session: session) { router.openSearchHit($0) }
            .modifier(MiniPlayerRoom(players: EpisodePlayers.shared, router: router))
    }

    /// "one" shows #one's rooms, in the #one red; "Mediathek" is #one's too. The Foyer
    /// and Threads stay teal, as the web chat's sidebar.
    private var isOneTab: Bool {
        router.tab == .chat || router.tab == .mediathek
    }

    /// Für dich's place in the tab bar, counted from 0.
    private static let forYouSlot = 2

    private func openSearchTarget() {
        guard let target = searchTarget else { return }
        searchTarget = nil
        if case .outside(let url) = target {
            if !model.open(url) { LinkOpener.open(url) }
        } else {
            router.open(hit: target)
        }
    }

    /// #one-Chat counts unread messages in the channel, for members.
}

#if DEBUG
/// What UI tests read or ask for, since the screen does not offer it (debug builds only). A
/// modifier of its own: in `body` the chain got too long for the compiler on a slow Mac.
private struct ShownToUITests: ViewModifier {
    @ObservedObject var router: Router

    /// "Direkt" and the dot on "one" (the iPhone's layout), only while there is one of them.
    private var direct: String {
        let mark = switch router.directMark {
        case .none: ""
        case .dot: " direct=dot"
        case .mentions(let count, _): " direct=\(count)"
        }
        return mark + (router.oneDot && !router.wide ? " one=dot" : "")
    }

    func body(content: Content) -> some View {
        content
            // Für dich's badge and the number written on the icon: iOS 26's tab bar does not
            // expose them (IPHONEBLOG_EXPOSE_BADGES=1).
            .overlay(alignment: .topLeading) {
                if TestSwitches.isOn("IPHONEBLOG_EXPOSE_BADGES") {
                    Text("foryou=\(router.forYouBadge) icon=\(router.iconBadge)\(direct)")
                        .font(.system(size: 1)).opacity(0.02)
                        .accessibilityIdentifier("debug.badges")
                }
            }
            // Which messages have lit up, and how often: the light is gone before a test can look
            // (IPHONEBLOG_EXPOSE_LIGHTS=1).
            .overlay(alignment: .topLeading) {
                if TestSwitches.isOn("IPHONEBLOG_EXPOSE_LIGHTS") {
                    Text(Self.lights(ChatJumpLight.shared.lit))
                        .font(.system(size: 1)).lineLimit(1).frame(maxWidth: 100).opacity(0.02)
                        .accessibilityIdentifier("debug.lights")
                }
            }
            // What the Picture in Picture window's "back to the app" does, a button of the system's
            // that the simulators do not offer everywhere: the UI test posts this notification
            // (IPHONEBLOG_EXPOSE_RESTORE=1).
            .onAppear(perform: listenForRestore)
    }

    private static func lights(_ lit: [String: Int]) -> String {
        let pairs: [String] = lit.map { (id: String, times: Int) -> String in "\(id)=\(times)" }
        return "lit " + pairs.sorted().joined(separator: " ")
    }

    private func listenForRestore() {
        guard TestSwitches.isOn("IPHONEBLOG_EXPOSE_RESTORE") else { return }
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            Task { @MainActor in
                guard let episode = EpisodePlayers.shared.nowPlaying?.episode else { return }
                EpisodePlayers.shared.restore?(episode, .chat)
            }
        }, "de.iphoneblog.ui-test.restore" as CFString, nil, .deliverImmediately)
    }
}
#endif

/// A tab's screens, built the first time the tab shows. At launch only the selected tab is
/// built; the Blog's web view, Für dich and Ich cost about 0.4 s before #one could open a room
/// (2026-11-21, docs/performance.md). Badges sit on the tab item and count from the start.
private struct LazyTab<Content: View>: View {
    let tab: Router.Tab
    @ObservedObject var router: Router
    let content: () -> Content

    init(_ tab: Router.Tab, router: Router, @ViewBuilder content: @escaping () -> Content) {
        self.tab = tab
        self.router = router
        self.content = content
    }

    /// The wide layout's tabs whose open room or thread keeps the mini player's room itself.
    private static var roomPerColumn: Set<Router.Tab> { [.foyer, .threads, .forYou] }

    var body: some View {
        if router.visitedTabs.contains(tab) {
            // The wide layout's list tabs keep the corner card's room in the column under it, not
            // across the list beside it (#385).
            content()
                .modifier(MiniPlayerRoom(players: EpisodePlayers.shared, router: router,
                                         on: !(router.wide && Self.roomPerColumn.contains(tab))))
        } else {
            Theme.background
        }
    }
}


/// Any navigation under an open episode page minimizes it (docs/players.md, "Leaving a page").
private struct MinimizesPageOnNavigation: ViewModifier {
    @ObservedObject var router: Router

    func body(content: Content) -> some View {
        content
            .onChange(of: router.places.chatPath) { router.minimizePage() }
            .onChange(of: router.places.blogPath) { router.minimizePage() }
            .onChange(of: router.places.forYouPath) { router.minimizePage() }
            .onChange(of: router.places.mePath) { router.minimizePage() }
            .onChange(of: router.blogPageRequest) { router.minimizePage() }
            .onChange(of: router.places.searchPath) { router.minimizePage() }
    }
}

/// "Ich" in the wide layout: the member's picture (or a person) in a circle, at the top right.
private struct ProfileButton: View {
    @ObservedObject var session: ChatSession
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Group {
                if let avatar = session.avatar {
                    Image(uiImage: avatar).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.regularMaterial)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(Circle())
            .modifier(ProfileGlass())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ich")
        .accessibilityIdentifier("profile.button")
    }
}

/// Liquid Glass on iOS 26 and later, a thin ring before.
/// A hairline round the avatar. No Liquid Glass: its lens drew a stray teal arc under the
/// picture, the app's tint caught in the glass (Thorsten, 2026-12-10).
private struct ProfileGlass: ViewModifier {
    func body(content: Content) -> some View {
        content.overlay(Circle().stroke(.quaternary))
    }
}
