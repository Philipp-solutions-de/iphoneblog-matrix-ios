import MediaPlayer
import XCTest
@testable import iphoneblog

/// One press of a skip button on the lock screen moves the player once, by the interval the
/// button shows: 15 s back, 30 s forward, for a video as for a podcast (ios#383).
@MainActor
final class NowPlayingSkipTests: XCTestCase {
    private func player() throws -> EpisodePlayer {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "NowPlayingSkipTests"))
        defaults.removePersistentDomain(forName: "NowPlayingSkipTests")
        // A card video, no file: the player only keeps its place.
        return EpisodePlayer(videoID: "skip", durationS: 600, captions: nil,
                             progress: PlaybackProgress(defaults: defaults)) { nil }
    }

    /// What a player does when it starts: the skip buttons, then the lock screen.
    private func start(_ player: EpisodePlayer) {
        NowPlayingSkip.activate(player)
        NowPlaying.take(player)
    }

    func testOneHandlerPerSkipButton() throws {
        let player = try player()
        start(player)
        defer { NowPlaying.release(player) }
        let center = MPRemoteCommandCenter.shared()
        XCTAssertEqual(RemoteCommandTargets.count(center.skipBackwardCommand), 1, "a press back moves twice")
        XCTAssertEqual(RemoteCommandTargets.count(center.skipForwardCommand), 1, "a press forward moves twice")
    }

    func testAVideoKeepsTheIntervals() throws {
        let player = try player()
        start(player)
        defer { NowPlaying.release(player) }
        let center = MPRemoteCommandCenter.shared()
        XCTAssertEqual(center.skipBackwardCommand.preferredIntervals, [15])
        XCTAssertEqual(center.skipForwardCommand.preferredIntervals, [30])
    }

    func testDistance() {
        XCTAssertEqual(NowPlayingSkip.seconds(interval: nil, sign: -1, fallback: NowPlayingSkip.back), -15)
        XCTAssertEqual(NowPlayingSkip.seconds(interval: nil, sign: 1, fallback: NowPlayingSkip.forward), 30)
        XCTAssertEqual(NowPlayingSkip.seconds(interval: 30, sign: 1, fallback: NowPlayingSkip.forward), 30)
    }
}
