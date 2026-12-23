import XCTest
@testable import iphoneblog

/// #one episodes play only after the server has confirmed access in this session: the kept page
/// shows at once, but nothing in it starts until `load()` got the list from the route.
@MainActor
final class OnePlaybackConfirmationTests: XCTestCase {
    private var source: KeptPageSource!
    private var model: EpisodesModel!

    override func setUp() async throws {
        let kept = try await FixtureEpisodesSource().page(before: nil)
        source = KeptPageSource(kept: kept, route: FixtureEpisodesSource())
        model = EpisodesModel(source: source)
    }

    override func tearDown() async throws {
        EpisodePlayers.shared.stopAll()
        model = nil
        source = nil
    }

    private func progress() throws -> PlaybackProgress {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "OnePlaybackConfirmationTests"))
        defaults.removePersistentDomain(forName: "OnePlaybackConfirmationTests")
        return PlaybackProgress(defaults: defaults)
    }

    /// The kept page stands before the route answered, and is not confirmed.
    func testNotConfirmedAtInitWithAKeptPage() {
        XCTAssertFalse(model.episodes.isEmpty, "the kept page does not show at once")
        XCTAssertFalse(model.playbackConfirmed)
        XCTAssertFalse(EpisodePlayGate.shared.confirmed)
        XCTAssertNil(model.notice, "a notice while the route has not answered")
    }

    /// The kept page is usable at once and shows no wait: only playing needs the server's
    /// confirmation. It stood dimmed and dead, with a spinner under it, on every launch until the
    /// website answered (hub#151).
    func testTheKeptPageOpensPagesBeforeTheRouteAnswers() throws {
        XCTAssertFalse(model.waitsForFirstPage, "a wait shows over the kept page")
        XCTAssertTrue(EpisodePlayGate.shared.opensPages, "the kept page's cards are dead until the route answers")
        XCTAssertTrue(EpisodePlayGate.shared.answerPending)
        XCTAssertFalse(EpisodePlayGate.shared.confirmed, "opening a page confirmed playing")
        let episode = try XCTUnwrap(model.episodes.first)
        XCTAssertFalse(EpisodePlayer(episode: episode, progress: try progress()).mayStart, "an unconfirmed episode may start")
    }

    /// Nothing kept: the hub shows its wait until the first answer.
    func testWithoutAKeptPageTheHubWaits() async {
        source.cleared = true
        let first = EpisodesModel(source: source)
        XCTAssertTrue(first.waitsForFirstPage)
        await first.load()
        XCTAssertFalse(first.waitsForFirstPage)
        XCTAssertTrue(first.opensPages)
    }

    /// After a load that failed the cards wait for a later one that confirms, as before.
    func testAFailedLoadClosesThePagesUntilConfirmed() async {
        source.route = FailingEpisodesSource(error: .offline)
        await model.load()
        XCTAssertFalse(EpisodePlayGate.shared.opensPages)
        XCTAssertFalse(EpisodePlayGate.shared.answerPending, "a spinner although the route has failed")
        source.route = FixtureEpisodesSource()
        await model.load()
        XCTAssertTrue(EpisodePlayGate.shared.opensPages)
    }

    func testConfirmedAfterTheRouteAnswered() async {
        await model.load()
        XCTAssertTrue(model.playbackConfirmed)
        XCTAssertTrue(EpisodePlayGate.shared.confirmed)
        XCTAssertNil(model.notice)
    }

    /// A refusal clears the list and the confirmation.
    func testNotConfirmedAfterARefusal() async {
        await model.load()
        for error in [EpisodesError.notMember, .signedOut] {
            source.cleared = false
            source.route = FailingEpisodesSource(error: error)
            await model.load()
            XCTAssertFalse(model.playbackConfirmed, "\(error)")
            XCTAssertTrue(model.episodes.isEmpty, "\(error): the kept list stays")
            XCTAssertTrue(source.cleared, "\(error): the kept page stays on disk")
            source.route = FixtureEpisodesSource()
            await model.load()
        }
    }

    /// No network, a failure or no route: the kept list stays on screen, the notice says why, and
    /// nothing in it plays (fail closed), also after an earlier confirmation.
    func testNotConfirmedWhenOfflineOrFailing() async {
        for error in [EpisodesError.offline, .failed, .unavailable] {
            source.route = FailingEpisodesSource(error: error)
            await model.load()
            XCTAssertFalse(model.playbackConfirmed, "\(error) before any confirmation")
            XCTAssertFalse(model.episodes.isEmpty, "\(error): the kept list went")
            XCTAssertNotNil(model.notice, "\(error): no notice over the kept list")
            source.route = FixtureEpisodesSource()
            await model.load()
            XCTAssertTrue(model.playbackConfirmed)
            source.route = FailingEpisodesSource(error: error)
            await model.load()
            XCTAssertFalse(model.playbackConfirmed, "\(error) after a confirmation")
        }
    }

    /// The player's start method refuses an episode while unconfirmed; an article's card video
    /// is no episode and may start.
    func testThePlayStartIsRefusedWhileUnconfirmed() async throws {
        let episode = try XCTUnwrap(model.episodes.first)
        let player = EpisodePlayer(episode: episode, progress: try progress())
        XCTAssertFalse(player.mayStart)
        XCTAssertFalse(player.play())
        XCTAssertFalse(player.play(from: 30))
        player.togglePlay()
        XCTAssertFalse(player.started, "an unconfirmed episode started")
        let card = EpisodePlayer(videoID: "card", durationS: 10, captions: nil, progress: try progress()) { nil }
        XCTAssertTrue(card.mayStart)
        await model.load()
        XCTAssertTrue(player.mayStart)
    }

    /// A refusal while an episode is held stops it and lets the player go.
    func testARefusalStopsTheEpisodes() async throws {
        await model.load()
        let episode = try XCTUnwrap(model.episodes.first)
        let held = EpisodePlayers.shared.player(for: episode)
        XCTAssertTrue(EpisodePlayers.shared.player(for: episode) === held)
        source.route = FailingEpisodesSource(error: .notMember)
        await model.load()
        XCTAssertFalse(EpisodePlayers.shared.player(for: episode) === held, "the refused episode's player stayed")
        XCTAssertNil(EpisodePlayers.shared.nowPlaying)
    }

    /// A refusal forgets the list by plays too: Videos sorted by plays shows no #one episode to
    /// an account without access (#264).
    func testARefusalForgetsTheListByPlays() async {
        await model.load()
        await model.loadPopular()
        XCTAssertFalse(model.popular.isEmpty, "no list by plays to forget")
        source.route = FailingEpisodesSource(error: .notMember)
        await model.load()
        XCTAssertTrue(model.popular.isEmpty, "the list by plays stayed after a refusal")
        XCTAssertFalse(model.hasMorePopular)
    }

    /// The list by plays refused on its own (the date list came before): the same as a refused
    /// date list, never the kept episodes by their plays (#264).
    func testARefusedListByPlaysForgetsEverything() async {
        await model.load()
        source.route = FailingEpisodesSource(error: .notMember)
        await model.loadPopular()
        XCTAssertTrue(model.popular.isEmpty, "the kept episodes show by plays after a refusal")
        XCTAssertTrue(model.episodes.isEmpty, "the date list stayed after a refusal")
        XCTAssertEqual(model.error, .notMember)
        XCTAssertFalse(model.playbackConfirmed)
        XCTAssertTrue(model.popularLoaded)
    }

    /// A refusal tells the app, which closes an episode page that is open (#264).
    func testARefusalIsReported() async {
        var reported = 0
        EpisodesModel.onRefusal = { reported += 1 }
        defer { EpisodesModel.onRefusal = nil }
        await model.load()
        XCTAssertEqual(reported, 0)
        source.route = FailingEpisodesSource(error: .offline)
        await model.load()
        XCTAssertEqual(reported, 0, "no network is no refusal")
        source.route = FailingEpisodesSource(error: .notMember)
        await model.load()
        XCTAssertEqual(reported, 1)
    }

    /// Back in front: at most one load a minute.
    func testTheForegroundLoadsAtMostOnceAMinute() async {
        await model.load()
        XCTAssertEqual(source.loads, 1)
        await model.loadOnForeground(now: .now.addingTimeInterval(30))
        XCTAssertEqual(source.loads, 1, "loaded again within a minute")
        source.route = FailingEpisodesSource(error: .notMember)
        await model.loadOnForeground(now: .now.addingTimeInterval(EpisodesModel.foregroundInterval + 1))
        XCTAssertEqual(source.loads, 2)
        XCTAssertFalse(model.playbackConfirmed)
    }
}

/// The first page kept on disk, and a route the test swaps.
private final class KeptPageSource: EpisodesSource, @unchecked Sendable {
    let kept: EpisodesPage
    var route: EpisodesSource
    var cleared = false
    private(set) var loads = 0

    init(kept: EpisodesPage, route: EpisodesSource) {
        self.kept = kept
        self.route = route
    }

    func page(before: String?) async throws -> EpisodesPage {
        if before == nil { loads += 1 }
        return try await route.page(before: before)
    }

    func cachedFirstPage() -> EpisodesPage? { cleared ? nil : kept }
    func clearCache() { cleared = true }
}
