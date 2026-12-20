import SwiftUI

// The parts both #one start screens are built from (#398, Thorsten 2026-12-15: "share the
// start-screen parts now, one sectioned screen later"). The iPhone's hub (`OneHubView`: cover flow
// and the room tiles, no Weiterschauen since #503) and the iPad's Mediathek (`OneMediathekView`: carousel,
// Weiterschauen, Videos, Kalenderwochen) keep their own models (note after #334): the iPhone's
// #one has the rooms, the iPad's rooms live in the Foyer. A section changed here changes on both.

/// One shelf: a heading, "Alle" for the full list when there is one, and cards that scroll
/// sideways; the next card shows at the edge, so the row reads as more. `id` names the shelf
/// ("mediathek.videos"); its cards are "<id>.episode", its "Alle" "<id>.all".
struct EpisodeShelf: View {
    let title: String
    let id: String
    let episodes: [Episode]
    let width: CGFloat
    @ObservedObject var router: Router
    var all: (() -> Void)?
    @ObservedObject private var progress = PlaybackProgress.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubSection(title) {
                if let all {
                    Button("Alle", action: all)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.coralText)
                        .accessibilityIdentifier("\(id).all")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(episodes) { episode in
                        Button { router.openEpisode(episode) } label: {
                            ShelfCard(episode: episode, entry: progress.entry(episode.videoID), width: width)
                        }
                        .buttonStyle(.plain)
                        .waitsForPlaybackConfirmation()
                        .accessibilityIdentifier("\(id).episode")
                    }
                }
                .padding(.horizontal, Theme.Space.page)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(id)
        }
    }
}

/// "Weiterschauen": the episodes started and not finished, the last watched first
/// (`MediathekShelves.continueWatching`); nothing at all while there are none. On the iPad's
/// Mediathek since 2026-12-10. On the iPhone's hub from #398 until #503 took it off again
/// (Thorsten, 2026-12-20: "Das muss weg").
struct ContinueWatchingShelf: View {
    let episodes: [Episode]
    /// The screen it stands on, for the identifiers: "mediathek".
    let place: String
    let width: CGFloat
    @ObservedObject var router: Router

    var body: some View {
        if !episodes.isEmpty {
            EpisodeShelf(title: "Weiterschauen", id: "\(place).continue", episodes: episodes, width: width, router: router)
        }
    }
}

/// A shelf's card: the poster with its badges and progress, the kind, and the title.
struct ShelfCard: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            EpisodePoster(episode: episode, entry: entry)
            // The line stays when empty, so every card's title stands at the same height.
            Text(episode.kindLabel ?? " ")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.ink3)
            Text(episode.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
        }
        .frame(width: width)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([episode.spokenKindLabel, episode.title, PlaybackProgress.shared.label(episode.videoID)].compactMap { $0 }.joined(separator: ", "))
    }
}
