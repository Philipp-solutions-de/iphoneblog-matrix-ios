import MediaPlayer
import XCTest
@testable import iphoneblog

/// One now-playing holder for the lock screen and its skip buttons (ios#472): a player takes it
/// when it starts, keeps it while paused, and lets go when it stops; a skip button never moves a
/// stopped player. Until ios#472 the skip buttons kept their own holder, set on start and never
/// cleared: after the mini player's × they still moved the stopped player.
@MainActor
final class NowPlayingHolderTests: XCTestCase {
    private func progress() throws -> PlaybackProgress {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "NowPlayingHolderTests"))
        defaults.removePersistentDomain(forName: "NowPlayingHolderTests")
        return PlaybackProgress(defaults: defaults)
    }

    /// An article's card video (CardVideo): no episode, no file, so nothing really plays.
    private func card(_ id: String = "holder-card") throws -> EpisodePlayer {
        EpisodePlayer(videoID: id, durationS: 600, captions: nil, progress: try progress()) { nil }
    }

    override func tearDown() async throws {
        if let player = NowPlaying.current { player.stop() }
        try await super.tearDown()
    }

    /// Open: the press on play makes it the lock screen's player, before its rate rises. A card
    /// video counts like an episode.
    func testAPlayerTakesTheHolderWhenItStarts() throws {
        let player = try card()
        XCTAssertTrue(player.play())
        XCTAssertTrue(NowPlaying.current === player)
        XCTAssertEqual(NowPlayingSkip.move(by: 30), .success)
    }

    /// Paused, it keeps the holder: the lock screen still shows it and play resumes it.
    func testAPausedPlayerKeepsTheHolder() throws {
        let player = try card()
        player.play()
        player.pause()
        XCTAssertTrue(NowPlaying.current === player)
    }

    /// Close: stopping (the mini player's ×, the page closing, the card leaving the screen) lets
    /// go, and a skip button then moves nothing.
    func testStoppingClearsTheHolderAndSkipMovesNothing() throws {
        let player = try card()
        player.play()
        player.stop()
        XCTAssertNil(NowPlaying.current)
        XCTAssertEqual(NowPlayingSkip.move(by: 30), .noActionableNowPlayingItem)
        XCTAssertEqual(NowPlayingSkip.move(by: -15), .noActionableNowPlayingItem)
    }

    /// The last one started holds it: a second player takes over, and stopping the first one
    /// afterwards leaves the second where it is.
    func testTheLastStartedHoldsItAndAnOldStopDoesNotClearIt() throws {
        let first = try card("holder-first")
        let second = try card("holder-second")
        first.play()
        second.play()
        XCTAssertTrue(NowPlaying.current === second)
        first.stop()
        XCTAssertTrue(NowPlaying.current === second)
        XCTAssertEqual(NowPlayingSkip.move(by: 30), .success)
    }
}
