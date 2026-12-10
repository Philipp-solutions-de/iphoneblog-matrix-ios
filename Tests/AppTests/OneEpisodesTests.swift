import AVFoundation
import XCTest
@testable import iphoneblog

/// The #one hub's data: the route's answer, the file choice, captions, progress
/// (spec-ios.md "Data", "Player", "Progress").
@MainActor
final class OneEpisodesTests: XCTestCase {
    private func episode(files: [(height: Int?, list: Bool, name: String)]) throws -> Episode {
        let list = files.map { #"{"url":"https://x.de/v/\#($0.name)","width":null,"height":\#($0.height.map(String.init) ?? "null"),"mime":"video/mp4","bytes":null,"list":\#($0.list)}"# }
        let json = #"{"post_id":1,"number":null,"title":"T","published":"2026-11-17T06:00:00Z","duration_s":null,"video_id":"v","poster":null,"link":null,"notes_html":null,"manifest":null,"files":[\#(list.joined(separator: ","))],"captions":[]}"#
        return try JSONDecoder().decode(Episode.self, from: Data(json.utf8))
    }

    /// Every way the route can come back empty says so in the hub (Thorsten 2026-11-28: "#one
    /// shows only Räume"); while loading, and with episodes, no notice.
    func testEmptyOrFailedListHasANotice() async {
        for (error, words) in [(EpisodesError.notMember, "#one-Mitglieder"), (.signedOut, "Anmeldung"),
                               (.unavailable, "nicht erreichbar"), (.failed, "nicht erreichbar")] {
            let model = EpisodesModel(source: FailingEpisodesSource(error: error))
            XCTAssertNil(model.notice, "a notice before loading")
            await model.load()
            XCTAssertTrue(model.notice?.contains(words) == true, "\(error): \(model.notice ?? "nil")")
        }
        let fixture = EpisodesModel(source: FixtureEpisodesSource(localVideo: false))
        await fixture.load()
        XCTAssertNil(fixture.notice)
    }

    /// The server's own words never reach the screen (#316): beta's WordPress answered 404
    /// `rest_no_route` with "No route was found matching the URL and request method.", and the
    /// hub showed it. A 404, a 500 and a dropped network say our German words; a 401 and a 403
    /// their own German reason. WordPress's text stays for the log.
    func testServerTextIsNeverShown() async {
        let english = "No route was found matching the URL and request method."
        let cases: [(EpisodesSource, String)] = [
            (FailingEpisodesSource(error: .unavailable, message: english), "#one ist gerade nicht erreichbar."),
            (FailingEpisodesSource(error: .failed, message: "Internal Server Error"), "#one ist gerade nicht erreichbar."),
            (FailingEpisodesSource(error: .signedOut, message: "Expired token"),
             "Deine Anmeldung gilt für die Videos nicht mehr. Melde dich in Ich ab und wieder an."),
            (FailingEpisodesSource(error: .notMember, message: "Zu diesem Chat-Namen gibt es kein Konto."),
             "Die Videos gibt es für #one-Mitglieder. Dein Konto wird dafür gerade nicht erkannt."),
            (FailingEpisodesSource(error: .offline), "Keine Verbindung. Die Videos laden, sobald das Netz wieder da ist."),
        ]
        for (source, expected) in cases {
            let model = EpisodesModel(source: source)
            await model.load()
            XCTAssertEqual(model.notice, expected)
        }
        let model = EpisodesModel(source: FailingEpisodesSource(error: .unavailable, message: english))
        await model.load()
        XCTAssertEqual(model.serverMessage, english, "the server's words are kept for the log")
        let body = Data(#"{"code":"rest_no_route","message":"No route was found matching the URL and request method.","data":{"status":404}}"#.utf8)
        XCTAssertEqual(EpisodesRefusal.message(in: body), english)
        XCTAssertNil(EpisodesRefusal.message(in: Data("<html>".utf8)))
    }

    func testFixtureDecodes() async throws {
        let page = try await FixtureEpisodesSource().page(before: nil)
        XCTAssertEqual(page.total, 525)
        XCTAssertEqual(page.next, "2026-11-03T18:30:00Z")
        XCTAssertEqual(page.episodes.map(\.number), [527, nil, 525])
        XCTAssertEqual(page.episodes[0].caption?.lang, "de")
        XCTAssertNil(page.episodes[1].poster)
        XCTAssertEqual(page.episodes[0].dateLabel, "Di., 17. Nov. 2026")
        XCTAssertEqual(page.episodes[0].shortDateLabel, "17. Nov. 2026")
    }

    /// Every episode date carries its year, every week label too (#314): "Mi., 25. Nov. 2026",
    /// "KW 48/2026". A week's year is the ISO week-based year: the week of 29 Dec 2025 is
    /// "KW 1/2026", and week 53 out on 3 Jan 2021 is "KW 53/2020".
    func testDatesAndWeeksCarryTheYear() throws {
        func episode(_ published: String, week: Int? = nil) throws -> Episode {
            try JSONDecoder().decode(Episode.self, from: Data("""
                {"post_id": 1, "title": "T", "published": "\(published)", "video_id": null, "kind": "podcast",
                 "week": \(week.map(String.init) ?? "null"), "files": [], "captions": []}
                """.utf8))
        }
        // This year and last year.
        XCTAssertEqual(try episode("2026-11-25T06:00:00Z").dateLabel, "Mi., 25. Nov. 2026")
        XCTAssertEqual(try episode("2025-01-18T09:00:00Z").dateLabel, "Sa., 18. Jan. 2025")
        XCTAssertEqual(try episode("2025-01-18T09:00:00Z").shortDateLabel, "18. Jan. 2025")
        // Week labels.
        XCTAssertEqual(try episode("2026-11-29T09:00:00Z", week: 48).weekLabel, "KW 48/2026")
        XCTAssertEqual(try episode("2025-12-29T09:00:00Z", week: 1).weekLabel, "KW 1/2026", "the turn of the year")
        XCTAssertEqual(try episode("2025-12-28T09:00:00Z", week: 1).weekLabel, "KW 1/2026", "week 1's podcast out the Sunday before")
        XCTAssertEqual(try episode("2021-01-03T09:00:00Z", week: 53).weekLabel, "KW 53/2020", "week 53 out in January")
        XCTAssertEqual(try episode("2026-01-04T09:00:00Z", week: 1).weekLabel, "KW 1/2026")
        XCTAssertNil(try episode("2026-11-29T09:00:00Z").weekLabel, "no week, no label")
    }

    /// D's badge (Thorsten, 2026-12-06: some podcasts showed only the headphones): the measured
    /// length first, then the route's; none at all means no badge.
    func testTheBadgeLength() throws {
        func episode(_ duration: String) throws -> Episode {
            try JSONDecoder().decode(Episode.self, from: Data("""
                {"post_id": 1, "title": "KW", "published": "2026-12-01T06:00:00Z", "video_id": null,
                 "kind": "podcast", "duration_s": \(duration), "files": [], "captions": []}
                """.utf8))
        }
        let played = PlaybackProgress.Entry(position: 10, duration: 2710, finished: false, at: nil)
        let unmeasured = PlaybackProgress.Entry(position: 0, duration: 0, finished: false, at: nil)
        XCTAssertNil(EpisodeCard.length(try episode("null"), nil), "no length: no badge")
        XCTAssertNil(EpisodeCard.length(try episode("null"), unmeasured))
        XCTAssertEqual(EpisodeCard.length(try episode("null"), played), 2710, "the measured length fills the gap")
        XCTAssertEqual(EpisodeCard.length(try episode("3120"), nil), 3120)
        XCTAssertEqual(EpisodeCard.length(try episode("3120"), unmeasured), 3120, "an entry without a length does not hide the route's")
    }

    /// The cover flow's caption (design D, 2026-12-06): "KW 48" stands above the title, so the
    /// title drops its "Kalenderwoche 48:".
    func testTheTitleDropsItsWeek() throws {
        func episode(_ title: String) throws -> Episode {
            try JSONDecoder().decode(Episode.self, from: Data("""
                {"post_id": 1, "title": "\(title)", "published": "2026-12-01T06:00:00Z", "video_id": null,
                 "kind": "podcast", "files": [], "captions": []}
                """.utf8))
        }
        XCTAssertEqual(try episode("Kalenderwoche 48: Black Friday und iOS 27.2").titleWithoutWeek, "Black Friday und iOS 27.2")
        XCTAssertEqual(try episode("Kalenderwoche 49:„Porch Pirates“").titleWithoutWeek, "„Porch Pirates“")
        XCTAssertEqual(try episode("Fokus-Modi, die wirklich helfen").titleWithoutWeek, "Fokus-Modi, die wirklich helfen")
        XCTAssertEqual(try episode("Kalenderwoche 49:").titleWithoutWeek, "Kalenderwoche 49:", "nothing left: keep the title")
    }

    /// A Kalenderwochen podcast (Thorsten, 2026-12-04): audio by `kind`, or by audio files alone.
    func testAPodcastIsAudio() async throws {
        let page = try await FixtureEpisodesSource(podcast: true).page(before: nil)
        let podcast = try XCTUnwrap(page.episodes.first)
        XCTAssertTrue(podcast.isAudio)
        XCTAssertEqual(podcast.kindLabel, "KW 49/2026", "no \"Podcast\" on screen")
        XCTAssertEqual(podcast.spokenKindLabel, "Podcast · KW 49/2026", "VoiceOver says what it is")
        XCTAssertEqual(podcast.videoID, "podcast-91400", "a podcast's null video_id becomes a key from its post")
        XCTAssertNotNil(podcast.file(cellular: true), "the sound file is not chosen")
        XCTAssertFalse(page.episodes[1].isAudio)
        XCTAssertEqual(page.episodes[1].kindLabel, "Folge 527")
        let byFiles = try JSONDecoder().decode(Episode.self, from: Data(#"""
            {"post_id": 1, "title": "KW", "published": "2026-12-01T06:00:00Z", "video_id": null,
             "files": [{"url": "https://x/kw.m4a", "mime": "audio/mp4", "list": true}]}
            """#.utf8))
        XCTAssertTrue(byFiles.isAudio)
        XCTAssertNil(byFiles.kindLabel, "no week, no line")
        XCTAssertEqual(byFiles.spokenKindLabel, "Podcast")
        // The route's item, as agreed with chat-web: no kind on videos, "podcast" on podcasts.
        let routed = try JSONDecoder().decode(Episode.self, from: Data(#"""
            {"kind": "podcast", "post_id": 65766, "number": null, "week": 42, "title": "von Stallone bis Castlevania",
             "published": "2026-10-18T09:58:06Z", "duration_s": null, "video_id": null, "poster": null, "link": null,
             "notes_html": "<p>x</p>", "manifest": null, "captions": [], "chapters": null,
             "files": [{"url": "https://x/KW42_2026.mp3", "width": null, "height": null, "mime": "audio/mpeg", "bytes": 11435120, "list": true}]}
            """#.utf8))
        XCTAssertTrue(routed.isAudio)
        XCTAssertEqual(routed.kindLabel, "KW 42/2026")
        XCTAssertEqual(routed.videoID, "podcast-65766")
    }

    /// `sort=popular` (WordPress #408): each entry's `plays_30d`, possibly null, and the page's
    /// `next_offset` instead of a date cursor.
    func testPopularPageDecodes() throws {
        let page = try JSONDecoder().decode(EpisodesPage.self, from: Data(#"""
            {"total": 548, "next": null, "next_offset": 30, "plays": {"from": "2026-11-06", "to": "2026-12-05", "days": 30},
             "episodes": [{"post_id": 65744, "title": "A", "published": "2026-11-17T06:00:00Z", "video_id": "a", "plays_30d": 214},
                          {"post_id": 65745, "title": "B", "published": "2026-11-10T06:00:00Z", "video_id": "b", "plays_30d": null}]}
            """#.utf8))
        XCTAssertEqual(page.total, 548)
        XCTAssertNil(page.next)
        XCTAssertEqual(page.nextOffset, 30)
        XCTAssertEqual(page.episodes.map(\.plays30d), [214, nil])
        let dated = try JSONDecoder().decode(EpisodesPage.self, from: Data(#"{"total": 1, "next": "2026-11-03T18:30:00Z", "episodes": []}"#.utf8))
        XCTAssertNil(dated.nextOffset, "the date list has no offset")
    }

    /// Most played first, a tie newest first; with no plays at all (before the counts reach
    /// beta) the date order, never an empty list.
    func testByPlaysOrder() async throws {
        let page = try await FixtureEpisodesSource().page(before: nil)
        XCTAssertEqual(EpisodesPage.byPlays(page.episodes).map(\.postID), [90876, 91234, 91102])
        let unplayed = try (0..<4).map { i in
            try JSONDecoder().decode(Episode.self, from: Data(#"{"post_id": \#(i), "title": "T", "published": "2026-11-17T06:00:00Z", "video_id": "v\#(i)", "plays_30d": \#(i == 2 ? "null" : "0")}"#.utf8))
        }
        XCTAssertEqual(EpisodesPage.byPlays(unplayed).map(\.postID), [0, 1, 2, 3], "a tie does not keep the date order")
    }

    /// The list by plays pages by offset until `next_offset` is null, apart from the date list.
    func testPopularPagesByOffset() async throws {
        let source = OffsetSource(count: 45, pageSize: 20)
        let model = EpisodesModel(source: source)
        await model.load()
        XCTAssertFalse(model.popularLoaded)
        await model.loadPopular()
        XCTAssertTrue(model.popularLoaded)
        XCTAssertEqual(model.popular.count, 20)
        XCTAssertTrue(model.hasMorePopular)
        await model.loadMorePopular()
        await model.loadMorePopular()
        XCTAssertEqual(model.popular.map(\.postID), Array((0..<45).reversed()), "not most played first, or a page lost")
        XCTAssertFalse(model.hasMorePopular)
        await model.loadMorePopular()
        XCTAssertEqual(model.popular.count, 45, "a page after the last")
        let offsets = await source.offsets
        XCTAssertEqual(offsets, [0, 20, 40])
        XCTAssertEqual(model.episodes.map(\.postID), Array(0..<45), "the date list changed")
    }

    /// A route that refuses `sort=popular`: the loaded date list by its plays, not an empty list.
    func testPopularFallsBackToTheDateList() async {
        let model = EpisodesModel(source: OffsetSource(count: 3, pageSize: 20, refusesPopular: true))
        await model.load()
        await model.loadPopular()
        XCTAssertTrue(model.popularLoaded)
        XCTAssertEqual(model.popular.map(\.postID), [2, 1, 0])
        XCTAssertFalse(model.hasMorePopular)
    }

    func testFileByHeightNeverByName() throws {
        let wifi = try episode(files: [(1080, true, "remux.mp4"), (720, true, "720.mp4"), (2160, true, "2160.mp4"), (360, false, "360.mp4")])
        XCTAssertEqual(wifi.file(cellular: false)?.height, 1080)
        XCTAssertEqual(wifi.file(cellular: true)?.height, 720)
        // Only remux.mp4 listed: it plays, whatever its name.
        let only = try episode(files: [(1080, true, "remux.mp4"), (360, false, "360.mp4")])
        XCTAssertEqual(only.file(cellular: true)?.url.lastPathComponent, "remux.mp4")
        // Nothing at or below the target: the smallest listed above it.
        let big = try episode(files: [(2160, true, "a.mp4"), (1440, true, "b.mp4")])
        XCTAssertEqual(big.file(cellular: false)?.height, 1440)
        XCTAssertNil(try episode(files: [(720, false, "720.mp4")]).file(cellular: false), "an unlisted file plays")
    }

    private func episode(id: Int, folder: String, names: [String]) throws -> Episode {
        let list = names.map { #"{"url":"https://media.x.de/\#(folder)/\#($0)","width":null,"height":720,"mime":"video/mp4","bytes":null,"list":true}"# }
        let json = #"{"post_id":\#(id),"number":null,"title":"T\#(id)","published":"2026-11-17T06:00:00Z","duration_s":null,"video_id":"\#(folder)","poster":null,"link":null,"notes_html":null,"manifest":null,"files":[\#(list.joined(separator: ","))],"captions":[]}"#
        return try JSONDecoder().decode(Episode.self, from: Data(json.utf8))
    }

    /// #241: a public video in the Blog ("24 Tage") played a #one video, because both have a
    /// file called 720.mp4. The folder must match too; the host may differ (a CDN).
    func testABlogVideoMatchesAnEpisodeByFolderAndNameNotByNameAlone() throws {
        let one = try episode(id: 1, folder: "one-532", names: ["720.mp4", "remux.mp4"])
        let other = try episode(id: 2, folder: "one-533", names: ["720.mp4"])
        let episodes = [one, other]
        let advent = try XCTUnwrap(URL(string: "https://media.x.de/24-tage-09/720.mp4"))
        XCTAssertNil(EpisodesModel.episode(playing: advent, in: episodes), "a public video is no #one episode")
        let cdn = try XCTUnwrap(URL(string: "https://cdn.example/one-533/720.mp4?t=1"))
        XCTAssertEqual(EpisodesModel.episode(playing: cdn, in: episodes)?.postID, 2, "the same folder from another host")
        let bare = try XCTUnwrap(URL(string: "https://media.x.de/720.mp4"))
        XCTAssertNil(EpisodesModel.episode(playing: bare, in: episodes), "a name alone matches nothing")
        let twice = try episode(id: 3, folder: "one-533", names: ["720.mp4"])
        XCTAssertNil(EpisodesModel.episode(playing: cdn, in: episodes + [twice]), "two episodes with the file: none")
    }

    func testDuration() {
        XCTAssertEqual(Episode.duration(372), "6:12")
        XCTAssertEqual(Episode.duration(9), "0:09")
        XCTAssertEqual(Episode.duration(3725), "1:02:05")
    }

    func testWebVTT() {
        let vtt = WebVTT("""
        WEBVTT

        1
        00:00:01.000 --> 00:00:03.500 align:center
        <v Alex>Hallo <i>du</i> &amp; ich</v>

        00:04.000 --> 00:06.000
        Zweite
        Zeile
        """)
        XCTAssertEqual(vtt.cues.count, 2)
        XCTAssertEqual(vtt.cue(at: 2)?.text, "Hallo du & ich")
        XCTAssertNil(vtt.cue(at: 3.6))
        XCTAssertEqual(vtt.cue(at: 5)?.text, "Zweite\nZeile")
    }

    func testProgressLabels() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "OneEpisodesTests"))
        defaults.removePersistentDomain(forName: "OneEpisodesTests")
        let progress = PlaybackProgress(defaults: defaults)
        XCTAssertNil(progress.label("v"))
        progress.record("v", position: 372, duration: 1532)
        XCTAssertEqual(progress.label("v"), "Weiter ab 6:12")
        progress.record("v", position: 1460, duration: 1532) // 95.3 %
        XCTAssertEqual(progress.label("v"), "Gesehen")
        // Kept across instances (a relaunch).
        XCTAssertEqual(PlaybackProgress(defaults: defaults).label("v"), "Gesehen")
    }

    /// The cover flow's click is quiet on silent (Kyrios, #bugs 2026-12-05): a video had left the
    /// session in .playback, which ignores the silent switch; a click puts .ambient back.
    @MainActor
    func testTheClickPutsTheAmbientSessionBack() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .moviePlayback)
        // The click's session step, without the engine: on a loaded CI Mac the simulator's
        // audio server deadlocked the engine ("RPC timeout. Apparently deadlocked").
        PickerClick.takeAmbient(session, stopping: nil)
        XCTAssertEqual(session.category, .ambient)
        XCTAssertTrue(session.categoryOptions.contains(.mixWithOthers), "the click's session must mix with other apps")
    }

    /// Opening the app must not pause other apps' audio (#276): iOS's default .soloAmbient is
    /// exclusive; the app's default is .ambient mixed with others, set at launch.
    @MainActor
    func testTheAppsDefaultSessionMixesWithOtherApps() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.soloAmbient)
        XCTAssertFalse(PickerClick.isMixable(session))
        PickerClick.mixable(session)
        XCTAssertEqual(session.category, .ambient)
        XCTAssertTrue(session.categoryOptions.contains(.mixWithOthers))
        // Plain .ambient without the option counts as not yet mixable, and is fixed too.
        try session.setCategory(.ambient)
        PickerClick.takeAmbient(session, stopping: nil)
        XCTAssertTrue(PickerClick.isMixable(session))
    }
}

/// A route of `count` episodes, newest first by post ID 0…, the higher the ID the more played,
/// answering `sort=popular` in pages of `pageSize` by offset.
private actor OffsetSource: EpisodesSource {
    let all: [Episode]
    let pageSize: Int
    let refusesPopular: Bool
    private(set) var offsets: [Int] = []

    init(count: Int, pageSize: Int, refusesPopular: Bool = false) {
        all = (0..<count).map { i in
            try! JSONDecoder().decode(Episode.self, from: Data(#"{"post_id": \#(i), "title": "T\#(i)", "published": "2026-11-17T06:00:00Z", "video_id": "v\#(i)", "plays_30d": \#(i)}"#.utf8))
        }
        self.pageSize = pageSize
        self.refusesPopular = refusesPopular
    }

    func page(before: String?) async throws -> EpisodesPage { EpisodesPage(total: all.count, next: nil, episodes: all) }

    func popularPage(offset: Int) async throws -> EpisodesPage {
        if refusesPopular { throw EpisodesRefusal(kind: .failed, message: "sort ist new oder popular.") }
        offsets.append(offset)
        let sorted = Array(all.reversed()), end = min(offset + pageSize, sorted.count)
        return EpisodesPage(total: all.count, next: nil, episodes: Array(sorted[offset..<end]), nextOffset: end < sorted.count ? end : nil)
    }
}
