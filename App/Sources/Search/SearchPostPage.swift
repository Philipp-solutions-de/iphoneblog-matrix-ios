import SwiftUI

/// A post a search hit opened, pushed over the hits in a web view of its own (#323): the same
/// app view, links and comments as the Blog tab (BlogWebHost, ios#397), but back, or the back
/// swipe, returns to the search instead of the page the Blog tab showed before. The Blog tab's
/// page stays as it was.
struct SearchPostPage: View {
    @ObservedObject var router: Router
    /// Nil while signed out.
    let session: ChatSession?
    @StateObject private var web: BlogWebModel
    /// As in BlogTab: the comments under the post do not inherit it.
    @Environment(\.openURL) private var openURL

    init(post: URL, router: Router, session: ChatSession?) {
        self.router = router
        self.session = session
        _web = StateObject(wrappedValue: BlogWebModel.searchPost(post))
    }

    var body: some View {
        BlogWebHost(web: web, unreachable: "Beitrag nicht erreichbar")
            .navigationTitle("Beitrag")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("search.post")
            // The system share sheet with the page's public address (iphoneblog#219); on iPad it
            // stands at the button. No address yet, no button.
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if let share = web.share {
                        BlogShareButton(share: share, id: "search.post.share")
                    }
                }
            }
            .onAppear {
                web.openDiscussion = { [weak router] article in router?.places.searchPath.append(.discussion(article)) }
                web.commentsFooter = { [weak router] article, resized in
                    guard let router else { return nil }
                    return AnyView(ArticleComments(article: article, router: router, resized: resized) { [weak router] article in
                        router?.places.searchPath.append(.discussion(article))
                    }
                    .environment(\.openURL, openURL))
                }
            }
            .blogMember(session, web: web)
    }
}
