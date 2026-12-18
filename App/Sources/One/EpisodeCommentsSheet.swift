import MatrixRustSDK
import SwiftUI

/// The video page's comments, after YouTube's (Thorsten, 2026-12-09, with its screen): a header
/// "Kommentare" with the count and a close button, the comments newest first (no "Top", no
/// likes), each with its initials, name, age and text ("mehr" for a long one), and a field
/// "Kommentar…" at the foot. The comments are the episode post's discussion thread, read from
/// its public file; a member's comment is sent into that thread in the Blog room.
struct EpisodeCommentsSheet: View {
    let episode: Episode
    let router: Router
    let close: () -> Void
    @EnvironmentObject private var model: AppModel
    @State private var rootEventID: String?
    /// Oldest first, as the thread file has them; shown the other way round.
    @State private var replies: [GuestAPI.Reply] = []
    @State private var count = 0
    @State private var loaded = false
    @State private var draft = ""
    @State private var sending = false
    @State private var failed = false
    @State private var fullPicture: FullPicture?
    @FocusState private var writing: Bool

    private var session: ChatSession? {
        if case .signedIn(let session) = model.state { return session }
        return nil
    }

    /// #one members get the chat's own thread view, as under every post: reactions, replies to
    /// a reply, pictures, editing (Thorsten, 2026-12-09). Everyone else reads the list below.
    private var memberThread: (roomID: String, root: String, session: ChatSession)? {
        guard let session, router.isMember, let roomID = session.blogRoomID, let rootEventID else { return nil }
        return (roomID, rootEventID, session)
    }

    var body: some View {
        if let thread = memberThread {
            VStack(spacing: 0) {
                header
                Divider()
                ChatScreens.current.discussionScreen(roomID: thread.roomID, rootEventID: thread.root,
                                                     host: thread.session, startPostInHeader: true)
            }
            .background(Theme.background)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("episode.comments.sheet")
        } else {
            readerList
        }
    }

    private var readerList: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !loaded {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
                    } else if replies.isEmpty {
                        Text("Noch keine Kommentare. Schreib den ersten.")
                            .font(Theme.Font.body)
                            .foregroundStyle(Theme.ink3)
                            .padding(Theme.Space.page)
                    }
                    ForEach(replies.reversed(), id: \.eventId) { reply in
                        CommentRow(reply: reply) { fullPicture = FullPicture(url: $0) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            Divider()
            composer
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
            if count > 0 {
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

    /// Members write here; signed out, the field asks to sign in; signed in without #one, it
    /// says who may comment.
    @ViewBuilder private var composer: some View {
        Group {
            if let session, router.isMember {
                HStack(spacing: 10) {
                    InitialsAvatar(name: session.displayName ?? "Ich", size: 30)
                    TextField("Kommentar…", text: $draft, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($writing)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .accessibilityIdentifier("episode.comments.field")
                    if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button { Task { await send(session) } } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(Theme.teal)
                        }
                        .buttonStyle(.plain)
                        .disabled(sending)
                        .accessibilityLabel("Senden")
                        .accessibilityIdentifier("episode.comments.send")
                    }
                }
            } else if session == nil {
                Button { router.showSignIn = true } label: {
                    Text("Anmelden, um zu kommentieren")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.teal)
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain)
            } else {
                Text("Kommentieren können #one-Mitglieder.")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.ink3)
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, 10)
        .alert("Nicht gesendet", isPresented: $failed) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Der Kommentar ließ sich nicht senden. Versuch es gleich noch einmal.")
        }
    }

    private func load() async {
        defer { loaded = true }
        let store = DiscussionStore.shared
        // A member's call makes the thread if the article has none yet, so it can be written in.
        let token = router.isMember ? (try? session?.client.session().accessToken) : nil
        guard let link = episode.link, let root = try? await store.rootEventID(for: link, token: token ?? nil) else { return }
        rootEventID = root
        if let page = try? await store.thread(root) {
            replies = store.replies(page, root: root)
            count = max(page.root.replyCount ?? 0, replies.count)
        } else {
            replies = store.pending(root)
            count = replies.count
        }
    }

    /// Into the discussion thread in the Blog room, as a thread reply; shown at once at the top,
    /// before the thread file has it.
    private func send(_ session: ChatSession) async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true
        defer { sending = false }
        do {
            let token = try? session.client.session().accessToken
            var root = rootEventID
            if root == nil, let link = episode.link {
                // A member's first comment makes the thread (article-thread, idempotent).
                root = try await DiscussionStore.shared.rootEventID(for: link, token: token)
            }
            guard let root, let roomID = session.blogRoomID, let room = try session.client.getRoom(roomId: roomID) else {
                failed = true
                return
            }
            let latest = replies.last(where: { !$0.eventId.hasPrefix("local-") })?.eventId ?? root
            // Shown at once, before the server confirms; gone again if sending fails.
            let mine = GuestAPI.Reply(eventId: "local-\(UUID().uuidString)", ts: Int64(Date().timeIntervalSince1970 * 1000),
                                      senderName: session.displayName ?? "Ich", body: text, msgtype: "m.text",
                                      formattedBody: nil, media: nil)
            DiscussionStore.shared.remember(mine, in: root)
            rootEventID = root
            replies.append(mine)
            count += 1
            draft = ""
            writing = false
            let content: [String: Any] = [
                "msgtype": "m.text",
                "body": text,
                "m.relates_to": [
                    "rel_type": "m.thread",
                    "event_id": root,
                    "is_falling_back": true,
                    "m.in_reply_to": ["event_id": latest]
                ]
            ]
            let json = String(decoding: try JSONSerialization.data(withJSONObject: content), as: UTF8.self)
            do {
                _ = try await room.sendRaw(eventType: "m.room.message", content: json, requestConfigOverride: nil)
            } catch {
                DiscussionStore.shared.forget(mine.eventId, in: root)
                replies.removeAll { $0.eventId == mine.eventId }
                count -= 1
                draft = text
                throw error
            }
        } catch {
            failed = true
        }
    }
}

/// One comment: initials, "Name · vor 5 Tagen", the text (four lines, then "mehr"), or its picture.
private struct CommentRow: View {
    let reply: GuestAPI.Reply
    let open: (URL) -> Void
    @State private var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            InitialsAvatar(name: reply.senderName, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(reply.senderName) · \(Self.age(Date(milliseconds: reply.ts)))")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink3)
                if let media = reply.media {
                    ReplyPicture(media: media, label: reply.body) { open(media.url) }
                } else {
                    Text(ReplyText.attributed(body: reply.body, formattedBody: reply.formattedBody))
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.ink)
                        .tint(Theme.teal)
                        .lineLimit(expanded ? nil : 4)
                        .fixedSize(horizontal: false, vertical: true)
                    if !expanded, reply.body.count > 180 {
                        Button("mehr") { expanded = true }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.ink3)
                            .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("episode.comment")
    }

    /// "vor 5 Min.", "vor 3 Std.", "vor 5 Tagen".
    static func age(_ date: Date) -> String {
        date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(Locale(identifier: "de_DE")))
    }
}
