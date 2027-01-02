import AVFoundation
import MediaPlayer
import UIKit

/// The lock screen and Control Center for the app's player (Thorsten, 2026-12-06: the lock screen
/// was not in sync, play/pause unreliable, no cover). The system player filled them on its own;
/// the app's own player (BrandVideoPlayer, AudioEpisodePage) does not, so this does: title, show,
/// cover, length, place and speed of the episode that plays last, and the lock screen's buttons
/// (play, pause, drag) act on that episode's player; skip back and on are NowPlayingSkip's.
///
/// **One holder** (ios#472): `current` is the one place that says what plays, for the lock
/// screen's buttons and its skip buttons alike. A player takes it when it starts (`play()`, or the
/// system's controls raising the rate), an episode or an article's card video; it keeps it while
/// paused, and lets go when it stops: the mini player's ×, its page closing, the list refused, the
/// card leaving the screen. Until ios#472 the skip buttons had a holder of their own, set on start
/// and never cleared, so after the mini player's × they still moved the stopped player.
@MainActor
enum NowPlaying {
    /// The player the lock screen shows and steers.
    private(set) static weak var current: EpisodePlayer?
    private static var registered = false
    private static var artwork: (url: URL, art: MPMediaItemArtwork, full: Bool)?

    /// Becomes the lock screen's player (it started, or is starting): its buttons and the skip
    /// buttons move it from now on.
    static func take(_ player: EpisodePlayer) {
        registerCommands()
        NowPlayingSkip.install()
        if current !== player {
            current = player
            artwork = nil
        }
        update(player)
        Task { await loadArtwork(player) }
    }

    /// Its state changed (play, pause, seek, speed, length): the lock screen follows.
    static func update(_ player: EpisodePlayer) {
        guard current === player else { return }
        let center = MPNowPlayingInfoCenter.default()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: player.title,
            MPMediaItemPropertyArtist: "iPhoneBlog",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentSeconds,
            MPNowPlayingInfoPropertyPlaybackRate: player.playing ? Double(player.speed) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(player.speed),
            MPNowPlayingInfoPropertyMediaType: player.episode?.isAudio == true
                ? MPNowPlayingInfoMediaType.audio.rawValue : MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if let show = player.show { info[MPMediaItemPropertyAlbumTitle] = show }
        if player.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = player.duration }
        if let artwork, artwork.url == player.artworkURL { info[MPMediaItemPropertyArtwork] = artwork.art }
        center.nowPlayingInfo = info
        center.playbackState = player.playing ? .playing : .paused
        // The skip buttons and their intervals are NowPlayingSkip's alone: a second handler here
        // moved the player twice per press (ios#383).
    }

    /// Stopped (the mini player's ×, its page closed, the card left the screen): the lock screen
    /// empties and no button moves it any more.
    static func release(_ player: EpisodePlayer) {
        guard current === player else { return }
        current = nil
        artwork = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    /// The cover: the small copy at once, then the full picture, which the lock screen shows large.
    /// Without a connection the small one stays until the player starts again.
    private static func loadArtwork(_ player: EpisodePlayer) async {
        guard let url = player.artworkURL else { return }
        if artwork?.url != url, let small = await PosterCache.shared.image(url) {
            show(small, full: false, of: url, for: player)
        }
        guard current === player, artwork?.url != url || artwork?.full == false,
              let image = await HeroPosters.shared.image(url) else { return }
        show(image, full: true, of: url, for: player)
    }

    /// Puts the cover on the lock screen; a podcast's square one from the middle of the blog's wide
    /// picture.
    private static func show(_ image: UIImage, full: Bool, of url: URL, for player: EpisodePlayer) {
        // Two starts in a row load twice: the small copy never replaces the full picture.
        guard current === player, full || artwork?.url != url else { return }
        let picture = player.episode?.isAudio == true ? square(image) : image
        artwork = (url, MPMediaItemArtwork(boundsSize: picture.size) { _ in picture }, full)
        update(player)
    }

    nonisolated private static func square(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let side = min(cg.width, cg.height)
        let rect = CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side)
        guard let cropped = cg.cropping(to: rect) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }

    private static func registerCommands() {
        guard !registered else { return }
        registered = true
        let commands = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (EpisodePlayer, MPRemoteCommandEvent) -> Void) {
            command.isEnabled = true
            RemoteCommandTargets.add(command) { event in
                MainActor.assumeIsolated {
                    guard let player = current else { return .noActionableNowPlayingItem }
                    action(player, event)
                    return .success
                }
            }
        }
        on(commands.playCommand) { player, _ in if !player.playing { player.play() } }
        on(commands.pauseCommand) { player, _ in player.pause() }
        on(commands.togglePlayPauseCommand) { player, _ in player.togglePlay() }
        on(commands.changePlaybackPositionCommand) { player, event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { player.seek(to: event.positionTime) }
        }
        on(commands.changePlaybackRateCommand) { player, event in
            if let event = event as? MPChangePlaybackRateCommandEvent { player.setSpeed(event.playbackRate) }
        }
        commands.changePlaybackRateCommand.supportedPlaybackRates = EpisodePlayer.speeds.map { NSNumber(value: $0) }
        // Not for an episode: next and previous track.
        commands.nextTrackCommand.isEnabled = false
        commands.previousTrackCommand.isEnabled = false
    }
}
