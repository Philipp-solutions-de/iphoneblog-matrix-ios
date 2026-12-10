import SwiftUI

/// The search over the blog and #one (ADR-0010): on iPhone the round search button at the bar's right (#237, 2026-12-07), on iPad a tab before "Ich" (first iOS 26 search tab: the magnifier at the
/// tab bar's end, its field in the tab bar's place at the bottom, as in Music, Podcasts and the
/// App Store (Thorsten, 2026-12-06: variant 3, after a magnifier on every tab and an overlay that
/// "nach Web aussah"). The tab's screen: the system search field, the filters as its scope bar,
/// the hits as a plain list.
struct SiteSearchTabScreen: View {
    @ObservedObject var model: SiteSearchModel
    @ObservedObject var router: Router
    /// Nil while signed out.
    let session: ChatSession?
    let open: (SiteSearchHit) -> Void

    var body: some View {
        // A post a hit opens is pushed here, over the hits (#323).
        NavigationStack(path: $router.searchPath) {
            SiteSearchResultsList(model: model, open: open, back: { router.tab = router.tabBeforeSearch })
                .tabTitle("Suche", id: "search")
                // The field on this tab only, on iPhone and iPad: on the tab view it showed on
                // every tab and stayed over the article a hit opened.
                .modifier(SiteSearchField(model: model))
                .navigationDestination(for: Router.SearchRoute.self) { route in
                    switch route {
                    case .post(let url):
                        SearchPostPage(post: url, router: router, session: session)
                    case .discussion(let article):
                        DiscussionView(route: .article(article), session: session, router: router)
                            .miniPlayerRoom(router)
                    }
                }
        }
    }
}

/// The search field on the tab view, for the bar's search button (iPhone, #237): chosen, the
/// button grows into the field; other tabs do not show it (searchTabSelection).
struct TabViewSearch: ViewModifier {
    @ObservedObject var model: SiteSearchModel
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled, #available(iOS 26, *) {
            // The field is the search tab's own (SiteSearchTabScreen), not the tab view's: on the
            // tab view it showed at the top of Blog, Für dich and Ich too (2026-12-08: "nur die
            // Lupe rechts unten"). In the search tab's content the system still puts it in the
            // bar's place when the round button is chosen.
            content
                .tabViewSearchActivation(.searchTabSelection)
        } else if enabled {
            content.modifier(SiteSearchField(model: model))
        } else {
            content
        }
    }
}

/// The search field of the search tab. Its filters are the pills over the hits
/// (SiteSearchScopePills), not the field's scope bar, which went away once hits showed (#313).
struct SiteSearchField: ViewModifier {
    @ObservedObject var model: SiteSearchModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The field active, with the keyboard up.
    @FocusState private var focused: Bool

    private var prompt: String { model.signedIn ? "Blog und #one durchsuchen" : "Blog durchsuchen" }

    func body(content: Content) -> some View {
        if MediathekLayout.applies(sizeClass) {
            // iPad: our own field below the tab bar, focused the moment the magnifier is chosen.
            // The system's search field hid the tab bar while active (Thorsten, 2026-12-10: the
            // top navigation stays visible, also while searching).
            content
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) { wideField }
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focused = true }
                }
        } else {
            fields(content.searchable(text: $model.query, prompt: prompt))
        }
    }

    /// The iPad's field, as the system draws one; the filters are the pills over the hits.
    private var wideField: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(prompt, text: $model.query)
                    .focused($focused)
                    .submitLabel(.search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !model.query.isEmpty {
                    Button { model.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Suchbegriff löschen")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .padding(.horizontal, 20)
        .padding(.top, 70)
        .padding(.bottom, 10)
        .background(Color(.systemBackground))
    }

    private func fields(_ content: some View) -> some View {
        content
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}

/// The hits as a plain iOS list; a new word or filter starts at the top.
struct SiteSearchResultsList: View {
    @ObservedObject var model: SiteSearchModel
    let open: (SiteSearchHit) -> Void
    /// Back to the tab the search was opened from (#313).
    var back: (() -> Void)?

    var body: some View {
        List {
            if model.signedIn, let room = model.fromRoom {
                RoomScopeSwitch(model: model, room: room)
            }
            ForEach(model.hits) { hit in
                SiteSearchHitCell(hit: hit, open: open)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                    .onAppear { if hit.id == model.hits.last?.id { model.loadMore() } }
            }
            if model.loadingMore {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .id("\(model.filter.rawValue)-\(model.onlyRoom)")
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if model.hits.isEmpty {
                if model.onlyRoom, let room = model.fromRoom, model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView("#\(room.name) durchsuchen", systemImage: "magnifyingglass",
                                           description: Text("Nur Nachrichten aus diesem Raum."))
                } else if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView(model.signedIn ? "Blog und #one durchsuchen" : "Blog durchsuchen",
                                           systemImage: "magnifyingglass",
                                           description: Text(model.signedIn ? "Beiträge, Videos, Links und Foyer."
                                                                            : "Beiträge, Links und Diskussionen."))
                } else {
                    SiteSearchStatus(model: model)
                }
            }
        }
        .accessibilityIdentifier("site-search.list")
        // Over the hits, always: a reader narrows a search without typing it again (#313).
        .safeAreaInset(edge: .top, spacing: 0) { SiteSearchScopePills(model: model, back: back) }
    }
}

/// Alle · Beiträge · Videos · Links · Foyer (imported Slack messages are under Foyer, #310),
/// as a row of pills above the hits (no pills when only one would show, in one room), and
/// before them the back button: iOS hides the navigation bar while the search is active, so
/// it sits here, top left, as the system draws it (a 44 pt glass circle, #313).
struct SiteSearchScopePills: View {
    @ObservedObject var model: SiteSearchModel
    var back: (() -> Void)?

    var body: some View {
        let filters = SiteSearchFilter.visible(signedIn: model.signedIn, inRoom: model.onlyRoom)
        if filters.count > 1 || back != nil {
            HStack(spacing: 4) {
                if let back {
                    Button(action: back) {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .modifier(BackButtonSurface(glass: true))
                    .accessibilityLabel("Zurück")
                    .accessibilityIdentifier("site-search.back")
                    .padding(.leading, 16)
                }
                if filters.count > 1 { pills(filters) } else { Spacer() }
            }
            .background(Theme.background)
        }
    }

    private func pills(_ filters: [SiteSearchFilter]) -> some View {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(filters) { filter in
                        let selected = filter == model.filter
                        Button { model.filter = filter } label: {
                            Text(filter.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : Theme.ink)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(selected ? Theme.button : Theme.roomPill, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("site-search.scope.\(filter.rawValue)")
                    }
                }
                .padding(.horizontal, back == nil ? 16 : 8)
                .padding(.vertical, 8)
            }
    }
}

/// "Nur dieser Raum" (hub#53): shown when the search was opened from a room; on, the search
/// sends `room=` and finds that room's messages only.
struct RoomScopeSwitch: View {
    @ObservedObject var model: SiteSearchModel
    let room: SearchRoom

    var body: some View {
        Toggle(isOn: $model.onlyRoom) {
            Text("Nur dieser Raum")
            Text("#" + room.name)
        }
        .tint(Theme.button)
        .accessibilityIdentifier("site-search.only-room")
        .listRowSeparator(.hidden)
    }
}
