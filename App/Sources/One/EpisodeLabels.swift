import SwiftUI

/// An episode's words, the same on every screen (ios#394): the line under its title, its
/// length, "Weiter ab" and the notice where the episodes would stand. The screens choose which
/// length they show (the hero the route's, the card the last playback's, the page the player's);
/// that choice stays theirs.
extension Episode {
    /// "Folge 527 · Fr., 14. Nov. 2026 · 25:32", or the week for a podcast. A part that is
    /// missing or empty is left out; `length` nil leaves out the length.
    func metaLine(length seconds: Double?) -> String {
        ([kindLabel, dateLabel, seconds.map(Episode.duration)] as [String?])
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The length a card shows: the last playback's, else the route's; nil unless above zero.
    func length(entry: PlaybackProgress.Entry?) -> Double? {
        let seconds = entry?.duration ?? durationS.map(Double.init) ?? 0
        return seconds > 0 ? seconds : nil
    }

    /// The length the page shows: the player's once known, else as a card.
    func length(player: Double, entry: PlaybackProgress.Entry?) -> Double? {
        player > 0 ? player : length(entry: entry)
    }
}

extension PlaybackProgress.Entry {
    /// "Weiter ab 6:12" once started (from five seconds, not watched); else nil.
    var resumeLabel: String? {
        started ? "Weiter ab \(Episode.duration(position))" : nil
    }
}

/// Where the episodes would stand when the route did not confirm them: why, and "Nochmal
/// versuchen" unless the reader is no member. Each screen places it (padding, list row) and
/// marks it `one.videos.notice` itself.
struct EpisodesNotice: View {
    let text: String
    @ObservedObject var episodes: EpisodesModel
    /// The retry's colour: #one's accent, or the Mediathek's coral.
    var accent: Color = Theme.oneAccent

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text)
                .font(Theme.Font.body)
                .foregroundStyle(Theme.ink3)
                .fixedSize(horizontal: false, vertical: true)
            if episodes.error != .notMember {
                Button("Nochmal versuchen") { Task { await episodes.load() } }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
    }
}

/// On an episode's page opened before the website answered, when that answer was an error or the
/// network is gone: the hub's notice with its retry, so the play button does not just go dim
/// (hub#151). A refusal closes the page instead (`EpisodesModel.onRefusal`). Gone once playback
/// is confirmed, and then the page starts by itself (`playsOnceConfirmed`).
struct EpisodePageNotice: View {
    @ObservedObject private var gate = EpisodePlayGate.shared

    var body: some View {
        if let episodes = EpisodesModel.current, !gate.confirmed, let notice = episodes.notice {
            EpisodesNotice(text: notice, episodes: episodes)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Space.page)
                .padding(.vertical, 12)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("episode.notice")
        }
    }
}
