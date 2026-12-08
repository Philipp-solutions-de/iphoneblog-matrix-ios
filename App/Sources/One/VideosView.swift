import AVFoundation
import SwiftUI

/// All episodes, newest first (spec-ios.md "Videos"): poster with duration and progress,
/// "Folge N", the title, and "Weiter ab m:ss", "Gesehen" or the date. A filter on top: Video,
/// Podcast; neither chosen is all of them (2026-12-08: "„Alle“ weg").
struct VideosView: View {
    @ObservedObject var episodes: EpisodesModel
    @ObservedObject var router: Router
    @ObservedObject private var progress = PlaybackProgress.shared
    @State private var filter: EpisodeFilter = .all
    @State private var order: EpisodeOrder = .newest

    private var shown: [Episode] {
        switch order {
        case .newest: episodes.episodes.filter(filter.includes)
        case .oldest: episodes.episodes.filter(filter.includes).reversed()
        case .popular: episodes.popular.filter(filter.includes)
        }
    }

    /// More pages behind the ones loaded, in the order shown.
    private var hasMore: Bool { order == .popular ? episodes.hasMorePopular : episodes.hasMore }

    /// The order's list has come: by plays, its first page.
    private var loaded: Bool { order != .popular || episodes.popularLoaded }

    private func loadMore() async {
        if order == .popular { await episodes.loadMorePopular() } else { await episodes.loadMore() }
    }

    var body: some View {
        List {
            filterChips
            .listRowInsets(EdgeInsets(top: 4, leading: Theme.Space.page, bottom: 8, trailing: Theme.Space.page))
            .listRowBackground(Theme.background)
            .listRowSeparator(.hidden)
            if shown.isEmpty, !hasMore, loaded {
                Text(filter == .podcast ? "Noch keine Podcasts." : "Noch keine Videos.")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.ink3)
                    .listRowBackground(Theme.background)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("videos.empty")
            }
            ForEach(shown) { episode in
                Button { router.chatPath.append(.episode(episode)) } label: {
                    VideoRow(episode: episode, entry: progress.entry(episode.videoID), status: progress.label(episode.videoID))
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 8, leading: Theme.Space.page, bottom: 8, trailing: Theme.Space.page))
                .listRowBackground(Theme.background)
                .accessibilityIdentifier("videos.row")
                .onAppear { if episode == shown.last { Task { await loadMore() } } }
            }
        }
        // A filter with few of its kind among the loaded pages loads more until there are some.
        .task(id: FillKey(filter: filter, order: order)) {
            if order == .popular, !episodes.popularLoaded { await episodes.loadPopular() }
            await fill()
        }
        .listStyle(.plain)
        .background(Theme.background)
        .scrollContentBackground(.hidden)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Sorting (Thorsten, 2026-12-06: "nach Datum, nach Popularität"). By plays is the
            // route's `sort=popular` (WordPress #408), paged on its own.
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sortieren", selection: $order) {
                        ForEach(EpisodeOrder.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 36, height: 36)
                        .background(Theme.surface, in: Circle())
                }
                .accessibilityLabel("Sortieren: \(order.title)")
                .accessibilityIdentifier("videos.sort")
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

    /// Video and Podcast as two chips, no "Alle" (2026-12-08: "„Alle“ weg"): none chosen shows
    /// both; a tap on the chosen one shows both again. In the #one red.
    private var filterChips: some View {
        HStack(spacing: 8) {
            ForEach([EpisodeFilter.video, .podcast]) { kind in
                let on = filter == kind
                Button { filter = on ? .all : kind } label: {
                    Text(kind.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(on ? Color.white : Theme.ink)
                        .padding(.horizontal, 18)
                        .frame(height: 34)
                        .background(Capsule().fill(on ? Theme.coral : Color(.secondarySystemFill)))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("videos.filter.\(kind.rawValue)")
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videos.filter")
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

private struct FillKey: Hashable {
    let filter: EpisodeFilter
    let order: EpisodeOrder
}

/// The list's order. Older pages load as the list reaches its end, so "älteste zuerst" shows the
/// oldest of the pages loaded so far. "Beliebteste zuerst" is most played in 30 days first, a tie
/// newest first: until the server holds play counts, the date order.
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
    case all, video, podcast
    var id: String { rawValue }
    var title: String {
        switch self {
        case .video: "Video"
        case .podcast: "Podcast"
        case .all: "Alle"
        }
    }
    /// The screen's title: "Alle" holds videos and podcasts, so it says both (#bugs, 2026-12-06:
    /// "beim Filter „Alle“ in der Überschrift nur „Videos“. Das ergibt keinen Sinn").
    var heading: String {
        switch self {
        case .video: "Videos"
        case .podcast: "Podcasts"
        case .all: "Alle Videos und Folgen"
        }
    }
    func includes(_ episode: Episode) -> Bool {
        switch self {
        case .video: !episode.isAudio
        case .podcast: episode.isAudio
        case .all: true
        }
    }
}

private struct VideoRow: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    let status: String?

    var body: some View {
        // 16 between picture and text (phlp, 2026-11-30: "viel zu nah"; the poster also spilled
        // past its frame then, EpisodePoster).
        HStack(alignment: .top, spacing: 16) {
            // One picture column for both, so the text keeps one edge (Thorsten, 2026-12-06: "die
            // Flucht vom Text passt nicht mehr"). A podcast shows its square cover centred in it.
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
                .frame(width: 132)
            VStack(alignment: .leading, spacing: 3) {
                // One line on top: "Folge 527 · Gesehen", "Podcast · KW 42 · So., 18. Okt.", so the
                // status takes no line of its own (Thorsten, 2026-12-06).
                (Text(episode.kindLabel.map { $0 + " · " } ?? "").foregroundStyle(Theme.teal)
                 + Text(status ?? episode.dateLabel)
                    .foregroundStyle(status?.hasPrefix("Weiter") == true ? Theme.teal : Theme.ink3)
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
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A podcast in the list: its square cover, uncropped, at the video column's full height and centred
/// in it, with nothing drawn left and right of it (Thorsten, 2026-12-06: "zurück zum quadratischen
/// Artwork ... mit Platz links und rechts, damit die Flucht nach wie vor stimmt"). The column keeps
/// the video's 16:9 width, so the text keeps one edge. Not again: the cover shrunk by padding over a
/// blurred copy of itself (57a7959, a smudgy box), nor cut to 16:9 (28fd97b, half the cover gone).
/// The badge with the headphones and the length, and the progress, sit on the cover.
private struct PodcastThumb: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    @Environment(\.episodeAccent) private var accent

    var body: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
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
