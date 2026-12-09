import SwiftUI

/// The episode post's discussion, on the episode page between the title and the notes: under the
/// video first a few metadata, then the discussion thread, then the article text (Thorsten,
/// 2026-12-06). The discussion's own parts: "DISKUSSION", "N Antworten" and the replies as
/// DiscussionView's ReplyRow, read from the public thread file, so signed out it reads too.
/// The newest few replies only, so a long thread does not push the notes far down; "Alle
/// N Antworten" and "Mitdiskutieren" open the whole discussion in the Blog tab, where members
/// write. The section pads its own rows (ReplyRow has the page margin).
struct EpisodeDiscussionCard: View {
    let episode: Episode
    let router: Router
    @State private var rootEventID: String?
    @State private var page: GuestAPI.ThreadPage?
    @State private var loaded = false
    /// A reply's picture, full size.
    @State private var fullPicture: FullPicture?

    /// The newest replies shown on the page.
    static let shown = 3
    /// How many of the newest replies this card shows: all of them in the comments sheet.
    var limit = Self.shown
    /// Before the discussion opens in the Blog tab: the sheet closes first.
    var willOpen: () -> Void = {}

    private var replyCount: Int { max(page?.root.replyCount ?? 0, page?.replies.count ?? 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Theme.Space.page)
            if !loaded {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.vertical, Theme.Space.row)
            } else {
                ForEach(page.map { Array($0.replies.suffix(limit)) } ?? [], id: \.eventId) { reply in
                    ReplyRow(name: reply.senderName, date: Date(milliseconds: reply.ts), text: reply.body, html: reply.formattedBody,
                             media: reply.media) { fullPicture = FullPicture(url: $0) }
                }
                if replyCount == 0 {
                    Text("Noch keine Antworten.")
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.ink3)
                        .padding(.horizontal, Theme.Space.page)
                        .padding(.vertical, Theme.Space.row)
                }
                actions
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.top, 4)
            }
        }
        .accessibilityIdentifier("episode.discussion")
        .task(id: episode.link) { await load() }
        .sheet(item: $fullPicture) { picture in
            FullPictureView(url: picture.url)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("DISKUSSION")
                .font(Theme.Font.overline)
                .tracking(0.5)
                .foregroundStyle(Theme.ink3)
                .accessibilityAddTraits(.isHeader)
            if loaded, replyCount > 0 {
                Text(replyCount == 1 ? "1 Antwort" : "\(replyCount) Antworten")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.ink3)
            }
        }
    }

    /// "Alle N Antworten" when more than the shown ones exist; "Mitdiskutieren" always, when
    /// the discussion can be opened.
    @ViewBuilder private var actions: some View {
        if rootEventID != nil || episode.link != nil {
            HStack(spacing: 18) {
                if replyCount > limit {
                    Button("Alle \(replyCount) Antworten", action: open)
                        .accessibilityIdentifier("episode.discussion.all")
                }
                Button(action: open) {
                    Label("Mitdiskutieren", systemImage: "bubble.left.and.bubble.right")
                }
                .accessibilityIdentifier("episode.discussion.open")
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.teal)
            .buttonStyle(.plain)
            .frame(minHeight: 44)
        }
    }

    /// The whole discussion in the Blog tab: the thread if known, else the article (a member's
    /// open makes the thread).
    private func open() {
        willOpen()
        // The video goes on in the mini player under the discussion.
        router.watching = nil
        if let rootEventID {
            router.blogPath = [.thread(rootEventID: rootEventID)]
        } else if let link = episode.link {
            router.blogPath = [.article(link)]
        } else {
            return
        }
        router.tab = .blog
    }

    /// The thread behind the post, read only: it is not made here.
    private func load() async {
        defer { loaded = true }
        let store = DiscussionStore.shared
        guard let link = episode.link, let root = try? await store.rootEventID(for: link, token: nil) else { return }
        rootEventID = root
        page = try? await store.thread(root)
    }
}

/// "Kommentare" under the video (Thorsten, 2026-12-09, after YouTube): one box with the count and
/// the newest reply; a tap opens the whole discussion in a sheet over the page, so the video
/// plays on above it. Writing still happens in the discussion itself ("Mitdiskutieren").
struct EpisodeCommentsTeaser: View {
    let episode: Episode
    let router: Router
    @State private var newest: GuestAPI.Reply?
    @State private var count = 0
    @State private var loaded = false
    @State private var sheet = false

    var body: some View {
        Button { sheet = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Kommentare").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.ink)
                    if count > 0 { Text("\(count)").font(.system(size: 15)).foregroundStyle(Theme.ink3) }
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3)
                }
                if let newest {
                    HStack(alignment: .top, spacing: 8) {
                        InitialsAvatar(name: newest.senderName, size: 24)
                        Text(newest.body)
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.ink2)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                } else if loaded {
                    Text("Noch keine Kommentare. Schreib den ersten.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.ink3)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Size.groupCorner))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.Space.page)
        .accessibilityIdentifier("episode.comments")
        .task(id: episode.link) { await load() }
        .sheet(isPresented: $sheet) {
            NavigationStack {
                ScrollView {
                    EpisodeDiscussionCard(episode: episode, router: router, limit: .max) { sheet = false }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                }
                .background(Theme.background)
                .navigationTitle("Kommentare")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { sheet = false } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Schließen")
                    }
                }
            }
            .presentationDetents([VideoPageSheet.underTheVideo, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: VideoPageSheet.underTheVideo))
            // Solid, not iOS 26's glass: the page beneath showed through at the sides.
            .presentationBackground(Theme.background)
        }
    }

    private func load() async {
        defer { loaded = true }
        let store = DiscussionStore.shared
        guard let link = episode.link, let root = try? await store.rootEventID(for: link, token: nil),
              let page = try? await store.thread(root) else { return }
        count = max(page.root.replyCount, page.replies.count)
        newest = page.replies.last
    }
}

/// The video page's sheets (comments, description): they open right under the video, which
/// plays on above them, as YouTube's (Thorsten, 2026-12-09).
enum VideoPageSheet {
    @MainActor static var underTheVideo: PresentationDetent {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let screen = window?.bounds.size ?? CGSize(width: 393, height: 852)
        let videoBottom = (window?.safeAreaInsets.top ?? 59) + screen.width * 9 / 16
        return .height(max(200, screen.height - videoBottom))
    }
}
