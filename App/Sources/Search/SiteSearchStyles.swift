import SwiftUI

/// Design round 2026-12-06 (Thorsten: the overlay "sieht nach Web aus"): three ways to make the
/// site search look like iOS, to compare on screenshots. Debug builds pick one with
/// IPHONEBLOG_SEARCH_STYLE; everything else keeps the overlay.
/// - glass: the overlay on Liquid Glass and the system's materials, no card, no grey veil.
/// - nav: the system search in the Blog's navigation bar; the hits replace the page.
/// - tab: iOS 26's search tab at the end of the tab bar; the field sits at the bottom.
enum SiteSearchStyle: String {
    case overlay, glass, nav, tab

    static let current: SiteSearchStyle = {
        #if DEBUG
        return SiteSearchStyle(rawValue: ProcessInfo.processInfo.environment["IPHONEBLOG_SEARCH_STYLE"] ?? "") ?? .overlay
        #else
        return .overlay
        #endif
    }()
}

/// The field's and the close button's surface: Liquid Glass (iOS 26) or a thin material before
/// it, or our own fill.
struct SearchChrome<S: Shape>: ViewModifier {
    let glass: Bool
    let shape: S
    let fill: Color

    func body(content: Content) -> some View {
        if glass {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular.interactive(), in: shape)
            } else {
                content.background(.regularMaterial, in: shape)
            }
        } else {
            content.background(fill, in: shape)
        }
    }
}

/// The hits' panel: glass like Safari's suggestions, or our card with its line and shadow.
struct SearchPanelChrome: ViewModifier {
    let glass: Bool
    let dark: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: glass ? 28 : 18, style: .continuous)
        if glass {
            if #available(iOS 26.0, *) {
                content.clipShape(shape).glassEffect(.regular, in: shape)
            } else {
                content.background(.regularMaterial, in: shape).clipShape(shape)
            }
        } else {
            content
                .background(Theme.background, in: shape)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Theme.line, lineWidth: 1 / 3))
                .shadow(color: .black.opacity(dark ? 0.5 : 0.16), radius: 18, y: 8)
        }
    }
}

/// The hits as a plain iOS list over the whole screen (styles nav and tab).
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
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if model.hits.isEmpty {
                if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView(model.signedIn ? "Blog und #one durchsuchen" : "Blog durchsuchen",
                                           systemImage: "magnifyingglass",
                                           description: Text("Beiträge, Videos, Links und Diskussionen."))
                } else {
                    SiteSearchStatus(model: model)
                }
            }
        }
        .accessibilityIdentifier("site-search.list")
    }
}

/// Style nav: the system's search field in the navigation bar, "Abbrechen" beside it, the
/// filters as its scope bar, the hits over the page.
struct SiteSearchNavStyle: ViewModifier {
    @ObservedObject var model: SiteSearchModel
    @ObservedObject var router: Router

    @ViewBuilder
    func body(content: Content) -> some View {
        if SiteSearchStyle.current != .nav {
            content
        } else {
        content
            .overlay {
                if router.showSiteSearch {
                    SiteSearchResultsList(model: model) { router.openSearchHit($0) }
                        .background(Theme.background)
                }
            }
            .searchable(text: $model.query, isPresented: $router.showSiteSearch,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: model.signedIn ? "Blog und #one durchsuchen" : "Blog durchsuchen")
            .searchScopes($model.filter, activation: .onSearchPresentation) {
                ForEach(SiteSearchFilter.allCases) { Text($0.title).tag($0) }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
    }
}

/// Style tab: the screen of iOS 26's search tab. Its field sits in the tab bar's place at the
/// bottom, as in Music, Podcasts and the App Store.
struct SiteSearchTabScreen: View {
    @ObservedObject var model: SiteSearchModel
    let open: (SiteSearchHit) -> Void

    var body: some View {
        NavigationStack {
            SiteSearchResultsList(model: model, open: open)
                .navigationTitle("Suche")
                .searchable(text: $model.query, prompt: model.signedIn ? "Blog und #one durchsuchen" : "Blog durchsuchen")
                .searchScopes($model.filter, activation: .onSearchPresentation) {
                    ForEach(SiteSearchFilter.allCases) { Text($0.title).tag($0) }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}
