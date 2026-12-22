import SwiftUI
import XCTest
@testable import iphoneblog

/// The iPad's Mediathek (design B, Thorsten 2026-12-06): what its hero and shelves hold. When it
/// shows: LayoutModeTests.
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

    /// The Videos shelf shows the trending answer exactly as the server sent it: no filter (an
    /// audio entry stays), no sort. Without an answer it is the newest videos (#341).
    func testVideosShelfTakesTheTrendingOrderAsItComes() throws {
        let list = [try episode("kw49", podcast: true, week: 49), try episode("v527", number: 527),
                    try episode("v526", number: 526), try episode("v525", number: 525)]
        let trending = [try episode("v525", number: 525), try episode("kw49", podcast: true, week: 49), try episode("v527", number: 527)]
        XCTAssertEqual(MediathekShelves(episodes: list, progress: [:], trending: trending).videos.map(\.id), ["v525", "kw49", "v527"])
        XCTAssertEqual(MediathekShelves(episodes: list, progress: [:], trending: nil).videos.map(\.id), ["v527", "v526", "v525"])
        let shelves = MediathekShelves(episodes: list, progress: [:], trending: trending)
        XCTAssertEqual(shelves.hero?.id, "kw49", "the hero stays the newest")
        XCTAssertEqual(shelves.weeks.map(\.id), ["kw49"])
    }

    /// The model keeps the server's trending page, and a failed request leaves the shelf on the
    /// newest videos.
    func testTrendingLoadsAndAFailureFallsBack() async throws {
        let list = [try episode("v527", number: 527), try episode("v526", number: 526)]
        let model = EpisodesModel(source: TrendingSource(list: list, trending: [list[1], list[0]]))
        await model.load()
        await model.loadTrending()
        XCTAssertEqual(model.trending?.map(\.id), ["v526", "v527"])
        let failing = EpisodesModel(source: TrendingSource(list: list, trending: nil))
        await failing.load()
        await failing.loadTrending()
        XCTAssertNil(failing.trending)
        XCTAssertEqual(MediathekShelves(episodes: failing.episodes, progress: [:], trending: failing.trending).videos.map(\.id), ["v527", "v526"])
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

    /// Where the hero's button needs two lines (ios#448): "Weiter ab" over the time; "Abspielen"
    /// stays one.
    func testPlayLabelSplitsBeforeTheTime() throws {
        let lines = try XCTUnwrap(MediathekShelves.playLines("Weiter ab 1:02:12"))
        XCTAssertEqual(lines.0, "Weiter ab")
        XCTAssertEqual(lines.1, "1:02:12")
        XCTAssertNil(MediathekShelves.playLines("Abspielen"))
    }

    /// The carousel plays the video most in view, never a Kalenderwoche, and none half off screen.
    func testCarouselPlaysTheVideoWhollyInView() throws {
        let list = [try episode("kw49", podcast: true, week: 49), try episode("v527"), try episode("v526")]
        let preview = CarouselPreview()
        XCTAssertNil(preview.playing(in: list, now: nil))
        preview.shown = [list[0].id: 1, list[1].id: CarouselPreview.whole(0.6)]
        XCTAssertNil(preview.playing(in: list, now: nil), "a podcast and half a video")
        preview.shown = [list[1].id: CarouselPreview.whole(0.99), list[2].id: CarouselPreview.whole(1)]
        XCTAssertEqual(preview.playing(in: list, now: nil), list[2].id)
        XCTAssertNil(preview.playing(in: [list[0]], now: list[2].id), "a video no longer in the list")
    }

    /// While the row moves only the video it lands on starts, once wholly in view; one still in
    /// view goes on, one that leaves stops, and under the finger none starts (hub#155).
    func testCarouselStartsOnlyTheVideoItLandsOn() throws {
        let list = [try episode("v527"), try episode("v526"), try episode("v525")]
        let preview = CarouselPreview()
        preview.shown = [list[0].id: 1]
        preview.row = .held
        XCTAssertEqual(preview.playing(in: list, now: list[0].id), list[0].id, "still wholly in view")
        XCTAssertNil(preview.playing(in: list, now: nil), "none starts under the finger")
        preview.row = .gliding
        preview.landing = list[2].id
        preview.shown = [list[0].id: CarouselPreview.whole(0.9), list[1].id: 1]
        XCTAssertNil(preview.playing(in: list, now: list[0].id), "one that only passes")
        preview.shown = [list[1].id: 0, list[2].id: CarouselPreview.whole(0.99)]
        XCTAssertEqual(preview.playing(in: list, now: nil), list[2].id, "before the row rests")
        preview.shown = [list[1].id: 1]
        preview.row = .resting
        XCTAssertEqual(preview.playing(in: list, now: nil), list[1].id, "at rest what is in view counts")
    }

    /// Where the row lands names the card that starts there, or the nearest one.
    func testLandingCard() {
        let starts: [(id: Episode.ID, x: CGFloat)] = [("kw49", 0), ("v527", 424), ("v526", 1167)]
        XCTAssertEqual(CarouselPreview.card(at: 0, starts: starts), "kw49")
        XCTAssertEqual(CarouselPreview.card(at: 424, starts: starts), "v527")
        XCTAssertEqual(CarouselPreview.card(at: 1100, starts: starts), "v526")
        XCTAssertNil(CarouselPreview.card(at: 0, starts: []))
    }

    /// The share changes nothing until a card is nearly wholly in view, so the frames of a swipe
    /// cause no work (hub#155).
    func testOnlyACardWhollyInViewCounts() {
        XCTAssertEqual(CarouselPreview.whole(0.3), 0)
        XCTAssertEqual(CarouselPreview.whole(0.98), 0)
        XCTAssertEqual(CarouselPreview.whole(0.99), 0.99)
    }

    /// The hero's full picture keeps its size, and a larger one is cut down to what a card can show.
    func testHeroPictureSize() throws {
        func png(_ width: CGFloat, _ height: CGFloat) throws -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
                .image { $0.fill(CGRect(x: 0, y: 0, width: width, height: height)) }.pngData())
        }
        XCTAssertEqual(HeroPosters.decode(try png(1250, 703))?.size, CGSize(width: 1250, height: 703))
        XCTAssertEqual(HeroPosters.decode(try png(4096, 2304))?.size, CGSize(width: 2048, height: 1152))
        XCTAssertNil(HeroPosters.decode(Data("nope".utf8)))
    }
}

/// A route with a fixed list and trending page; nil trending fails as a WordPress without it.
private struct TrendingSource: EpisodesSource {
    let list: [Episode]
    let trending: [Episode]?
    func page(before: String?) async throws -> EpisodesPage { EpisodesPage(total: list.count, next: nil, episodes: list) }
    func trendingVideos() async throws -> EpisodesPage {
        guard let trending else { throw EpisodesError.unavailable }
        return EpisodesPage(total: trending.count, next: nil, episodes: trending)
    }
}
