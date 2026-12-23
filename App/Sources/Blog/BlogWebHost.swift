import SwiftUI

/// The blog's page on screen, for the Blog tab and for a post opened from the search (ios#397):
/// the web view under the tab bar with room at its end for the bar and the mini player (#203,
/// ios#368), and what shows while it loads or when it cannot. The two built this separately.
struct BlogWebHost: View {
    @ObservedObject var web: BlogWebModel
    /// The failure's title: "Blog nicht erreichbar", "Beitrag nicht erreichbar".
    let unreachable: LocalizedStringKey
    /// The mini player over the page's end: the web view's own inset does not take the tab's
    /// extra safe area (MiniPlayerRoom), so its room is added here (#203, Kyrios 2026-12-07).
    @ObservedObject private var players = EpisodePlayers.shared

    init(web: BlogWebModel, unreachable: LocalizedStringKey) {
        self.web = web
        self.unreachable = unreachable
    }

    private var miniPlayer: CGFloat { players.nowPlaying == nil ? 0 : MiniPlayerHost.room }

    var body: some View {
        // The page runs on under the tab bar, so it shows through the glass; the reader that
        // measures the bar (it keeps the safe area) gives the page that much room at its end, or
        // "Ältere Artikel" stayed under the bar (#203).
        GeometryReader { proxy in
            BlogWebView(model: web)
                .ignoresSafeArea(edges: .bottom)
                .onAppear { web.setBottomBar(proxy.safeAreaInsets.bottom, miniPlayer: miniPlayer) }
                .onChange(of: proxy.safeAreaInsets.bottom) { _, bar in web.setBottomBar(bar, miniPlayer: miniPlayer) }
                .onChange(of: miniPlayer) { _, room in web.setBottomBar(proxy.safeAreaInsets.bottom, miniPlayer: room) }
        }
        .background(Theme.background)
        .overlay {
            switch web.phase {
            case .loading:
                ProgressView()
                    .accessibilityLabel("Wird geladen …")
                    .accessibilityIdentifier("blog.loading")
            case .failed:
                ContentUnavailableView {
                    Label(unreachable, systemImage: "wifi.slash")
                } description: {
                    Text("Die Seite lässt sich gerade nicht laden.")
                } actions: {
                    Button("Nochmal versuchen") { web.retry() }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.teal)
                }
                .background(Theme.background)
            case .ready:
                EmptyView()
            }
        }
        .toolbarBackground(Theme.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}

extension View {
    /// Signed in, the page gets the member's WordPress session (#one articles open in full);
    /// signed out, WordPress's cookies go too.
    func blogMember(_ session: ChatSession?, web: BlogWebModel) -> some View {
        task(id: session?.userID) {
            web.setMember(session.map(BlogWebModel.Member.init(session:)))
        }
    }
}

extension BlogWebModel.Member {
    init(session: ChatSession) {
        self.init(userID: session.userID,
                  token: { try? session.client.session().accessToken },
                  refresh: { _ = try? await session.client.displayName() })
    }
}

extension BlogWebModel {
    /// A post a search hit opened: its own page, whose edge swipe belongs to the navigation stack
    /// and returns to the hits (#323).
    static func searchPost(_ post: URL, blog: URL = BlogTab.startURL) -> BlogWebModel {
        BlogWebModel(start: searchPostPage(post, blog: blog), webBackSwipe: false)
    }

    /// The post on the blog the tab shows (www's address on beta becomes beta's), in the app view.
    static func searchPostPage(_ post: URL, blog: URL) -> URL {
        BlogLinks.withAppView(BlogLinks.onBlog(post, start: blog))
    }
}
