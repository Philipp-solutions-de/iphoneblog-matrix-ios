import SwiftUI

/// An article's comments (previews 2a and 2b): "KOMMENTARE", the article's title, its teaser
/// while there are few comments, "n Kommentare", then the thread. #one members read and write in the
/// conversation views; everyone else reads (CommentsList), with a panel that says who can write.
/// One word for it everywhere, "Kommentare" (Thorsten, 18.12., ios#396); the type keeps its name.
struct DiscussionView: View {
    let route: Router.DiscussionRoute
    /// Nil while signed out.
    let session: ChatSession?
    @ObservedObject var router: Router
    @EnvironmentObject private var model: AppModel

    @State private var rootEventID: String?
    @State private var comments: DiscussionStore.Comments?
    @State private var state: LoadState = .loading
    /// A reply's picture, full size.
    @State private var fullPicture: FullPicture?
    /// Someone writes in the composer: the teaser leaves the comments its room.
    @State private var writing = false

    /// `signInToStart`: an article without a thread, and a reader without an account to have
    /// one made (the server makes threads only for signed-in calls). Signed out, the discussion
    /// is read-only: the Blog files are public (Thorsten, 2026-11-30, evening).
    enum LoadState { case loading, ready, signInToStart, unavailable }

    /// The router's copy of #one membership: this view observes the router, not the session, so
    /// a discussion opened before membership is known (a cold launch, a link right after sign-in)
    /// turns into the members' live thread once it is, instead of keeping the guests' list of
    /// the bot's file (no new replies, no count).
    private var isMember: Bool { session != nil && router.isMember }

    private var page: GuestAPI.ThreadPage? { comments?.page }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.line)
            content
        }
        .background(Theme.background)
        // The system back button ("‹ Blog", from the blog's title): a custom one would switch
        // off the swipe from the left edge back to the blog.
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
        .task(id: route) { await load() }
        // The comments under the article read the thread again (ios#476).
        .onDisappear { DiscussionStore.shared.discussionClosed() }
        .sheet(item: $fullPicture) { picture in
            FullPictureView(url: picture.url)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The article's video: an episode's opens its video page, like a video anywhere in the
            // app (docs/players.md); another plays right in the card (2026-11-20). A tap anywhere
            // else in the card, the title, opens the article.
            if let video = page?.root.video {
                let episode = EpisodesModel.current?.episode(page: page?.root.link.flatMap(URL.init(string:)), media: nil)
                CardVideoView(video: video, fallbackPoster: page?.root.imageUrl.flatMap(URL.init(string:)), title: page?.root.title,
                              open: episode.map { episode in { router.openEpisode(episode) } })
                    .padding(.bottom, 8)
            }
            Text("KOMMENTARE")
                .font(Theme.Font.overline)
                .tracking(0.5)
                .foregroundStyle(Theme.ink3)
                .accessibilityIdentifier("discussion.header")
            // No thread file yet (a new thread, or none): no empty title line.
            if page != nil || state == .loading {
                Button(action: openArticle) {
                    headlineTint(Text(page?.root.title ?? " ")
                        .font(.system(size: 22))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .redacted(reason: page == nil ? .placeholder : []))
                }
                .buttonStyle(.plain)
                .disabled(page?.root.link == nil)
                .accessibilityIdentifier("discussion.title")
            }
            // What the article is about, while the page under it is nearly empty (hub#267).
            if let teaser = DiscussionTeaser.text(page?.root.teaser, comments: comments?.count ?? 0, writing: writing) {
                DiscussionTeaser(text: teaser, open: openArticle)
                    .disabled(page?.root.link == nil)
            }
            // Members see the live count under the thread's first message; the file's count
            // lags behind the chat by up to a minute.
            if let comments, comments.page != nil, session == nil {
                Text(comments.count == 1 ? "1 Kommentar" : "\(comments.count) Kommentare")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.ink3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.page)
        .padding(.top, 4)
        .padding(.bottom, DiscussionTeaser.gapBelow)
    }

    /// Red for a #one article (ios#486), by the account's episode list; teal without one (signed out).
    @ViewBuilder
    private func headlineTint(_ title: some View) -> some View {
        if let episodes = session?.episodes ?? EpisodesModel.current {
            title.modifier(ArticleHeadlineTint(page: page?.root.link.flatMap(URL.init(string:)), episodes: episodes))
        } else {
            title.foregroundStyle(Theme.articleHeadline(isOne: false))
        }
    }

    /// The card's article in the Blog tab's web view, which is under this page.
    private func openArticle() {
        guard let link = page?.root.link, let url = URL(string: link) else { return }
        model.blogWeb.open(url)
        // From a card of "Aufholen" it would open under the stack (hub#242).
        router.closeCatchUp()
        router.tab = .blog
        router.places.blogPath = []
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch state {
        case .loading:
            ProgressView().frame(maxHeight: .infinity)
        case .signInToStart:
            if session == nil {
                ContentUnavailableView {
                    Label("Noch keine Kommentare", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text("Anmelden, um zu kommentieren.")
                } actions: {
                    Button("Anmelden") { router.showSignIn = true }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.coralButton)
                }
            } else {
                ContentUnavailableView("Noch keine Kommentare", systemImage: "bubble.left.and.bubble.right")
            }
        case .unavailable:
            ContentUnavailableView {
                Label("Nicht erreichbar", systemImage: "wifi.slash")
            } description: {
                Text("Die Kommentare lassen sich gerade nicht laden.")
            } actions: {
                Button("Nochmal versuchen") { Task { await load() } }
                    .tint(Theme.teal)
            }
        case .ready:
            if isMember, let session, let roomID = session.blogRoomID, let rootEventID {
                // Members: the conversation views, with the composer that answers in the thread.
                ChatScreens.current.discussionScreen(roomID: roomID, rootEventID: rootEventID, host: session,
                                                     startPostInHeader: true) { writing = $0 }
            } else {
                CommentsList(replies: comments?.replies ?? [], signedIn: session != nil, router: router,
                             article: route.articleURL ?? page?.root.link.flatMap(URL.init(string:))) {
                    fullPicture = FullPicture(url: $0)
                }
            }
        }
    }

    // MARK: Loading

    private func load() async {
        state = .loading
        let store = DiscussionStore.shared
        switch route {
        case .article(let url):
            do {
                // Only a member's tap makes a thread; everyone else reads the existing ones.
                let token = isMember ? session.flatMap { try? $0.client.session().accessToken } : nil
                comments = try await store.comments(for: url, token: token)
                rootEventID = comments?.root
                // So its timeline counts as on screen and sends its receipts (Router.isOnScreen).
                if let rootEventID { router.articleRoots[url] = rootEventID }
            } catch {
                // Not "no discussion", which would be wrong and final: try again.
                state = .unavailable
                return
            }
        case .thread(let id):
            rootEventID = id
            comments = await store.comments(root: id)
        }
        // An article's discussion opened, from the list, a push, a mention or a link: the
        // article counts as read (ios#414).
        if let rootEventID { session?.articleReads.read(eventID: rootEventID) }
        guard let rootEventID else {
            state = .signInToStart
            return
        }
        // A thread made a moment ago has no file yet; the bot writes it within a minute.
        state = .ready
        var waited = 0
        while comments?.page == nil, waited < 6, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(10))
            waited += 1
            comments = await store.comments(root: rootEventID)
        }
    }
}

/// The article's first words under its title, from the thread file the page reads anyway (the bot
/// cuts them to 200 characters). A tap opens the article, as on the title. It grows with the
/// reader's text size, up to five lines, so that the comments and the composer keep their room.
struct DiscussionTeaser: View {
    let text: String
    let open: () -> Void
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 16

    /// The header's room below its last line.
    static let gapBelow: CGFloat = 14
    /// With more comments than this they fill the page themselves.
    static let fewComments = 3

    /// The teaser to show, nil for none.
    static func text(_ teaser: String?, comments: Int, writing: Bool) -> String? {
        guard !writing, comments <= fewComments,
              let text = teaser?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    var body: some View {
        Button(action: open) {
            Text(text)
                .font(.system(size: size))
                .foregroundStyle(Theme.ink2)
                .multilineTextAlignment(.leading)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A thumb lands here to scroll: the drag moves the comments, which the fixed header does not.
        // From edge to edge and down to the list, so no dead strip is left between the two.
        .overlay {
            ListScrollArea(tap: open).accessibilityHidden(true)
                .padding(.horizontal, -Theme.Space.page)
                .padding(.bottom, -Self.gapBelow)
        }
        .accessibilityHint("Öffnet den Artikel")
        .accessibilityIdentifier("discussion.teaser")
    }
}

/// A reply's picture for readers: the server's thumbnail at its own proportions, at most the
/// chat's media width; a tap opens the full picture.
struct ReplyPicture: View {
    let media: GuestAPI.Media
    let label: String
    let action: () -> Void
    @Environment(\.displayScale) private var displayScale

    /// The copy that is sharp where it is drawn (#474): the thumbnail (320 px) only when it has at
    /// least the drawn width in pixels, else the full copy (the bot's 800 px). Before, the thumbnail
    /// was always shown, drawn up to 280 pt wide: blurry on every 2x and 3x screen.
    static func source(_ media: GuestAPI.Media, width: CGFloat, scale: CGFloat) -> URL {
        guard let thumbnail = media.thumbnailUrl, let thumbnailW = media.thumbnailW else { return media.url }
        let need = width * max(scale, 1)
        let full = CGFloat(media.w ?? .max)
        return CGFloat(thumbnailW) >= min(need, full) * 0.9 ? thumbnail : media.url
    }

    private var ratio: CGFloat {
        let w = media.thumbnailW ?? media.w ?? 4, h = media.thumbnailH ?? media.h ?? 3
        return CGFloat(max(w, 1)) / CGFloat(max(h, 1))
    }

    var body: some View {
        Button(action: action) {
            // Not AsyncImage: the picture needs the account's token.
            // Over a shape of the picture's ratio, so a picture of another ratio cannot widen
            // the row (EpisodePoster).
            Theme.surface
                .aspectRatio(ratio, contentMode: .fit)
                .overlay { BlogImage(url: Self.source(media, width: Theme.Chat.mediaWidth, scale: displayScale)) { $0.resizable().scaledToFill() } }
            .frame(maxWidth: Theme.Chat.mediaWidth, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Size.corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        .accessibilityLabel(label)
    }
}

/// The comments as everyone reads them, oldest first, and under them who may write: one view
/// for the comments screen and a video's comments sheet (ios#396).
struct CommentsList: View {
    let replies: [GuestAPI.Reply]
    let signedIn: Bool
    @ObservedObject var router: Router
    /// The comments' article, named in a report by mail (ios#490).
    var article: URL? = nil
    /// Opens a picture full size.
    var open: (URL) -> Void = { _ in }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(replies, id: \.eventId) { reply in
                    CommentRow(reply: reply, open: open, router: router, article: article)
                }
                if replies.isEmpty {
                    Text("Noch keine Kommentare.")
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.ink3)
                        .padding(.horizontal, Theme.Space.page)
                        .padding(.vertical, Theme.Space.row)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 180)
        }
        .overlay(alignment: .bottom) {
            // Read-only for everyone but #one members: signed out, a way to sign in; signed in,
            // who may comment.
            Group {
                if signedIn {
                    Text("Kommentieren können #one-Mitglieder.")
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.ink3)
                        .frame(maxWidth: .infinity, minHeight: 40)
                } else {
                    ReaderPanel(router: router)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }
}

/// One comment: round initials, name, time, text or picture (preview 2b); one erased with its
/// account reads "Account wurde gelöscht". Every list of comments draws this row (ios#396).
struct CommentRow: View {
    let reply: GuestAPI.Reply
    /// Opens the full picture.
    var open: (URL) -> Void = { _ in }
    /// "Melden" in the long-press menu (ios#490); nil: no menu.
    var router: Router? = nil
    /// The comment's article, named in a report by mail.
    var article: URL? = nil

    var body: some View {
        if reply.deleted {
            DeletedReplyRow(date: Date(milliseconds: reply.ts))
        } else {
            row(name: reply.senderName, date: Date(milliseconds: reply.ts), text: reply.body, html: reply.formattedBody,
                media: reply.media)
        }
    }

    private func row(name: String, date: Date, text: String, html: String?, media: GuestAPI.Media?) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.rowGap) {
            InitialsAvatar(name: name, size: Theme.Size.avatar)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name).font(Theme.Font.name).foregroundStyle(Theme.ink)
                    Text(CommentRow.format(date)).font(Theme.Font.time).foregroundStyle(Theme.ink3)
                }
                if let media {
                    ReplyPicture(media: media, label: text) { open(media.url) }
                } else {
                    Text(ReplyText.attributed(body: text, formattedBody: html)).font(Theme.Font.body).foregroundStyle(Theme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, Theme.Space.row)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("comment")
        .modifier(CommentReportMenu(eventID: reply.eventId, article: article, router: router))
    }

    /// "10:42", "Gestern, 11:48", "Mo., 09:12" or "12.11., 09:12".
    static func format(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        let time = date.formatted(.dateTime.hour().minute())
        if calendar.isDateInToday(date) { return time }
        if calendar.isDateInYesterday(date) { return "Gestern, \(time)" }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 7 {
            return date.formatted(.dateTime.weekday(.abbreviated)) + ", " + time
        }
        return date.formatted(.dateTime.day().month(.twoDigits)) + ", " + time
    }
}

/// A reply the bot erased with its account: a quiet "Account wurde gelöscht" in its place,
/// from "Gelöschtes Konto" (DeletedAccounts).
struct DeletedReplyRow: View {
    let date: Date

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.rowGap) {
            InitialsAvatar(name: DeletedAccounts.anonName, size: Theme.Size.avatar)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(DeletedAccounts.anonName).font(Theme.Font.name).foregroundStyle(Theme.ink3)
                    Text(CommentRow.format(date)).font(Theme.Font.time).foregroundStyle(Theme.ink3)
                }
                Label(DeletedAccounts.placeholder, systemImage: "person.crop.circle.badge.xmark")
                    .font(Theme.Font.body.italic())
                    .foregroundStyle(Theme.ink3)
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, Theme.Space.row)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("discussion.reply.deleted")
    }
}

/// Under a read-only discussion, signed out: "Anmelden".
struct ReaderPanel: View {
    @ObservedObject var router: Router

    /// Signed out: the one way in. No #one pitch (Thorsten, 2026-11-16).
    var body: some View {
        Button { router.showSignIn = true } label: {
            Text("Anmelden").frame(maxWidth: .infinity, minHeight: Theme.Size.smallButtonHeight)
        }
        .buttonStyle(FilledButton(fill: Theme.coralButton))
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Size.panelCorner))
        .overlay(RoundedRectangle(cornerRadius: Theme.Size.panelCorner).stroke(Theme.line))
    }
}

/// White text on a filled, rounded button.
struct FilledButton: ButtonStyle {
    let fill: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .background(fill.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Coloured text in a coloured outline.
struct OutlineButton: ButtonStyle {
    let stroke: Color
    let text: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(text)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(stroke, lineWidth: 1.5))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A picture from the Blog files, loaded with the account's token (DiscussionStore.image).
struct BlogImage<Content: View>: View {
    let url: URL
    @ViewBuilder let content: (Image) -> Content
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                content(Image(uiImage: image))
            } else {
                Theme.surface
            }
        }
        .task(id: url) { image = await DiscussionStore.shared.image(url) }
    }
}

struct FullPicture: Identifiable {
    let url: URL
    var id: URL { url }
}

/// A reply's picture, full size; the in-app browser cannot send the token.
struct FullPictureView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BlogImage(url: url) { $0.resizable().scaledToFit() }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { dismiss() }
                    }
                }
                .toolbarBackground(.visible, for: .navigationBar)
        }
        .accessibilityIdentifier("discussion.fullPicture")
    }
}

/// The headline's tint (ios#486): red for a #one article. It watches the account's episode list,
/// so the headline turns red when the list arrives, and starts that list's load if the page opened
/// before #one did (the same model, no second load while one runs).
private struct ArticleHeadlineTint: ViewModifier {
    let page: URL?
    @ObservedObject var episodes: EpisodesModel

    func body(content: Content) -> some View {
        content
            .foregroundStyle(Theme.articleHeadline(isOne: episodes.isOneArticle(page)))
            .task { await episodes.loadUnlessUnderWay() }
    }
}
