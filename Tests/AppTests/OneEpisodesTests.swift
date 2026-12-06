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
                               (.unavailable, "nicht erreichbar"), (.failed, "nicht laden")] {
            let model = EpisodesModel(source: FailingEpisodesSource(error: error))
            XCTAssertNil(model.notice, "a notice before loading")
            await model.load()
            XCTAssertTrue(model.notice?.contains(words) == true, "\(error): \(model.notice ?? "nil")")
        }
        let fixture = EpisodesModel(source: FixtureEpisodesSource(localVideo: false))
        await fixture.load()
        XCTAssertNil(fixture.notice)
    }

    /// WordPress's own reason replaces the generic words, so a screenshot names the check
    /// that refused (beta answered 403 to every member, builds 220 to 352).
    func testWordPressReasonIsShown() async {
        let model = EpisodesModel(source: FailingEpisodesSource(error: .notMember, message: "Zu diesem Chat-Namen gibt es kein Konto."))
        await model.load()
        XCTAssertEqual(model.notice, "Zu diesem Chat-Namen gibt es kein Konto.")
        XCTAssertEqual(EpisodesRefusal.message(in: Data(#"{"code":"one_episodes_member","message":"Die Folgen gibt es für #one-Mitglieder.","data":{"status":403}}"#.utf8)),
                       "Die Folgen gibt es für #one-Mitglieder.")
        XCTAssertNil(EpisodesRefusal.message(in: Data("<html>".utf8)))
    }

    func testFixtureDecodes() async throws {
        let page = try await FixtureEpisodesSource().page(before: nil)
        XCTAssertEqual(page.total, 525)
        XCTAssertEqual(page.next, "2026-11-03T18:30:00Z")
        XCTAssertEqual(page.episodes.map(\.number), [527, nil, 525])
        XCTAssertEqual(page.episodes[0].caption?.lang, "de")
        XCTAssertNil(page.episodes[1].poster)
        XCTAssertEqual(page.episodes[0].dateLabel, "Di., 17. Nov.")
        XCTAssertEqual(page.episodes[0].shortDateLabel, "17. Nov.")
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
        XCTAssertEqual(podcast.kindLabel, "Podcast · KW 49")
        XCTAssertEqual(podcast.videoID, "podcast-91400", "a podcast's null video_id becomes a key from its post")
        XCTAssertNotNil(podcast.file(cellular: true), "the sound file is not chosen")
        XCTAssertFalse(page.episodes[1].isAudio)
        XCTAssertEqual(page.episodes[1].kindLabel, "Folge 527")
        let byFiles = try JSONDecoder().decode(Episode.self, from: Data(#"""
            {"post_id": 1, "title": "KW", "published": "2026-12-01T06:00:00Z", "video_id": null,
             "files": [{"url": "https://x/kw.m4a", "mime": "audio/mp4", "list": true}]}
            """#.utf8))
        XCTAssertTrue(byFiles.isAudio)
        XCTAssertEqual(byFiles.kindLabel, "Podcast")
        // The route's item, as agreed with chat-web: no kind on videos, "podcast" on podcasts.
        let routed = try JSONDecoder().decode(Episode.self, from: Data(#"""
            {"kind": "podcast", "post_id": 65766, "number": null, "week": 42, "title": "von Stallone bis Castlevania",
             "published": "2026-10-18T09:58:06Z", "duration_s": null, "video_id": null, "poster": null, "link": null,
             "notes_html": "<p>x</p>", "manifest": null, "captions": [], "chapters": null,
             "files": [{"url": "https://x/KW42_2026.mp3", "width": null, "height": null, "mime": "audio/mpeg", "bytes": 11435120, "list": true}]}
            """#.utf8))
        XCTAssertTrue(routed.isAudio)
        XCTAssertEqual(routed.kindLabel, "Podcast · KW 42")
        XCTAssertEqual(routed.videoID, "podcast-65766")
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
        PickerClick.shared.play()
        // The click sets the session on its own queue, off the main thread (the first-swipe
        // hitch, 7bc9773), so the category changes a moment later.
        let deadline = Date().addingTimeInterval(3)
        while session.category != .ambient, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(session.category, .ambient)
    }
}
