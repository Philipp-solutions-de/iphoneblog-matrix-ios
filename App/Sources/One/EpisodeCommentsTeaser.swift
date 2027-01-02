import SwiftUI

/// "Kommentare" under the video (Thorsten, 2026-12-09, after YouTube): one box with the count and
/// the newest reply; a tap opens the whole discussion in a sheet over the page, so the video
/// plays on above it. Members write in the sheet's thread; it has no field of its own (ios#396).
struct EpisodeCommentsTeaser: View {
    let episode: Episode
    let router: Router
    /// Whether the discussion's sheet is open; the page's, whose player asks (hub#170).
    @Binding var sheet: Bool
    /// Whether a comment is being written in the sheet; the page's too (hub#187).
    @Binding var writing: Bool
    /// The video in full screen, over the open sheet.
    let fullScreen: FullScreenVideo
    @State private var newest: GuestAPI.Reply?
    @State private var count = 0
    @State private var loaded = false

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
        // The newest comment shown here is reported like any other (ios#490).
        .modifier(CommentReportMenu(eventID: newest?.eventId ?? "", article: episode.link,
                                    router: newest == nil ? nil : router))
        .padding(.horizontal, Theme.Space.page)
        .accessibilityIdentifier("episode.comments")
        .task(id: episode.link) { await load() }
        // After the sheet closes, with what was written in it.
        .onChange(of: sheet) {
            guard !sheet else { return }
            writing = false
            Task { await load() }
        }
        .sheet(isPresented: $sheet) {
            EpisodeCommentsSheet(episode: episode, router: router, writing: $writing) { sheet = false }
                .underTheVideo()
                .modifier(fullScreen)
        }
    }

    private func load() async {
        defer { loaded = true }
        guard let link = episode.link, let comments = try? await DiscussionStore.shared.comments(for: link, token: nil),
              comments.page != nil else { return }
        count = comments.count
        newest = comments.replies.last { !$0.deleted }
    }
}

/// The video page's sheets (comments, description): they open right under the video, which
/// plays on above them, as YouTube's (Thorsten, 2026-12-09).
///
/// The sheet's top edge must meet the video's bottom edge (ios#454). It covered it by 17 to 20 pt
/// on every phone with a home indicator and on the iPad: the height was worked out from the
/// screen (status bar + width × 9/16), but iOS floats a sheet of that height above the bottom
/// edge, by a margin that differs per device (an iPhone SE's sheet stood 10 pt below the video
/// instead). So the page measures where its video ends, and the sheet measures where its top
/// landed and corrects its height (UnderTheVideo); the margin it learns makes the next sheet
/// right at once.
enum VideoPageSheet {
    /// The bottom edge of the video page's player, in the window, as the page last laid it out.
    @MainActor static var videoBottom: CGFloat?
    /// How far a sheet stood above `window height − its height`: iOS's floating margin, learned
    /// from the first sheet.
    @MainActor static var lift: CGFloat = 0

    /// The sheet's height under the video.
    @MainActor static var height: CGFloat {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let screen = window?.bounds.size ?? CGSize(width: 393, height: 852)
        let bottom = videoBottom ?? (window?.safeAreaInsets.top ?? 59) + screen.width * 9 / 16
        return max(200, screen.height - bottom - lift)
    }

    /// The height that brings a sheet whose top landed at `top` to `videoBottom`, and the margin
    /// learned; nil when it is right already or the reading is not a resting sheet's (still
    /// sliding in, or dragged far).
    static func corrected(height: CGFloat, top: CGFloat, videoBottom: CGFloat, lift: CGFloat) -> (height: CGFloat, lift: CGFloat)? {
        let miss = videoBottom - top
        guard abs(miss) > 0.5, abs(miss) < 60 else { return nil }
        return (max(200, height - miss), lift + miss)
    }
}

extension View {
    /// A sheet of the video page: it rests right under the video (VideoPageSheet), can be pulled
    /// up to the full height, and leaves the video playable while it rests.
    func underTheVideo() -> some View { modifier(UnderTheVideo()) }
}

private struct UnderTheVideo: ViewModifier {
    @State private var height = VideoPageSheet.height
    @State private var selection: PresentationDetent = .height(VideoPageSheet.height)
    /// Corrections made in this sheet. iOS does not grow a sheet exactly by what its height grows
    /// (a first correction left 0.6 to 0.8 pt), so a second or third one follows; then the
    /// readings are the reader's own pulls.
    @State private var corrections = 0
    @State private var settled = false

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).minY }) { top in
                guard !settled, corrections < 3, selection == .height(height), let bottom = VideoPageSheet.videoBottom else { return }
                guard let fix = VideoPageSheet.corrected(height: height, top: top, videoBottom: bottom, lift: VideoPageSheet.lift) else {
                    if abs(bottom - top) <= 0.5 { settled = true }
                    return
                }
                corrections += 1
                VideoPageSheet.lift = fix.lift
                height = fix.height
                selection = .height(fix.height)
            }
            .presentationDetents([.height(height), .large], selection: $selection)
            .presentationBackgroundInteraction(.enabled(upThrough: .height(height)))
            // Solid, not iOS 26's glass: the page beneath showed through at the sides.
            .presentationBackground(Theme.background)
    }
}
