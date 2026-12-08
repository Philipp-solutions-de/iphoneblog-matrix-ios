import SwiftUI

/// The search over the blog and #one (ADR-0010): on iPhone the round search button at the bar's right (#237, 2026-12-07), on iPad a tab before "Ich" (first iOS 26 search tab: the magnifier at the
/// tab bar's end, its field in the tab bar's place at the bottom, as in Music, Podcasts and the
/// App Store (Thorsten, 2026-12-06: variant 3, after a magnifier on every tab and an overlay that
/// "nach Web aussah"). The tab's screen: the system search field, the filters as its scope bar,
/// the hits as a plain list.
struct SiteSearchTabScreen: View {
    @ObservedObject var model: SiteSearchModel
    /// False on iPhone: there the field is the tab view's (TabViewSearch), in the bar's place.
    var fieldHere = true
    let open: (SiteSearchHit) -> Void

    var body: some View {
        NavigationStack {
            if fieldHere {
                SiteSearchResultsList(model: model, open: open)
                    .tabTitle("Suche", id: "search")
                    // The field on this tab only: on the tab view it showed on every tab and stayed
                    // over the article a hit opened.
                    .modifier(SiteSearchField(model: model))
            } else {
                SiteSearchResultsList(model: model, open: open)
                    .tabTitle("Suche", id: "search")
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
            content
                .modifier(SiteSearchField(model: model))
                .tabViewSearchActivation(.searchTabSelection)
        } else if enabled {
            content.modifier(SiteSearchField(model: model))
        } else {
            content
        }
    }
}

/// The search field of the search tab, with Alle · Beiträge · Videos · Links ·
/// Chat as its scopes.
struct SiteSearchField: ViewModifier {
    @ObservedObject var model: SiteSearchModel

    func body(content: Content) -> some View {
        content
            .searchable(text: $model.query, prompt: model.signedIn ? "Blog und #one durchsuchen" : "Blog durchsuchen")
            .searchScopes($model.filter, activation: .onSearchPresentation) {
                ForEach(SiteSearchFilter.allCases) { Text($0.title).tag($0) }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}

/// The hits as a plain iOS list; a new word or filter starts at the top.
struct SiteSearchResultsList: View {
    @ObservedObject var model: SiteSearchModel
    let open: (SiteSearchHit) -> Void

    var body: some View {
        List {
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
        .id(model.filter)
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if model.hits.isEmpty {
                if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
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
    }
}
