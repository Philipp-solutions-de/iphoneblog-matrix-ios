import SwiftUI
import UIKit

/// The Mediathek is #one's start screen in the wide layout (Thorsten, 2026-12-06: iPad design B;
/// `LayoutMode`). A compact window, Split View's third included, keeps the iPhone hub with the
/// cover flow, and every iPhone keeps it, an iPhone in landscape too.
enum MediathekLayout {
    /// The hero's height for a window this wide and tall: 16:9 of a third of the width plus room
    /// for the title, never more than half the window, never less than 300 pt.
    static func heroHeight(width: CGFloat, height: CGFloat) -> CGFloat {
        let wanted = width * 0.42
        return max(300, min(wanted, height * 0.5))
    }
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
    /// What is played now, in the server's order (`sort=trending&kind=video`, #341): the app
    /// filters, sorts and scores nothing. Until it answers, or when it failed, the newest videos.
    let videos: [Episode]
    let weeks: [Episode]

    init(episodes: [Episode], progress: [String: PlaybackProgress.Entry], trending: [Episode]? = nil) {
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
        videos = trending ?? episodes.filter { !$0.isAudio }
        weeks = episodes.filter(\.isAudio)
    }

    /// The hero's small line: "Neu · Gewusst wie" or "Neu · Kalenderwochen" while unwatched
    /// on any device, else only the show.
    static func kicker(_ episode: Episode, entry: PlaybackProgress.Entry?) -> String {
        let show = episode.isAudio ? "Kalenderwochen" : "Gewusst wie"
        return entry == nil ? "Neu · " + show : show
    }

    /// "Folge 527 · Fr., 14. Nov. · 25:32", or the week for a podcast.
    /// The route's length only, a length of 0 included.
    static func meta(_ episode: Episode) -> String {
        episode.metaLine(length: episode.durationS.map(Double.init))
    }

    /// The hero's button: "Weiter ab 6:12" once started, else "Abspielen".
    static func playLabel(_ episode: Episode, entry: PlaybackProgress.Entry?) -> String {
        entry?.resumeLabel ?? "Abspielen"
    }

    /// The hero's button on two lines where one does not fit (ios#448): "Weiter ab" over
    /// "6:12"; nil for a label of one word ("Abspielen"), which needs no second line.
    static func playLines(_ label: String) -> (String, String)? {
        guard let space = label.lastIndex(of: " ") else { return nil }
        return (String(label[..<space]), String(label[label.index(after: space)...]))
    }
}
