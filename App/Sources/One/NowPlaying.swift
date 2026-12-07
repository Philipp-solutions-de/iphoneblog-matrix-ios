import AVFoundation
import MediaPlayer
import UIKit

/// The lock screen and Control Center for the app's player (Thorsten, 2026-12-06: the lock screen
/// was not in sync, play/pause unreliable, no cover). The system player filled them on its own;
/// the app's own player (BrandVideoPlayer, AudioEpisodePage) does not, so this does: title, show,
/// cover, length, place and speed of the episode that plays last, and the lock screen's buttons
/// (play, pause, skip back and on, drag) act on that episode's player.
@MainActor
enum NowPlaying {
    /// The player the lock screen shows and steers.
    private(set) static weak var current: EpisodePlayer?
    private static var registered = false
    private static var artwork: (url: URL, art: MPMediaItemArtwork)?

    /// Becomes the lock screen's player (it started playing).
    static func take(_ player: EpisodePlayer) {
        registerCommands()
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
        // A podcast skips 15 back and 30 on, as its page; a video 10 either way.
        let audio = player.episode?.isAudio == true
        let commands = MPRemoteCommandCenter.shared()
        commands.skipBackwardCommand.preferredIntervals = [audio ? 15 : 10]
        commands.skipForwardCommand.preferredIntervals = [audio ? 30 : 10]
    }

    /// Gone (the mini player was swiped away): the lock screen empties.
    static func release(_ player: EpisodePlayer) {
        guard current === player else { return }
        current = nil
        artwork = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    /// The cover: the poster from the cache; a podcast's square cover from the middle of the
    /// blog's wide picture.
    private static func loadArtwork(_ player: EpisodePlayer) async {
        guard let url = player.artworkURL, artwork?.url != url,
              let image = await PosterCache.shared.image(url) else { return }
        let picture = player.episode?.isAudio == true ? square(image) : image
        let art = MPMediaItemArtwork(boundsSize: picture.size) { _ in picture }
        guard current === player else { return }
        artwork = (url, art)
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
            command.addTarget { event in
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
        on(commands.skipBackwardCommand) { player, event in
            player.skip(-((event as? MPSkipIntervalCommandEvent)?.interval ?? 10))
        }
        on(commands.skipForwardCommand) { player, event in
            player.skip((event as? MPSkipIntervalCommandEvent)?.interval ?? 10)
        }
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
