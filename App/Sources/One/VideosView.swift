import AVFoundation
import SwiftUI

/// All episodes, newest first (spec-ios.md "Videos"): poster with duration and progress,
/// "Folge N", the title, and "Weiter ab m:ss", "Gesehen" or the date. A filter on top: Video,
/// Audio, one of them always chosen (2026-12-08: "„Alle“ weg", "a hard choice"), and since
/// hub#153 "Gespeichert", what the member kept for later, last saved first.
struct VideosView: View {
    @ObservedObject var episodes: EpisodesModel
    @ObservedObject var router: Router
    @ObservedObject private var progress = PlaybackProgress.shared
    @ObservedObject private var saved = SavedVideos.shared
    /// The saved episodes behind the loaded pages: looked for, all looked for, or a request failed.
    @State private var locating: Locating = .busy
    @State private var filter: EpisodeFilter = .video
    @State private var order: EpisodeOrder = .newest

    private enum Locating { case busy, done, failed }

    private var shown: [Episode] {
        if filter == .saved { return saved.list.saved.compactMap { episodes.episode(postID: $0.postID) } }
        return switch order {
        case .newest: episodes.episodes.filter(filter.includes)
        case .oldest: episodes.episodes.filter(filter.includes).reversed()
        case .popular: episodes.popular.filter(filter.includes)
        }
    }

    /// More pages behind the ones loaded, in the order shown.
    private var hasMore: Bool { filter == .saved ? false : order == .popular ? episodes.hasMorePopular : episodes.hasMore }

    /// The order's list has come: by plays, its first page.
    private var loaded: Bool { filter == .saved ? locating == .done || saved.list.saved.isEmpty : order != .popular || episodes.popularLoaded }

    private func loadMore() async {
        if order == .popular { await episodes.loadMorePopular() } else { await episodes.loadMore() }
    }

    var body: some View {
        List {
            // Video or Audio, a hard choice in the system's segmented control (2026-12-08:
            // "a clear picker between A and B"); no "Alle".
            // On the iPad "Sortieren" stands at the filter's right: the bar's trailing place is
            // under the profile picture there (MainView's overlay, ios#487).
            HStack(spacing: 12) {
                Picker("Filter", selection: $filter) {
                    ForEach([EpisodeFilter.video, .podcast, .saved]) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("videos.filter")
                if router.wide, filter != .saved {
                    sortMenu
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: Theme.Space.page, bottom: 8, trailing: Theme.Space.page))
            .listRowBackground(Theme.background)
            .listRowSeparator(.hidden)
            // The route did not confirm the list: why, and a retry, above the kept rows. A
            // refusal leaves no rows: only why (#264), never "Noch keine Videos.".
            if let notice = episodes.notice, !episodes.episodes.isEmpty || episodes.refused {
                EpisodesNotice(text: notice, episodes: episodes)
                    .listRowBackground(Theme.background)
                    .listRowSeparator(.hidden)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("one.videos.notice")
            }
            if shown.isEmpty, !hasMore, loaded, !episodes.refused {
                Text(filter.empty)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.ink3)
                    .listRowBackground(Theme.background)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("videos.empty")
            }
            ForEach(shown) { episode in
                Button { router.openEpisode(episode) } label: {
                    VideoRow(episode: episode, entry: progress.entry(episode.videoID), status: progress.label(episode.videoID),
                             saved: filter != .saved && saved.list.isSaved(episode.postID))
                }
                .buttonStyle(.plain)
                .waitsForPlaybackConfirmation()
                .listRowInsets(EdgeInsets(top: 8, leading: Theme.Space.page, bottom: 8, trailing: Theme.Space.page))
                .listRowBackground(Theme.background)
                .accessibilityIdentifier("videos.row")
                .contextMenu { saveAction(episode) }
                .accessibilityActions { saveAction(episode) }
                .onAppear { if filter != .saved, episode == shown.last { Task { await loadMore() } } }
            }
            if filter == .saved, !episodes.refused, locating != .done, shown.count < saved.list.saved.count {
                Group {
                    if locating == .failed {
                        Button("Ein Teil lud nicht. Noch einmal") { Task { await locate() } }
                            .foregroundStyle(Theme.teal)
                    } else {
                        Text("Lädt …").foregroundStyle(Theme.ink3)
                    }
                }
                .font(Theme.Font.body)
                .frame(minHeight: 44)
                .listRowBackground(Theme.background)
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("videos.saved.more")
            }
        }
        // A filter with few of its kind among the loaded pages loads more until there are some.
        .task(id: FillKey(filter: filter, order: order)) {
            if order == .popular, !episodes.popularLoaded { await episodes.loadPopular() }
            await fill()
        }
        // What the sync brought, from another device too: the SDK's store, no request.
        .task {
            while !Task.isCancelled {
                await saved.load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .task(id: LocateKey(on: filter == .saved, ids: Set(saved.list.saved.map(\.postID)))) {
            if filter == .saved { await locate() }
        }
        .listStyle(.plain)
        .background(Theme.background)
        .scrollContentBackground(.hidden)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Sorting (Thorsten, 2026-12-06: "nach Datum, nach Popularität"). By plays is the
            // route's `sort=popular` (WordPress #408), paged on its own. In the bar on the iPhone;
            // on the iPad beside the filter (above).
            if !router.wide, filter != .saved {
                ToolbarItem(placement: .topBarTrailing) {
                    sortMenu
                }
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    // No subtitle under the title any more (Thorsten, 2026-12-06).
                    Text(filter.heading).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("videos.title")
                }
            }
        }
        .navigationTitle(filter.heading)
        .refreshable {
            if order == .popular { await episodes.loadPopular() } else { await episodes.load() }
        }
    }

    private func saveAction(_ episode: Episode) -> some View {
        let on = saved.list.isSaved(episode.postID)
        return Button { saved.toggle(episode, router: router) } label: {
            Label(SavedVideos.label(saved: on), systemImage: on ? "bookmark.slash" : "bookmark")
        }
    }

    private func locate() async {
        locating = .busy
        let all = await episodes.locate(saved.list.saved)
        if !Task.isCancelled { locating = all ? .done : .failed }
    }

    /// "Sortieren": newest, oldest or most played first.
    private var sortMenu: some View {
        Menu {
            Picker("Sortieren", selection: $order) {
                ForEach(EpisodeOrder.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            // The system's bar button, as the back button beside it: iOS 26 draws the glass
            // circle itself. A circle of our own inside it drew a ring in a ring (2026-12-08).
            Label("Sortieren", systemImage: "arrow.up.arrow.down")
                .labelStyle(.iconOnly)
                // In the list (iPad) the bar draws no glass: the menu's own round button.
                .modifier(SortGlass(on: router.wide))
        }
        // White in dark mode, black in light, as the back button's chevron beside it, not
        // the app's teal (#302).
        .tint(.primary)
        .accessibilityLabel("Sortieren: \(order.title)")
        .accessibilityIdentifier("videos.sort")
    }

    /// Pages until the filter shows a screenful, or there are no more.
    private func fill() async {
        var pages = 0
        while shown.count < 8, hasMore, pages < 10 {
            await loadMore()
            pages += 1
        }
    }
}

/// The round glass of "Sortieren" when it stands in the list, not in the bar.
private struct SortGlass: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if !on {
            content
        } else if #available(iOS 26, *) {
            content.frame(width: 36, height: 36).glassEffect(.regular.interactive(), in: .circle)
        } else {
            content.frame(width: 36, height: 36).background(.regularMaterial, in: Circle())
        }
    }
}

private struct LocateKey: Hashable {
    let on: Bool
    let ids: Set<Int>
}

private struct FillKey: Hashable {
    let filter: EpisodeFilter
    let order: EpisodeOrder
}

/// The list's order. Older pages load as the list reaches its end, so "älteste zuerst" shows the
/// oldest of the pages loaded so far. "Beliebteste zuerst" is the server's `sort=popular`: plays
/// fading over about a month, so an episode still played stays; a tie newest first, and until the
/// server holds play counts, the date order.
enum EpisodeOrder: String, CaseIterable, Identifiable {
    case newest, oldest, popular
    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: "Neueste zuerst"
        case .oldest: "Älteste zuerst"
        case .popular: "Beliebteste zuerst"
        }
    }
}

/// The list's filter, in the order asked for on 2026-12-05 ("Erst „alle“").
enum EpisodeFilter: String, CaseIterable, Identifiable {
    case all, video, podcast, saved
    var id: String { rawValue }
    var title: String {
        switch self {
        case .video: "Video"
        // "Wochenrückblick" for the audio episodes (hub#87, 2026-12-10).
        case .podcast: "Wochenrückblick"
        case .all: "Alle"
        case .saved: "Gespeichert"
        }
    }
    /// What the list says without a row.
    var empty: String {
        switch self {
        case .podcast: "Noch kein Audio."
        case .saved: "Speichere Videos mit dem Lesezeichen."
        case .all, .video: "Noch keine Videos."
        }
    }
    /// The screen's title: "Alle" holds videos and podcasts, so it says both (#bugs, 2026-12-06:
    /// "beim Filter „Alle“ in der Überschrift nur „Videos“. Das ergibt keinen Sinn").
    /// Since hub#87 (2026-12-10) the page is called "#one" whatever the filter shows; the
    /// segments say which.
    var heading: String { "#one" }
    func includes(_ episode: Episode) -> Bool {
        switch self {
        case .video: !episode.isAudio
        case .podcast: episode.isAudio
        case .all, .saved: true
        }
    }
}

struct VideoRow: View {
    /// A video's picture: 16:9 at 132 pt wide.
    static let videoWidth: CGFloat = 132
    /// A podcast's square cover, as tall as a video's picture (132 × 9 / 16).
    static let audioWidth: CGFloat = 74
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    let status: String?
    /// Kept for later: a small bookmark; "Gespeichert" itself needs none.
    var saved = false

    var body: some View {
        // 16 between picture and text (phlp, 2026-11-30: "viel zu nah"; the poster also spilled
        // past its frame then, EpisodePoster).
        HStack(alignment: .top, spacing: 16) {
            // The list shows one kind at a time (Video or Audio, 2026-12-08), so each takes the
            // column it needs: a video 16:9 at 132 pt, a podcast its square cover at the same
            // height, and the text moves left beside it ("Audio needs less space").
            Group {
                if episode.isAudio {
                    PodcastThumb(episode: episode, entry: entry)
                } else {
                    // The cover flow's badge, "▶ 40:10" in red, says video (Thorsten, 2026-12-06:
                    // "auch in der Übersicht"); it replaces the play mark in the middle.
                    EpisodePoster(episode: episode, entry: entry, showsNew: false, corner: 8, showsDuration: false)
                        .overlay(alignment: .topTrailing) { EpisodeLengthBadge(episode: episode, entry: entry, compact: true).padding(5) }
                }
            }
                .frame(width: episode.isAudio ? Self.audioWidth : Self.videoWidth)
            VStack(alignment: .leading, spacing: 3) {
                // One line on top: "Folge 527 · Gesehen", "KW 42/2026 · So., 18. Okt. 2026", so the
                // status takes no line of its own (Thorsten, 2026-12-06).
                // In the #one red, in Video and Audio alike (#302); a date or "Gesehen" grey.
                (Text(episode.kindLabel.map { $0 + " · " } ?? "").foregroundStyle(Theme.oneAccent)
                 + Text(status ?? episode.dateLabel)
                    .foregroundStyle(status?.hasPrefix("Weiter") == true ? Theme.oneAccent : Theme.ink3)
                    .fontWeight(status?.hasPrefix("Weiter") == true ? .bold : .medium))
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
                    .accessibilityIdentifier("videos.row.status")
                Text(episode.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if saved {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.teal)
                    .accessibilityLabel("Gespeichert")
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A podcast in the list: its square cover, uncropped, as tall as a video's picture. The Audio
/// list holds podcasts only (2026-12-08), so the square needs no 16:9 column of its own: the text
/// moves left beside it. Not again: the cover shrunk by padding over a blurred copy of itself
/// (57a7959, a smudgy box), nor cut to 16:9 (28fd97b, half the cover gone). The badge with the
/// headphones and the length, and the progress, sit on the cover.
private struct PodcastThumb: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    @Environment(\.episodeAccent) private var accent

    var body: some View {
        Rectangle().fill(Theme.surface)
                    .aspectRatio(1, contentMode: .fit)
                    // The blog's podcast picture holds the square cover in the middle of a wide
                    // white field: filling a square cuts the field away and keeps the whole cover.
                    .overlay {
                        if let poster = episode.poster {
                            CachedPoster(url: poster)
                        } else {
                            Image(systemName: "waveform").font(.system(size: 24)).foregroundStyle(accent)
                        }
                    }
                    .overlay(alignment: .topTrailing) { EpisodeLengthBadge(episode: episode, entry: entry, compact: true).padding(4) }
                    .overlay(alignment: .bottom) { EpisodeProgressBar(entry: entry) }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// Design D's badge, in the cover flow and in the list (Thorsten, 2026-12-06): "▶ 40:10" in the
/// #one red for a video, "🎧 52 Min" dark for a podcast. The length the player measured, else the
/// route's; a podcast without either (the route has none without the upload center's manifest)
/// reads it once from its audio file, with the web view's cookies, which the gate wants, and keeps
/// it for the run. No length known, no badge: a lone symbol said nothing.
struct EpisodeLengthBadge: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    /// Smaller, for the list's thumbnails: a podcast's square there is 74 pt wide.
    var compact = false
    @State private var measured: Double?
    @MainActor private static var known: [String: Double] = [:]

    var body: some View {
        let value = EpisodeCard.length(episode, entry) ?? measured ?? Self.known[episode.videoID]
        Group {
            if let value {
                let text = episode.isAudio ? "\(max(1, Int((value / 60).rounded()))) Min" : Episode.duration(value)
                HStack(spacing: compact ? 3 : 4) {
                    Image(systemName: episode.isAudio ? "headphones" : "play.fill")
                        .font(.system(size: compact ? 9 : 10, weight: .bold))
                    Text(text)
                        .font(.system(size: compact ? 11 : 12, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(.white)
                .padding(.horizontal, compact ? 6 : 8).padding(.vertical, compact ? 3 : 4)
                .background(episode.isAudio ? AnyShapeStyle(.black.opacity(0.6)) : AnyShapeStyle(Theme.coral), in: Capsule())
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(episode.isAudio ? "Podcast" : "Video"), \(text)")
            }
        }
        .task(id: episode.videoID) {
            guard episode.isAudio, EpisodeCard.length(episode, entry) == nil, Self.known[episode.videoID] == nil,
                  let url = episode.files.first?.url else { return }
            let cookies = await LiveEpisodesSource.webCookies(for: url)
            let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: cookies])
            if let time = try? await asset.load(.duration), time.isNumeric, time.seconds > 0 {
                measured = time.seconds
                Self.known[episode.videoID] = time.seconds
            }
        }
    }
}
