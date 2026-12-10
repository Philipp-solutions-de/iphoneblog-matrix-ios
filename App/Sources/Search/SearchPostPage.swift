import SwiftUI

/// A post a search hit opened, pushed over the hits in a web view of its own (#323): the same
/// app view, links and comments as the Blog tab, but back, or the back swipe, returns to the
/// search instead of the page the Blog tab showed before. The Blog tab's page stays as it was.
struct SearchPostPage: View {
    @ObservedObject var router: Router
    /// Nil while signed out.
    let session: ChatSession?
    @StateObject private var web: BlogWebModel
    @ObservedObject private var players = EpisodePlayers.shared

    init(post: URL, router: Router, session: ChatSession?) {
        self.router = router
        self.session = session
        // www's address on beta becomes beta's, as in the Blog tab.
        let page = BlogLinks.withAppView(BlogLinks.onBlog(post, start: BlogTab.startURL))
        _web = StateObject(wrappedValue: BlogWebModel(start: page, webBackSwipe: false))
    }

    private var miniPlayer: CGFloat { players.nowPlaying == nil ? 0 : MiniPlayerHost.room }

    var body: some View {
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
            case .failed:
                ContentUnavailableView {
                    Label("Beitrag nicht erreichbar", systemImage: "wifi.slash")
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
        .navigationTitle("Beitrag")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .accessibilityIdentifier("search.post")
        .onAppear {
            web.openDiscussion = { [weak router] article in router?.searchPath.append(.discussion(article)) }
            web.commentsFooter = { [weak router] article, resized in
                guard let router else { return nil }
                return AnyView(ArticleComments(article: article, router: router, resized: resized) { [weak router] article in
                    router?.searchPath.append(.discussion(article))
                })
            }
        }
        // Signed in: the member's WordPress session, so a #one post opens in full.
        .task(id: session?.userID) {
            web.setMember(session.map { session in
                BlogWebModel.Member(userID: session.userID,
                                    token: { try? session.client.session().accessToken },
                                    refresh: { _ = try? await session.client.displayName() })
            })
        }
    }
}
