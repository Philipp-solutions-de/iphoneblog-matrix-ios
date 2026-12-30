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
        NavigationStack(path: $router.places.searchPath) {
            SiteSearchResultsList(model: model, open: open, openMember: { session?.openUser(userID: $0) },
                                  back: { router.tab = router.tabBeforeSearch })
                .modifier(LeaveOutBlocked(model: model, mentions: session?.mentions))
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
            // tab view it showed at the top of Blog, Für dich and Ich too, where only
            // the round button belongs (decided 2026-12-08). In the search tab's content the system
            // still puts it in the bar's place when the round button is chosen.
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
    @Environment(\.layoutMode) private var layout
    /// The field active, with the keyboard up.
    @FocusState private var focused: Bool

    /// No placeholder: the field stays empty until the reader types (ios#458, agreed 2026-12-17).
    private let prompt = ""

    func body(content: Content) -> some View {
        if layout.isWide {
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

/// Blocked in the profile a hit opened, or in another client: gone from the people found.
private struct LeaveOutBlocked: ViewModifier {
    let model: SiteSearchModel
    let mentions: MentionsModel?

    func body(content: Content) -> some View {
        if let mentions {
            content.onReceive(mentions.$blocked) { model.leaveOut($0) }
        } else {
            content
        }
    }
}

/// The hits as a plain iOS list; a new word or filter starts at the top.
struct SiteSearchResultsList: View {
    @ObservedObject var model: SiteSearchModel
    let open: (SiteSearchHit) -> Void
    let openMember: (String) -> Void
    /// Back to the tab the search was opened from (#313).
    var back: (() -> Void)?

    var body: some View {
        // The list is a new one for each filter. In a container of its own, or the pills around it
        // would start anew with it, back at the row's beginning.
        ZStack {
            List {
                if model.signedIn, model.filter != .members, let room = model.fromRoom {
                    RoomScopeSwitch(model: model, room: room)
                }
                ForEach(model.hits) { hit in
                    SiteSearchHitCell(hit: hit, open: open)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                        .onAppear { if hit.id == model.hits.last?.id { model.loadMore() } }
                }
                ForEach(model.members.hits) { hit in
                    MemberHitRow(hit: hit) { openMember(hit.id) }
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                }
                if model.members.hasMore { MemberSearchMore() }
                if model.loadingMore {
                    ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .id("\(model.filter.rawValue)-\(model.onlyRoom)")
            .scrollDismissesKeyboard(.immediately)
            .overlay {
                if model.filter == .members {
                    if model.members.hits.isEmpty { MemberSearchStatus(model: model) }
                } else if model.hits.isEmpty {
                    if model.onlyRoom, let room = model.fromRoom, model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                        ContentUnavailableView("#\(room.name) durchsuchen", systemImage: "magnifyingglass",
                                               description: Text("Nur Nachrichten aus diesem Raum."))
                    } else if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                        // Just the heading, with no line under it (ios#458, agreed 2026-12-17): a line
                        // naming the kinds was wrong once a filter was set.
                        ContentUnavailableView("Suche", systemImage: "magnifyingglass")
                    } else {
                        SiteSearchStatus(model: model)
                    }
                }
            }
            .accessibilityIdentifier("site-search.list")
        }
        // Over the hits, always: a reader narrows a search without typing it again (#313).
        .safeAreaInset(edge: .top, spacing: 0) { SiteSearchScopePills(model: model, back: back) }
    }
}

/// Alle · Beiträge · Medien · Links · Foyer · Mitglieder (imported Slack messages are under Foyer, #310),
/// as a row of pills above the hits (no pills when only one would show, in one room), and
/// before them the back button: iOS hides the navigation bar while the search is active, so
/// it sits here, top left, as the system draws it (a 44 pt glass circle, #313).
struct SiteSearchScopePills: View {
    @ObservedObject var model: SiteSearchModel
    var back: (() -> Void)?
    /// More pills to the right than the screen shows.
    @State private var goesOn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let filters = SiteSearchFilter.visible(findsMembers: model.findsMembers, inRoom: model.onlyRoom)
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
                    .modifier(BackButtonSurface())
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
        ScrollViewReader { row in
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
                        .id(filter)
                    }
                }
                .padding(.horizontal, back == nil ? 16 : 8)
                .padding(.vertical, 8)
            }
            // The chosen pill is always whole in sight, clear of the fade: chosen here, reset by a new
            // search, or the row laid out anew. In the middle, or as near to it as the row goes.
            .onChange(of: model.filter) { _, filter in withAnimation(reduceMotion ? nil : .snappy) { row.scrollTo(filter, anchor: .center) } }
            .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentSize.width, $0.containerSize.width] } action: { _, _ in row.scrollTo(model.filter, anchor: .center) }
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.width - $0.visibleRect.maxX > 1 } action: { _, more in goesOn = more }
            // On the widest iPhones the last pill in sight ends right at the edge: without the fade
            // nothing said that another one follows.
            .mask {
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, goesOn ? .clear : .black], startPoint: .leading, endPoint: .trailing).frame(width: 40)
                }
            }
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
