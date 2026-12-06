import AVFoundation
import SwiftUI

/// All episodes, newest first (spec-ios.md "Videos"): poster with duration and progress,
/// "Folge N", the title, and "Weiter ab m:ss", "Gesehen" or the date. A filter on top: Video,
/// Podcast, Alle (Kyrios, 2026-12-05: "Bitte oben ein Filter Video, Podcast, Alle").
struct VideosView: View {
    @ObservedObject var episodes: EpisodesModel
    @ObservedObject var router: Router
    @ObservedObject private var progress = PlaybackProgress.shared
    @State private var filter: EpisodeFilter = .all
    @State private var order: EpisodeOrder = .newest

    private var shown: [Episode] {
        let list = episodes.episodes.filter(filter.includes)
        return order == .oldest ? list.reversed() : list
    }

    var body: some View {
        List {
            Picker("Filter", selection: $filter) {
                ForEach(EpisodeFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("videos.filter")
            .listRowInsets(EdgeInsets(top: 4, leading: Theme.Space.page, bottom: 8, trailing: Theme.Space.page))
            .listRowBackground(Theme.background)
            .listRowSeparator(.hidden)
            if shown.isEmpty, !episodes.hasMore {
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
                .onAppear { if episode == shown.last { Task { await episodes.loadMore() } } }
            }
        }
        // A filter with few of its kind among the loaded pages loads more until there are some.
        .task(id: filter) { await fill() }
        .listStyle(.plain)
        .background(Theme.background)
        .scrollContentBackground(.hidden)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Sorting (Thorsten, 2026-12-06: "nach Datum, nach Popularität"). Popularity needs
            // the server's play counts; until the route has them, the date alone.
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
        .refreshable { await episodes.load() }
    }

    /// Pages until the filter shows a screenful, or there are no more.
    private func fill() async {
        var pages = 0
        while shown.count < 8, episodes.hasMore, pages < 10 {
            await episodes.loadMore()
            pages += 1
        }
    }
}

/// The list's order. Older pages load as the list reaches its end, so "älteste zuerst" shows the
/// oldest of the pages loaded so far.
enum EpisodeOrder: String, CaseIterable, Identifiable {
    case newest, oldest
    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: "Neueste zuerst"
        case .oldest: "Älteste zuerst"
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
                    EpisodePoster(episode: episode, entry: entry, showsNew: false, corner: 8)
                        // A play mark says video at a glance, as in Apple TV and Photos (Thorsten,
                        // 2026-12-06: "sehr klar erkennbar, dass es sich um ein Video handelt"). Not on
                        // the placeholder without a poster, which draws its own play symbol.
                        .overlay {
                            if episode.poster != nil {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                                    .offset(x: 1)
                                    .frame(width: 32, height: 32)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .environment(\.colorScheme, .dark)
                                    .accessibilityHidden(true)
                            }
                        }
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
/// The headphones mark, the length and the progress sit on the cover, as on a video's poster.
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
                    .overlay(alignment: .topLeading) {
                        Image(systemName: "headphones")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(.black.opacity(0.55), in: Circle())
                            .padding(5)
                            .accessibilityLabel("Podcast")
                    }
                    .overlay(alignment: .bottomTrailing) { PodcastLength(episode: episode, entry: entry).padding(5) }
                    .overlay(alignment: .bottom) { EpisodeProgressBar(entry: entry) }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
    }
}

/// A podcast's length, in the same box as a video's: the route's, the player's once played,
/// else read once from the audio file (with the web view's cookies, which the gate wants) and
/// kept for the run (Thorsten, 2026-12-06: "fehlt die Anzeige der Dauer").
private struct PodcastLength: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    @State private var seconds: Double?
    @MainActor private static var known: [String: Double] = [:]

    var body: some View {
        let value = entry?.duration ?? episode.durationS.map(Double.init) ?? seconds ?? Self.known[episode.videoID]
        Group {
            if let value, value > 0 {
                Text(Episode.duration(value))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .task(id: episode.videoID) {
            guard value == nil, let url = episode.files.first?.url else { return }
            let cookies = await LiveEpisodesSource.webCookies(for: url)
            let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: cookies])
            if let time = try? await asset.load(.duration), time.isNumeric, time.seconds > 0 {
                seconds = time.seconds
                Self.known[episode.videoID] = time.seconds
            }
        }
    }
}
