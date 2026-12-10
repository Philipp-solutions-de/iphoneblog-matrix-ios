import SwiftUI

/// The tab bar (preview 1): Blog, #one-Chat, @Mentions (signed in only), Ich.
/// The app opens on Blog, readable without an account; sign-in is offered where writing starts.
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
    /// Regular on an iPad's full screen and wide windows: the wide tabs (Router.wide).
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var confirmReadAll = false
    /// A search hit's place, opened as the search overlay closes.
    @State private var searchTarget: Router.SearchTarget?
    @ObservedObject var router: Router
    /// Nil while signed out.
    let session: ChatSession?

    var body: some View {
        tabs
        // A hit opens where it lives (its tab); a link goes to Safari, as links from the blog do.
        .onAppear {
            // The Picture in Picture window's restore button: the episode's page again, above
            // the screen the reader is on (#243).
            EpisodePlayers.shared.restore = { [router] episode, _ in router.openEpisode(episode) }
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
            if new == .search { model.siteSearch.opened(from: searchRoom(before: old)) }
        }
        // Its unread badges teal everywhere, the one tab's too (Kyrios, 2026-12-05; TabBadgeTint).
        .background(TabBadgeTint(isOne: isOneTab))
        // A long press on "Für dich": everything read, while there is something (haptic).
        .background {
            if let session, router.isMember {
                // Blog, one, (two,) Für dich: the third slot, the fourth with tab two.
                TabLongPress(index: Self.forYouSlot) {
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
                    await session.forYou.markAllRead(.all)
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
        // Safari; anything else as before.
        .environment(\.openURL, OpenURLAction { url in model.open(url) ? .handled : .systemAction })
        .sheet(item: $router.presentedURL) { url in
            if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                SafariView(url: url).ignoresSafeArea()
            }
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
        #if DEBUG
        // UI tests read the tab badges here: iOS 26's tab bar does not expose them
        // (IPHONEBLOG_EXPOSE_BADGES=1; debug builds only).
        .overlay(alignment: .topLeading) {
            if ProcessInfo.processInfo.environment["IPHONEBLOG_EXPOSE_BADGES"] == "1" {
                Text("foryou=\(router.forYouBadge) chat=\(router.chatBadge)")
                    .font(.system(size: 1)).opacity(0.02)
                    .accessibilityIdentifier("debug.badges")
            }
        }
        #endif
    }

    /// Blog, one, (two,) Für dich, Suche, Ich: "Ich" at the far right with the search before it
    /// (Thorsten, 2026-12-06), so the search is a plain tab, not iOS's search tab, which always
    /// stands apart at the end. Signed out or without #one: Blog, one, Suche. Never more than 5
    /// (Router.Tab).
    ///
    /// Wide (an iPad's regular-width window, a member): Blog, Foyer, Threads, Für dich, Mediathek,
    /// Suche, Ich, as the web chat's sidebar plus the Mediathek (Thorsten, 2026-12-10). The
    /// system's adaptable tab bar draws them as a sidebar on the iPad and as the bar on the iPhone.
    private var tabs: some View {
        TabView(selection: $router.tab) {
            Tab("Blog", systemImage: "doc.richtext", value: Router.Tab.blog) {
                LazyTab(.blog, router: router) { BlogTab(router: router, session: session, web: model.blogWeb) }
            }
            // #one for everyone: the rooms for members, otherwise sign-in or "Nur für
            // #one-Mitglieder". Für dich and Ich for members only (Thorsten, 2026-11-16/17).
            // One "#": the big symbol; the label says "one" (Thorsten, 2026-11-20).
            if let session, router.wide {
                Tab("Foyer", systemImage: "sofa", value: Router.Tab.foyer) {
                    LazyTab(.foyer, router: router) { FoyerTab(router: router, session: session) }
                }
                .badge(router.chatBadge)
                Tab("Threads", systemImage: "bubble.left.and.text.bubble.right", value: Router.Tab.threads) {
                    LazyTab(.threads, router: router) { ThreadsTab(router: router, session: session) }
                }
            } else {
                Tab("one", systemImage: "number", value: Router.Tab.chat) {
                    LazyTab(.chat, router: router) { OneChatGate(router: router, session: session) }
                }
                .badge(router.chatBadge)
            }
            if let session, router.isMember {
                #if TWO
                // "two": the same rooms on our own conversation views, to compare with "one"
                // (docs/two.md). Members only, and only with the compiler flag TWO.
                Tab("two", systemImage: "number.square", value: Router.Tab.two) {
                    LazyTab(.two, router: router) { TwoChatTab(router: router, session: session) }
                }
                #endif
                Tab("Für dich", systemImage: "bell", value: Router.Tab.forYou) {
                    LazyTab(.forYou, router: router) { ForYouView(session: session, model: session.forYou, router: router) }
                }
                .badge(router.forYouBadge)
            }
            if let session, router.wide {
                Tab("Mediathek", systemImage: "tv", value: Router.Tab.mediathek) {
                    LazyTab(.mediathek, router: router) { MediathekTab(router: router, session: session) }
                }
            }
            if !Self.searchAsRole {
                Tab("Suche", systemImage: "magnifyingglass", value: Router.Tab.search) { searchScreen }
            }
            if let session, router.isMember {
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
        .tabViewStyle(.sidebarAdaptable)
        .modifier(TabViewSearch(model: model.siteSearch, enabled: Self.searchAsRole))
        .onChange(of: MediathekLayout.applies(sizeClass) && router.isMember && session != nil, initial: true) { _, wide in
            router.wide = wide
        }
    }

    /// The search as the bar's search button (iPhone) rather than a tab of its own (iPad).
    private static var searchAsRole: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// The room the search was opened from: #one's room on screen when the search tab came from
    /// the #one tab (hub#53).
    private func searchRoom(before tab: Router.Tab) -> SearchRoom? {
        guard tab == .chat, let id = router.roomOnScreen else { return nil }
        let name = session?.oneRooms.first { $0.id == id }?.name ?? ""
        return SearchRoom(id: id, name: name.hasPrefix("#") ? String(name.dropFirst()) : name)
    }

    private var searchScreen: some View {
        SiteSearchTabScreen(model: model.siteSearch) { router.openSearchHit($0) }
            .modifier(MiniPlayerRoom(players: EpisodePlayers.shared, router: router))
    }

    /// "one" and "two" both show #one's rooms, in the #one red; "Mediathek" is #one's too. The Foyer
    /// and Threads stay teal, as the web chat's sidebar.
    private var isOneTab: Bool {
        #if TWO
        router.tab == .chat || router.tab == .two || router.tab == .mediathek
        #else
        router.tab == .chat || router.tab == .mediathek
        #endif
    }

    /// Für dich's place in the tab bar, counted from 0.
    #if TWO
    private static let forYouSlot = 3
    #else
    private static let forYouSlot = 2
    #endif

    private func openSearchTarget() {
        guard let target = searchTarget else { return }
        searchTarget = nil
        if case .outside(let url) = target {
            if !model.open(url) { UIApplication.shared.open(url) }
        } else {
            router.open(target)
        }
    }

    /// #one-Chat counts unread messages in the channel, for members.
}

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

    var body: some View {
        if router.visitedTabs.contains(tab) {
            content()
                .modifier(MiniPlayerRoom(players: EpisodePlayers.shared, router: router))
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
            .onChange(of: router.chatPath) { router.minimizePage() }
            .onChange(of: router.blogPath) { router.minimizePage() }
            .onChange(of: router.forYouPath) { router.minimizePage() }
            .onChange(of: router.mePath) { router.minimizePage() }
            .onChange(of: router.blogPageRequest) { router.minimizePage() }
    }
}
