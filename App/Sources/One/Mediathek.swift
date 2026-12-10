import SwiftUI
import UIKit

/// When #one's start screen is the Mediathek (Thorsten, 2026-12-06: iPad design B): on an iPad
/// whose window is regular width (full screen in either orientation, the larger Split View half,
/// a wide Stage Manager window). A compact window, Split View's third included, keeps the iPhone
/// hub with the cover flow, and every iPhone keeps it, an iPhone in landscape too.
enum MediathekLayout {
    static func applies(idiom: UIUserInterfaceIdiom, sizeClass: UserInterfaceSizeClass?) -> Bool {
        idiom == .pad && sizeClass == .regular && !forcedCompact
    }

    /// The same, for the device and the window the view stands in.
    @MainActor
    static func applies(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        applies(idiom: UIDevice.current.userInterfaceIdiom, sizeClass: sizeClass)
    }

    /// The hero's height for a window this wide and tall: 16:9 of a third of the width plus room
    /// for the title, never more than half the window, never less than 300 pt.
    static func heroHeight(width: CGFloat, height: CGFloat) -> CGFloat {
        let wanted = width * 0.42
        return max(300, min(wanted, height * 0.5))
    }

    #if DEBUG
    /// UI tests: IPHONEBLOG_FORCE_COMPACT_WIDTH=1 makes the window compact, as a Split View third or a
    /// narrow Stage Manager window would.
    static var forcedCompact: Bool { ProcessInfo.processInfo.environment["IPHONEBLOG_FORCE_COMPACT_WIDTH"] == "1" }
    #else
    static let forcedCompact = false
    #endif
}

/// What the Mediathek shows, from the route's episodes (newest first) and the progress kept on
/// this device and synced from the others.
struct MediathekShelves: Equatable {
    /// The newest episode, video or Kalenderwoche.
    let hero: Episode?
    /// The carousel at the top: the five newest.
    let carousel: [Episode]
    /// Started and not finished, the last watched first; an entry without a time (kept before
    /// sync existed) after the timed ones, in the route's order.
    let continueWatching: [Episode]
    let videos: [Episode]
    let weeks: [Episode]

    init(episodes: [Episode], progress: [String: PlaybackProgress.Entry]) {
        hero = episodes.first
        carousel = Array(episodes.prefix(5))
        let started = episodes.enumerated().filter { progress[$0.element.videoID]?.started == true }
        continueWatching = started.sorted { a, b in
            let at = progress[a.element.videoID]?.at, bt = progress[b.element.videoID]?.at
            switch (at, bt) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.offset < b.offset
            }
        }.map(\.element)
        videos = episodes.filter { !$0.isAudio }
        weeks = episodes.filter(\.isAudio)
    }

    /// The hero's small line: "Neu · Gewusst wie" or "Neu · Kalenderwochen" while unwatched
    /// on any device, else only the show.
    static func kicker(_ episode: Episode, entry: PlaybackProgress.Entry?) -> String {
        let show = episode.isAudio ? "Kalenderwochen" : "Gewusst wie"
        return entry == nil ? "Neu · " + show : show
    }

    /// "Folge 527 · Fr., 14. Nov. · 25:32", or the week for a podcast.
    static func meta(_ episode: Episode) -> String {
        let label = episode.isAudio ? episode.week.map { "KW \($0)" } : episode.numberLabel
        let length = episode.durationS.map { Episode.duration(Double($0)) }
        return [label, episode.dateLabel.isEmpty ? nil : episode.dateLabel, length].compactMap { $0 }.joined(separator: " · ")
    }

    /// The hero's button: "Weiter ab 6:12" once started, else "Abspielen".
    static func playLabel(_ episode: Episode, entry: PlaybackProgress.Entry?) -> String {
        guard let entry, entry.started else { return "Abspielen" }
        return "Weiter ab \(Episode.duration(entry.position))"
    }
}
