import SwiftUI

/// The video page's comments, after YouTube's (Thorsten, 2026-12-09, with its screen): a header
/// "Kommentare" with the count and a close button, then the episode post's thread. #one members
/// get the chat's own thread view, as under every post; everyone else reads the same list as the
/// comments screen (CommentsList). No field of its own: members write in the thread's composer
/// (ios#396, Thorsten 2026-12-15: keep the sheet, drop its composer, one word and one view).
struct EpisodeCommentsSheet: View {
    let episode: Episode
    let router: Router
    /// Whether a comment is being written: the next video waits for it (hub#187).
    @Binding var writing: Bool
    let close: () -> Void
    @EnvironmentObject private var model: AppModel
    @State private var comments: DiscussionStore.Comments?
    @State private var fullPicture: FullPicture?

    private var session: ChatSession? {
        if case .signedIn(let session) = model.state { return session }
        return nil
    }

    /// #one members get the chat's own thread view, as under every post: reactions, replies to
    /// a reply, pictures, editing (Thorsten, 2026-12-09). Everyone else reads the list.
    private var memberThread: (roomID: String, root: String, session: ChatSession)? {
        guard let session, router.isMember, let roomID = session.blogRoomID, let root = comments?.root, !root.isEmpty else { return nil }
        return (roomID, root, session)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let thread = memberThread {
                ChatScreens.current.discussionScreen(roomID: thread.roomID, rootEventID: thread.root,
                                                     host: thread.session, startPostInHeader: true) { writing = $0 }
            } else if comments == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                CommentsList(replies: comments?.replies ?? [], signedIn: session != nil, router: router,
                             article: episode.link) {
                    fullPicture = FullPicture(url: $0)
                }
            }
        }
        .background(Theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("episode.comments.sheet")
        .task(id: episode.link) { await load() }
        .sheet(item: $fullPicture) { FullPictureView(url: $0.url) }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Kommentare")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            if let count = comments?.count, count > 0 {
                Text("\(count)")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.ink3)
            }
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Schließen")
        }
        .padding(.leading, Theme.Space.page)
        .padding(.trailing, 8)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    /// A member's call makes the thread if the article has none yet, so it can be written in.
    private func load() async {
        let token = router.isMember ? (try? session?.client.session().accessToken) : nil
        guard let link = episode.link else { return }
        // No thread, or the lookup failed: an empty list rather than a spinner for good.
        comments = (try? await DiscussionStore.shared.comments(for: link, token: token ?? nil))
            ?? DiscussionStore.Comments(root: "", page: nil, replies: [], count: 0)
    }
}
