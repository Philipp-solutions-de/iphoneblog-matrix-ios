import SwiftUI

/// The episode post's discussion as the thread card, on the episode page between the title and the
/// notes (Thorsten, 2026-12-06; design A2's compact card, as under an article in the blog): the
/// thread mark and "Diskussion", the newest reply, the repliers, "N Antworten", when. No reply yet:
/// a dashed card that invites ("Mitdiskutieren"). A tap opens the discussion in the Blog tab.
struct EpisodeDiscussionCard: View {
    let episode: Episode
    let router: Router
    @State private var summary: Summary?
    @State private var loaded = false

    struct Summary: Equatable {
        let rootEventID: String
        let replies: Int
        let latest: String?
        let names: [String]
        let lastReply: Date?
    }

    var body: some View {
        Group {
            if let summary, summary.replies > 0 {
                Button { open(summary.rootEventID) } label: { card(summary) }
                    .buttonStyle(.plain)
            } else if loaded {
                Button { open(summary?.rootEventID) } label: { invite }
                    .buttonStyle(.plain)
            }
        }
        .accessibilityIdentifier("episode.discussion")
        .task(id: episode.link) { await load() }
    }

    private func card(_ summary: Summary) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.teal)
                Text("Diskussion").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.ink)
            }
            if let latest = summary.latest {
                Text(latest).font(.system(size: 14)).foregroundStyle(Theme.ink2).lineLimit(2)
            }
            HStack(spacing: 8) {
                HStack(spacing: -6) {
                    ForEach(Array(summary.names.prefix(3).enumerated()), id: \.offset) { _, name in
                        Text(String(name.prefix(1)).uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(Theme.teal.opacity(0.75), in: Circle())
                            .overlay(Circle().stroke(Theme.surface, lineWidth: 1.5))
                    }
                }
                Text(summary.replies == 1 ? "1 Antwort" : "\(summary.replies) Antworten")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.teal)
                if let last = summary.lastReply {
                    Text(last, format: .relative(presentation: .named)).font(.system(size: 13)).foregroundStyle(Theme.ink3).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink3)
            }
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Diskussion, \(summary.replies == 1 ? "1 Antwort" : "\(summary.replies) Antworten")")
    }

    private var invite: some View {
        HStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.teal)
            Text("Diskussion").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.ink)
            Text("Mitdiskutieren").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.teal)
            Spacer(minLength: 0)
            Text("noch keine Antworten").font(.system(size: 13)).foregroundStyle(Theme.ink3)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink3)
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 13)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Diskussion, noch keine Antworten, mitdiskutieren")
    }

    /// The discussion in the Blog tab: the thread if known, else the article (a member's open
    /// makes the thread).
    private func open(_ root: String?) {
        if let root {
            router.blogPath = [.thread(rootEventID: root)]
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
        guard let link = episode.link, let root = try? await store.rootEventID(for: link, token: nil),
              let page = try? await store.thread(root) else { return }
        let latest = page.replies.last.map { "\($0.senderName): \(Self.plain($0.body))" }
        summary = Summary(rootEventID: root,
                          replies: max(page.root.replyCount, page.replies.count),
                          latest: latest,
                          names: (page.root.lastRepliers ?? []).map(\.name),
                          lastReply: page.root.latestReplyTs.map { Date(timeIntervalSince1970: Double($0) / 1000) })
    }

    /// A reply's body as one plain line.
    private static func plain(_ body: String) -> String {
        body.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }
}
