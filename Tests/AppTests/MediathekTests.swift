import SwiftUI
import XCTest
@testable import iphoneblog

/// The iPad's Mediathek (design B, Thorsten 2026-12-06): when it applies, and what its hero and
/// shelves hold.
@MainActor
final class MediathekTests: XCTestCase {
    private func episode(_ id: String, number: Int? = nil, podcast: Bool = false, week: Int? = nil, duration: Int? = 1532) throws -> Episode {
        let kind = podcast ? #""podcast""# : "null"
        let json = #"{"post_id":1,"number":\#(number.map(String.init) ?? "null"),"title":"T \#(id)","published":"2026-11-14T06:00:00Z","duration_s":\#(duration.map(String.init) ?? "null"),"video_id":"\#(id)","poster":null,"link":null,"notes_html":null,"manifest":null,"files":[],"captions":[],"kind":\#(kind),"week":\#(week.map(String.init) ?? "null")}"#
        return try JSONDecoder().decode(Episode.self, from: Data(json.utf8))
    }

    private func entry(_ position: Double, of duration: Double = 1000, finished: Bool = false, at: Double? = nil) -> PlaybackProgress.Entry {
        PlaybackProgress.Entry(position: position, duration: duration, finished: finished, at: at)
    }

    /// Only an iPad in a regular-width window; a compact iPad window and every iPhone keep the hub.
    func testAppliesOnlyToARegularIPadWindow() {
        XCTAssertTrue(MediathekLayout.applies(idiom: .pad, sizeClass: .regular))
        XCTAssertFalse(MediathekLayout.applies(idiom: .pad, sizeClass: .compact), "Split View's third, a narrow Stage Manager window")
        XCTAssertFalse(MediathekLayout.applies(idiom: .pad, sizeClass: nil))
        XCTAssertFalse(MediathekLayout.applies(idiom: .phone, sizeClass: .regular), "an iPhone Pro Max in landscape")
        XCTAssertFalse(MediathekLayout.applies(idiom: .phone, sizeClass: .compact))
    }

    /// The hero grows with the window but never takes more than half of it, nor less than 300 pt.
    func testHeroHeightFollowsTheWindow() {
        XCTAssertEqual(MediathekLayout.heroHeight(width: 1180, height: 820), 410, accuracy: 0.5, "11-inch landscape: half the height")
        XCTAssertEqual(MediathekLayout.heroHeight(width: 820, height: 1180), 344.4, accuracy: 0.5, "11-inch portrait: 42 % of the width")
        XCTAssertEqual(MediathekLayout.heroHeight(width: 500, height: 400), 300, "never below 300")
    }

    /// The newest episode is the hero; videos and Kalenderwochen go to their own shelves in the
    /// route's order.
    func testShelvesSplitVideosAndWeeks() throws {
        let list = [try episode("kw49", podcast: true, week: 49), try episode("v527", number: 527),
                    try episode("v526", number: 526), try episode("kw48", podcast: true, week: 48)]
        let shelves = MediathekShelves(episodes: list, progress: [:])
        XCTAssertEqual(shelves.hero?.id, "kw49")
        XCTAssertEqual(shelves.videos.map(\.id), ["v527", "v526"])
        XCTAssertEqual(shelves.weeks.map(\.id), ["kw49", "kw48"])
        XCTAssertTrue(shelves.continueWatching.isEmpty)
        XCTAssertNil(MediathekShelves(episodes: [], progress: [:]).hero)
    }

    /// Weiterschauen: started and not finished, the last watched first (on any device, by the
    /// synced time); entries kept before sync existed follow in the route's order.
    func testContinueWatchingIsStartedUnfinishedNewestFirst() throws {
        let list = try ["a", "b", "c", "d", "e", "f"].map { try episode($0) }
        let progress = [
            "a": entry(2),                          // under 5 s: not started
            "b": entry(300, at: 1_000),
            "c": entry(0, finished: true, at: 9_000), // watched
            "d": entry(120, at: 5_000),
            "e": entry(60),                         // started, no time
            "f": entry(90),                         // started, no time
        ]
        let shelves = MediathekShelves(episodes: list, progress: progress)
        XCTAssertEqual(shelves.continueWatching.map(\.id), ["d", "b", "e", "f"])
    }

    /// The hero's words: "Neu" until it is watched anywhere, the show by kind, the line under the
    /// title, and "Weiter ab" once started.
    func testHeroWords() throws {
        let video = try episode("v", number: 527)
        let week = try episode("kw", podcast: true, week: 49, duration: nil)
        XCTAssertEqual(MediathekShelves.kicker(video, entry: nil), "Neu · Gewusst wie")
        XCTAssertEqual(MediathekShelves.kicker(week, entry: nil), "Neu · Kalenderwochen")
        XCTAssertEqual(MediathekShelves.kicker(video, entry: entry(1)), "Gewusst wie")
        XCTAssertTrue(MediathekShelves.meta(video).hasPrefix("Folge 527 · "), MediathekShelves.meta(video))
        XCTAssertTrue(MediathekShelves.meta(video).hasSuffix(" · 25:32"), MediathekShelves.meta(video))
        XCTAssertTrue(MediathekShelves.meta(week).hasPrefix("KW 49/2026 · "), MediathekShelves.meta(week))
        XCTAssertEqual(MediathekShelves.playLabel(video, entry: nil), "Abspielen")
        XCTAssertEqual(MediathekShelves.playLabel(video, entry: entry(3)), "Abspielen")
        XCTAssertEqual(MediathekShelves.playLabel(video, entry: entry(372, of: 1532)), "Weiter ab 6:12")
        XCTAssertEqual(MediathekShelves.playLabel(video, entry: entry(0, finished: true)), "Abspielen")
    }
}
