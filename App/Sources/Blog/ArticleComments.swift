import SwiftUI
import UIKit
import WebKit

/// An article's comments at the end of its web page in the Blog tab (#319, Thorsten 2026-12-10:
/// "web page + comments"). The headline opens the article's page as before; the page's own
/// "Kommentare lesen" link gives way to the replies, read-only for everyone, and
/// "Mitdiskutieren", which opens the discussion screen with the composer.
struct ArticleComments: View {
    let article: URL
    @ObservedObject var router: Router
    /// The footer's height changed (loading → replies); the web model places it again.
    var resized: (CGFloat) -> Void = { _ in }
    /// Opens the article's discussion; nil: in the Blog tab. A post opened from the search
    /// pushes it over the search instead (#323).
    var discussion: ((URL) -> Void)?

    enum LoadState: Equatable { case loading, ready, empty, failed }

    @State private var page: GuestAPI.ThreadPage?
    /// The file's replies without those deleted on this phone (DiscussionStore, ios#476).
    @State private var replies: [GuestAPI.Reply] = []
    @State private var count = 0
    @State private var state: LoadState = .loading

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider().overlay(Theme.line)
            HStack(spacing: 6) {
                Text("KOMMENTARE")
                    .font(Theme.Font.overline)
                    .tracking(0.5)
                    .foregroundStyle(Theme.ink3)
                if count > 0 {
                    Text("\(count)")
                        .font(Theme.Font.overline)
                        .foregroundStyle(Theme.ink3)
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, 18)
            .padding(.bottom, 4)
            content
            Button(action: openDiscussion) {
                Text("Mitdiskutieren").frame(maxWidth: .infinity, minHeight: Theme.Size.smallButtonHeight)
            }
            .buttonStyle(FilledButton(fill: Theme.coralButton))
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, 12)
            .padding(.bottom, 20)
            .accessibilityIdentifier("article.comments.join")
        }
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { resized($0) })
        .background(Theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("article.comments")
        .task(id: article) { await load() }
        // Back from the discussion, or a comment deleted there: the footer stayed on the page
        // under it and still showed the deleted comment (ios#476).
        .onReceive(NotificationCenter.default.publisher(for: DiscussionStore.changed)) { _ in
            Task { await load() }
        }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Space.row)
        case .ready:
            ForEach(replies, id: \.eventId) { reply in
                // A picture opens the discussion, where it opens full size: the footer lives in
                // the web view, which cannot present the picture sheet.
                ReplyRow(name: reply.senderName, date: Date(milliseconds: reply.ts), text: reply.body, html: reply.formattedBody,
                         media: reply.media) { _ in openDiscussion() }
            }
        case .empty:
            note("Noch keine Kommentare.")
        case .failed:
            note("Die Kommentare lassen sich gerade nicht laden.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.Font.body)
            .foregroundStyle(Theme.ink3)
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, Theme.Space.row)
    }

    private func openDiscussion() {
        if let discussion { discussion(article) } else { router.places.blogPath.append(.article(article)) }
    }

    /// The existing thread only: a reader who scrolls to the end makes no thread; a tap on
    /// "Mitdiskutieren" does, as the discussion screen does for members.
    private func load() async {
        let store = DiscussionStore.shared
        do {
            guard let root = try await store.rootEventID(for: article, token: nil) else {
                state = .empty
                return
            }
            let page = try await store.thread(root)
            self.page = page
            replies = store.replies(page, root: root)
            count = max(0, page.root.replyCount - store.hiddenCount(page))
            state = replies.isEmpty ? .empty : .ready
        } catch {
            state = page == nil ? .failed : .ready
        }
    }
}

/// Where the comments footer goes and on which page. Pure, so it is tested without a web view.
enum ArticleFooter {
    /// The article a page shows, when the page is a single article: one of its discussion links
    /// (`[data-app-discussion]`, the theme's "Kommentare lesen") names the page's own address.
    /// Lists name other articles, so they get no footer. Returns the article and that link's index.
    static func article(onPage page: URL, discussionLinks: [String], blogHost: String?) -> (url: URL, index: Int)? {
        let key = DiscussionStore.key(for: page)
        guard key != "/" else { return nil }
        for (index, href) in discussionLinks.enumerated() {
            guard let url = URL(string: href),
                  case .discussion(let article) = BlogLinks.classify(url, blogHost: blogHost),
                  DiscussionStore.key(for: article) == key else { continue }
            return (article, index)
        }
        return nil
    }

    /// The footer right under the page's content, the page's width.
    static func frame(contentHeight: CGFloat, width: CGFloat, footerHeight: CGFloat) -> CGRect {
        CGRect(x: 0, y: max(0, contentHeight), width: width, height: max(0, footerHeight))
    }

    /// The hrefs of the page's discussion links, in page order.
    static let findLinks = "return Array.from(document.querySelectorAll('a[data-app-discussion]')).map(a => a.getAttribute('href') || '');"

    /// Hides the article's own "Kommentare lesen" (its paragraph), so the comments do not show twice.
    static let hideLink = """
    const a = document.querySelectorAll('a[data-app-discussion]')[index];
    if (a) { (a.closest('.post__discussion') || a).style.display = 'none'; }
    """
}
