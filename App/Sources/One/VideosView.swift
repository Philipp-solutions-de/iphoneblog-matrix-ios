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
                    Text(filter == .podcast ? "Podcasts" : "Videos").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                    // The route counts every item; a filter's count would be only the pages loaded.
                    Text(filter == .all ? "Gewusst wie · \(max(episodes.total, episodes.episodes.count)) Folgen"
                         : filter == .podcast ? "Kalenderwochen" : "Gewusst wie")
                        .font(.system(size: 12)).foregroundStyle(Theme.ink3)
                        .accessibilityIdentifier("videos.subtitle")
                }
            }
        }
        .navigationTitle("Videos")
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

/// The list's filter, in Kyrios' order.
enum EpisodeFilter: String, CaseIterable, Identifiable {
    case video, podcast, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .video: "Video"
        case .podcast: "Podcast"
        case .all: "Alle"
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
            // Flucht vom Text passt nicht mehr"). A podcast shows its square cover unstretched.
            Group {
                if episode.isAudio {
                    PodcastThumb(episode: episode, entry: entry)
                } else {
                    EpisodePoster(episode: episode, entry: entry, showsNew: false, corner: 8)
                }
            }
                .frame(width: 132)
                .overlay(alignment: .topTrailing) {
                    if entry?.finished == true {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.white, Theme.teal)
                            .padding(5)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                if let number = episode.kindLabel {
                    Text(number).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.teal)
                }
                Text(episode.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Text(status ?? episode.dateLabel)
                    .font(.system(size: 13, weight: status?.hasPrefix("Weiter") == true ? .semibold : .regular))
                    .foregroundStyle(status?.hasPrefix("Weiter") == true ? Theme.teal : Theme.ink3)
                    .accessibilityIdentifier("videos.row.status")
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A podcast in the list: its square cover in the middle of the video column, over the same
/// picture blurred, a headphones mark top left and the length bottom right where a video has
/// its own. Calm, and a podcast at a glance (Thorsten, 2026-12-06).
private struct PodcastThumb: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    @Environment(\.episodeAccent) private var accent

    var body: some View {
        Rectangle().fill(Theme.surface)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let poster = episode.poster {
                    CachedPoster(url: poster).blur(radius: 14).opacity(0.55)
                }
            }
            .overlay {
                Group {
                    if let poster = episode.poster {
                        CachedPoster(url: poster)
                    } else {
                        Image(systemName: "waveform").font(.system(size: 24)).foregroundStyle(accent)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .padding(.vertical, 6)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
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
            .overlay(alignment: .bottom) {
                if let entry, entry.started {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.35))
                            Rectangle().fill(accent).frame(width: proxy.size.width * entry.fraction)
                        }
                    }
                    .frame(height: 3)
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8))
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
