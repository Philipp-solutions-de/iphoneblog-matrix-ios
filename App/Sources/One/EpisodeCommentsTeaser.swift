import SwiftUI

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
        // After the sheet closes, with what was written in it.
        .onChange(of: sheet) { if !sheet { Task { await load() } } }
        .sheet(isPresented: $sheet) {
            EpisodeCommentsSheet(episode: episode, router: router) { sheet = false }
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
        let replies = store.replies(page, root: root)
        count = max(page.root.replyCount, replies.count)
        newest = replies.last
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
