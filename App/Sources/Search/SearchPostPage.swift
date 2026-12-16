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
            .onAppear {
                web.openDiscussion = { [weak router] article in router?.places.searchPath.append(.discussion(article)) }
                web.commentsFooter = { [weak router] article, resized in
                    guard let router else { return nil }
                    return AnyView(ArticleComments(article: article, router: router, resized: resized) { [weak router] article in
                        router?.places.searchPath.append(.discussion(article))
                    })
                }
            }
            .blogMember(session, web: web)
    }
}
