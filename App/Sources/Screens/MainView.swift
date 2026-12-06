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
    @State private var confirmReadAll = false
    /// A search hit's place, opened as the search overlay closes.
    @State private var searchTarget: Router.SearchTarget?
    @ObservedObject var router: Router
    /// Nil while signed out.
    let session: ChatSession?

    var body: some View {
        tabs
        // The search styles' lists open a hit the way the overlay does.
        .onAppear {
            router.openSearchHit = { [router] hit in
                searchTarget = Router.target(for: hit, chat: session != nil && router.isMember)
                router.showSiteSearch = false
                searchTabSelected = false
                openSearchTarget()
            }
        }
        // The selected tab in teal, the selected "one" in the #one red (Philip's point, approved;
        // Thorsten's #one tint, 2026-11-20). Only the selected item takes the tint.
        .tint(isOneTab ? Theme.coral : Theme.teal)
        // Its unread badges teal everywhere, the one tab's too (Kyrios, 2026-12-05; TabBadgeTint).
        .background(TabBadgeTint(isOne: isOneTab))
        // A long press on "Für dich": everything read, while there is something (haptic).
        .background {
            if let session, router.isMember {
                // Blog, one, two, Für dich: the fourth slot.
                TabLongPress(index: 3) {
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
            case .active: Task { await session.enterForeground() }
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
            SafariView(url: url).ignoresSafeArea()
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
        // The search over blog and #one, from the magnifier on every tab: a field and its hits
        // over the page (SiteSearchOverlay). A hit closes it and opens where it lives; a link
        // goes to Safari, as links from the blog do.
        .overlay {
            if router.showSiteSearch, SiteSearchStyle.current == .overlay || SiteSearchStyle.current == .glass {
                SiteSearchOverlay(model: model.siteSearch, anchor: router.siteSearchAnchor,
                                  close: { router.showSiteSearch = false }) { hit in
                    searchTarget = Router.target(for: hit, chat: session != nil && router.isMember)
                    router.showSiteSearch = false
                    openSearchTarget()
                }
            }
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

    /// The tab bar as before, or (design round, IPHONEBLOG_SEARCH_STYLE=tab) iOS 26's way with a
    /// search tab at its end.
    @ViewBuilder
    private var tabs: some View {
        if SiteSearchStyle.current == .tab {
            TabView(selection: slot) {
                Tab("Blog", systemImage: "doc.richtext", value: Slot.tab(.blog)) {
                    LazyTab(.blog, router: router) { BlogTab(router: router, session: session, web: model.blogWeb) }
                }
                Tab("one", systemImage: "number", value: Slot.tab(.chat)) {
                    LazyTab(.chat, router: router) { OneChatGate(router: router, session: session) }
                }
                .badge(router.chatBadge)
                if let session, router.isMember {
                    Tab("two", systemImage: "number.square", value: Slot.tab(.two)) {
                        LazyTab(.two, router: router) { TwoChatTab(router: router, session: session) }
                    }
                    Tab("Für dich", systemImage: "bell", value: Slot.tab(.forYou)) {
                        LazyTab(.forYou, router: router) { ForYouView(session: session, model: session.forYou, router: router) }
                    }
                    .badge(router.forYouBadge)
                    Tab("Ich", systemImage: "person", value: Slot.tab(.me)) {
                        LazyTab(.me, router: router) { MeView(session: session, prefs: session.notificationPrefs, router: router) }
                    }
                }
                Tab(value: Slot.search, role: .search) {
                    SiteSearchTabScreen(model: model.siteSearch) { router.openSearchHit($0) }
                }
            }
        } else {
            TabView(selection: $router.tab) {
            LazyTab(.blog, router: router) { BlogTab(router: router, session: session, web: model.blogWeb) }
                .tabItem { Label("Blog", systemImage: "doc.richtext") }
                .tag(Router.Tab.blog)

            // #one for everyone: the rooms for members, otherwise sign-in or "Nur für
            // #one-Mitglieder". Für dich and Ich for members only (Thorsten, 2026-11-16/17).
            LazyTab(.chat, router: router) { OneChatGate(router: router, session: session) }
                // One "#": the big symbol; the label says "one" (Thorsten, 2026-11-20).
                .tabItem { Label("one", systemImage: "number") }
                .tag(Router.Tab.chat)
                .badge(router.chatBadge)

            if let session, router.isMember {
                // "two": the same rooms on our own conversation views, to compare with "one"
                // (docs/architecture.md, "#two: our own chat views"). Members only.
                LazyTab(.two, router: router) { TwoChatTab(router: router, session: session) }
                    .tabItem { Label("two", systemImage: "number.square") }
                    .tag(Router.Tab.two)

                LazyTab(.forYou, router: router) { ForYouView(session: session, model: session.forYou, router: router) }
                    .tabItem { Label("Für dich", systemImage: "bell") }
                    .tag(Router.Tab.forYou)
                    .badge(router.forYouBadge)

                LazyTab(.me, router: router) { MeView(session: session, prefs: session.notificationPrefs, router: router) }
                    .tabItem { Label("Ich", systemImage: "person") }
                    .tag(Router.Tab.me)
            }
            }
        }
    }

    /// A tab of the router's, or the search tab (style tab).
    private enum Slot: Hashable { case tab(Router.Tab), search }
    @State private var searchTabSelected = false
    private var slot: Binding<Slot> {
        Binding(get: { searchTabSelected ? .search : .tab(router.tab) },
                set: { value in
                    switch value {
                    case .search: searchTabSelected = true
                    case .tab(let tab): searchTabSelected = false; router.tab = tab
                    }
                })
    }

    /// "one" and "two" both show #one's rooms, in the #one red.
    private var isOneTab: Bool { router.tab == .chat || router.tab == .two }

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
        } else {
            Theme.background
        }
    }
}

