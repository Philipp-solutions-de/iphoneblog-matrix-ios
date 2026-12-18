import XCTest
@testable import iphoneblog

/// The episode's words on every screen (ios#394): the line under the title, the length, "Weiter
/// ab" and the card's VoiceOver label. Pinned before they moved into `Episode` and
/// `PlaybackProgress.Entry`, so the screens say exactly what they said before.
@MainActor
final class EpisodeLabelsTests: XCTestCase {
    private func episode(_ id: String = "v", number: Int? = 527, podcast: Bool = false, week: Int? = nil,
                         published: String? = "2026-11-14T06:00:00Z", duration: Int? = 1532) throws -> Episode {
        let kind = podcast ? #""podcast""# : "null"
        let date = "\"\(published ?? "")\"" // the route always sends one; "" has no date
        let json = #"{"post_id":1,"number":\#(number.map(String.init) ?? "null"),"title":"T \#(id)","published":\#(date),"duration_s":\#(duration.map(String.init) ?? "null"),"video_id":"\#(id)","poster":null,"link":null,"notes_html":null,"manifest":null,"files":[],"captions":[],"kind":\#(kind),"week":\#(week.map(String.init) ?? "null")}"#
        return try JSONDecoder().decode(Episode.self, from: Data(json.utf8))
    }

    private func entry(_ position: Double, of duration: Double = 1000, finished: Bool = false) -> PlaybackProgress.Entry {
        PlaybackProgress.Entry(position: position, duration: duration, finished: finished, at: nil)
    }

    // MARK: "Folge · Datum · Länge"

    /// The Mediathek's hero: the kind, the date, the route's length; never the length played.
    func testMediathekMetaLine() throws {
        let video = try episode()
        let date = video.dateLabel
        XCTAssertFalse(date.isEmpty)
        XCTAssertEqual(MediathekShelves.meta(video), "Folge 527 · \(date) · 25:32")
        XCTAssertEqual(MediathekShelves.meta(try episode(duration: nil)), "Folge 527 · \(date)")
        XCTAssertEqual(MediathekShelves.meta(try episode(published: nil)), "Folge 527 · 25:32")
        XCTAssertEqual(MediathekShelves.meta(try episode(number: nil, published: nil, duration: nil)), "")
        let week = try episode("kw", number: nil, podcast: true, week: 49, duration: nil)
        XCTAssertEqual(MediathekShelves.meta(week), "\(week.weekLabel!) · \(week.dateLabel)")
        XCTAssertEqual(MediathekShelves.meta(try episode(duration: 0)), "Folge 527 · \(date) · 0:00",
                       "the hero showed a length of 0 as 0:00")
    }

    /// The shared line: the kind, the date and a length, each left out when empty.
    func testMetaLine() throws {
        let video = try episode()
        let date = video.dateLabel
        XCTAssertEqual(video.metaLine(length: 1532), "Folge 527 · \(date) · 25:32")
        XCTAssertEqual(video.metaLine(length: nil), "Folge 527 · \(date)")
        XCTAssertEqual(try episode(published: nil).metaLine(length: 372), "Folge 527 · 6:12")
        XCTAssertEqual(try episode(number: nil, published: nil).metaLine(length: nil), "")
        let week = try episode("kw", number: nil, podcast: true, week: 49)
        XCTAssertEqual(week.metaLine(length: nil), "\(week.weekLabel!) · \(week.dateLabel)")
    }

    /// The video page's length: the player's once known, else the last playback's, else the
    /// route's; nothing when none is above zero.
    func testPageLength() throws {
        let video = try episode()
        XCTAssertEqual(video.length(player: 600, entry: entry(10, of: 900)), 600)
        XCTAssertEqual(video.length(player: 0, entry: entry(10, of: 900)), 900)
        XCTAssertEqual(video.length(player: 0, entry: nil), 1532)
        XCTAssertNil(try episode(duration: nil).length(player: 0, entry: nil))
        XCTAssertNil(video.length(player: 0, entry: entry(0, of: 0)),
                     "an entry that never measured the length still wins over the route's, as before")
        XCTAssertNil(try episode(duration: 0).length(player: 0, entry: nil))
    }

    /// The card's length: the last playback's, else the route's (no player there).
    func testCardLength() throws {
        let video = try episode()
        XCTAssertEqual(video.length(entry: entry(10, of: 900)), 900)
        XCTAssertEqual(video.length(entry: nil), 1532)
        XCTAssertNil(video.length(entry: entry(0, of: 0)))
        XCTAssertNil(try episode(duration: nil).length(entry: nil))
    }

    // MARK: "Weiter ab"

    func testResumeLabel() {
        XCTAssertNil(entry(3).resumeLabel, "before the first five seconds")
        XCTAssertEqual(entry(372, of: 1532).resumeLabel, "Weiter ab 6:12")
        XCTAssertNil(entry(1500, of: 1532, finished: true).resumeLabel, "watched: no resume")
    }

    func testMediathekPlayLabel() throws {
        let video = try episode()
        XCTAssertEqual(MediathekShelves.playLabel(video, entry: nil), "Abspielen")
        XCTAssertEqual(MediathekShelves.playLabel(video, entry: entry(3)), "Abspielen")
        XCTAssertEqual(MediathekShelves.playLabel(video, entry: entry(372, of: 1532)), "Weiter ab 6:12")
        XCTAssertEqual(MediathekShelves.playLabel(video, entry: entry(1500, finished: true)), "Abspielen")
    }

    func testProgressLabel() {
        let defaults = UserDefaults(suiteName: "EpisodeLabelsTests")!
        defaults.removePersistentDomain(forName: "EpisodeLabelsTests")
        let progress = PlaybackProgress(defaults: defaults)
        XCTAssertNil(progress.label("v"))
        progress.record("v", position: 3, duration: 1532)
        XCTAssertNil(progress.label("v"))
        progress.record("v", position: 372, duration: 1532)
        XCTAssertEqual(progress.label("v"), "Weiter ab 6:12")
        progress.record("v", position: 1500, duration: 1532)
        XCTAssertEqual(progress.label("v"), "Gesehen")
        defaults.removePersistentDomain(forName: "EpisodeLabelsTests")
    }

    // MARK: The cover flow card

    /// What VoiceOver reads for a card: kind, title, then "Weiter ab", "Gesehen" or the date, then
    /// the length (the last playback's, else the route's).
    func testCardLabel() throws {
        let video = try episode()
        let date = video.dateLabel
        XCTAssertEqual(EpisodeCard.label(video, nil), "Folge 527, T v, \(date) · 25:32")
        XCTAssertEqual(EpisodeCard.label(video, entry(372, of: 1600)), "Folge 527, T v, Weiter ab 6:12 · 26:40")
        XCTAssertEqual(EpisodeCard.label(video, entry(1500, of: 1532, finished: true)), "Folge 527, T v, Gesehen · 25:32")
        XCTAssertEqual(EpisodeCard.label(video, entry(3, of: 1532)), "Folge 527, T v, \(date) · 25:32")
        XCTAssertEqual(EpisodeCard.label(try episode(published: nil, duration: nil), nil), "Folge 527, T v")
        let week = try episode("kw", number: nil, podcast: true, week: 49, duration: 3725)
        XCTAssertEqual(EpisodeCard.label(week, nil), "Podcast · \(week.weekLabel!), T kw, \(week.dateLabel) · 1:02:05")
    }
}
