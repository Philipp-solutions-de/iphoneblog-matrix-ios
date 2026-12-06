import SwiftUI

/// All episodes, newest first (spec-ios.md "Videos"): poster with duration and progress,
/// "Folge N", the title, and "Weiter ab m:ss", "Gesehen" or the date. A filter on top: Video,
/// Podcast, Alle (Kyrios, 2026-12-05: "Bitte oben ein Filter Video, Podcast, Alle").
struct VideosView: View {
    @ObservedObject var episodes: EpisodesModel
    @ObservedObject var router: Router
    @ObservedObject private var progress = PlaybackProgress.shared
    @State private var filter: EpisodeFilter = .all

    private var shown: [Episode] { episodes.episodes.filter(filter.includes) }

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
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(filter.heading).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("videos.title")
                    // The route counts every item; a filter's count would be only the pages loaded.
                    Text(filter == .all ? "\(max(episodes.total, episodes.episodes.count)) Folgen"
                         : filter == .podcast ? "Kalenderwochen" : "Gewusst wie")
                        .font(.system(size: 12)).foregroundStyle(Theme.ink3)
                        .accessibilityIdentifier("videos.subtitle")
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
        case .all: "Videos und Folgen"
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
            EpisodePoster(episode: episode, entry: entry, showsNew: false, corner: 8)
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
