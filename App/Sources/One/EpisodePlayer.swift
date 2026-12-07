import AVKit
import Combine
import SwiftUI

/// Plays one episode (spec-ios.md "Player"): the system controls for play, scrubbing, speed,
/// picture-in-picture, AirPlay and full screen; the app's own row for ±10 s, speed and "CC";
/// captions from captions.de.vtt, drawn by the app over the picture, inline and full screen.
@MainActor
final class EpisodePlayer: ObservableObject {
    static let speeds: [Float] = [1, 1.25, 1.5, 2]

    /// Nil for an article's card video (CardVideo), which plays through the same player.
    let episode: Episode?
    let videoID: String
    let player = AVPlayer()
    /// Every player the app made, to know whether one plays (PickerClick keeps quiet then).
    private static let all = NSHashTable<AVPlayer>.weakObjects()
    static var anyPlaying: Bool { all.allObjects.contains { $0.rate > 0 } }
    /// The app holds the playback session: one plays, or one is paused in the mini player and
    /// the lock screen (the cover flow's click must not take the session away then).
    @MainActor static var holdsSession: Bool { anyPlaying || EpisodePlayers.shared.nowPlaying != nil || NowPlaying.current != nil }
    @Published private(set) var started = false
    /// Not published: it moves four times a second; what the page shows (caption, labels) is.
    private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    /// Captions on or off: the one setting for every video, episode and card alike (Ich ›
    /// Videos › Untertitel). Off until someone turns them on; a tap on CC in any player changes
    /// the setting, and every open player follows (Thorsten, 2026-12-06: "Closed Captions in
    /// Videos sollten defaultmäßig aus sein … Wenn man sie in einem Video ändert, ändert sich
    /// aber auch der globale Schalter").
    @Published var captionsOn = CaptionsSetting.isOn {
        didSet {
            guard captionsOn != oldValue else { return }
            updateCaption()
            CaptionsSetting.isOn = captionsOn
        }
    }
    private var captionsWatch: AnyCancellable?
    @Published private(set) var speed: Float = 1
    @Published private(set) var caption: String?
    @Published private(set) var hasCaptions = false
    /// Playing now (the audio page's play/pause).
    @Published private(set) var playing = false
    /// The captions' lines, for the audio page's transcript.
    @Published private(set) var cues: [WebVTT.Cue] = []
    /// When the sleep timer stops playing; nil without one.
    @Published private(set) var sleepAt: Date?
    private var sleepTask: Task<Void, Never>?
    private var vtt: WebVTT?
    private var lastRecorded = -1
    private var timeObserver: Any?
    private var rateObserver: NSKeyValueObservation?
    private let progress: PlaybackProgress
    private let captionURL: URL?
    /// The file to play, found when playing starts: an episode's by the network, a card video's
    /// from its manifest, which changes while the encode goes on.
    private let resolveFile: @MainActor () async -> URL?
    private var preparing: Task<Void, Never>?
    /// A card video's article title, for the lock screen.
    var cardTitle: String?
    /// A card video's poster, for the lock screen.
    var cardPoster: URL?
    /// The lock screen's cover.
    var artworkURL: URL? { episode?.poster ?? cardPoster }

    init(episode: Episode, progress: PlaybackProgress) {
        self.episode = episode
        videoID = episode.videoID
        self.progress = progress
        captionURL = episode.caption?.url
        resolveFile = { episode.file(cellular: NetworkKind.shared.cellular)?.url }
        Self.all.add(player)
        duration = Double(episode.durationS ?? 0)
        if let entry = progress.entry(episode.videoID), entry.started { position = entry.position }
        hasCaptions = captionURL != nil
        followCaptionsSetting()
    }

    /// The setting changed elsewhere (Ich or another player): this player follows.
    private func followCaptionsSetting() {
        captionsWatch = NotificationCenter.default.publisher(for: CaptionsSetting.changed)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.captionsOn != CaptionsSetting.isOn else { return }
                    self.captionsOn = CaptionsSetting.isOn
                }
            }
    }

    /// An article's video in its Blog card: the same player, controls and captions.
    init(videoID: String, durationS: Double?, captions: URL?, progress: PlaybackProgress,
         resolveFile: @escaping @MainActor () async -> URL?) {
        episode = nil
        self.videoID = videoID
        self.progress = progress
        captionURL = captions
        self.resolveFile = resolveFile
        Self.all.add(player)
        duration = durationS ?? 0
        if let entry = progress.entry(videoID), entry.started { position = entry.position }
        hasCaptions = captions != nil
        followCaptionsSetting()
    }

    /// Loads the chosen file, seeks to "Weiter ab", fetches the captions. Once.
    func prepare() async {
        if player.currentItem != nil { return }
        if let preparing { return await preparing.value }
        let task = Task { await load() }
        preparing = task
        await task.value
    }

    private func load() async {
        guard let url = await resolveFile() else { return }
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        if position > 0 { player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in } }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        rateObserver = player.observe(\.rate, options: [.new]) { [weak self] player, _ in
            let rate = player.rate
            Task { @MainActor in
                guard let self else { return }
                // Started from the system controls too: the lock screen's skip buttons follow it.
                if rate > 0 { self.started = true; NowPlayingSkip.activate(self); if Self.speeds.contains(rate) { self.speed = rate } }
                // Paused, or played to the end: the place goes to the other devices now.
                else if self.started { self.record(); self.progress.flush() }
                if (rate > 0) != self.playing { self.playing = rate > 0 }
                if rate > 0 {
                    // One at a time (Thorsten, 2026-12-06): another of the app's players pauses.
                    Self.pauseOthers(than: self.player)
                    NowPlaying.take(self)
                } else {
                    NowPlaying.update(self)
                }
            }
        }
        if let captionURL {
            Task { await loadCaptions(captionURL) }
        }
    }

    /// A podcast is speech; a video is a film.
    private var sessionMode: AVAudioSession.Mode { episode?.isAudio == true ? .spokenAudio : .moviePlayback }

    /// The lock screen's title: the episode's, or a card video's article.
    var title: String { episode?.title ?? cardTitle ?? "iPhoneBlog" }
    /// The lock screen's second line.
    var show: String? { episode.map { $0.isAudio ? "Kalenderwochen" : "Gewusst wie" } }
    /// Where it stands now, from the player itself (`position` lags by up to a tick).
    var currentSeconds: Double {
        let now = player.currentTime().seconds
        return now.isFinite && now > 0 ? now : position
    }

    /// Pauses every other player of the app, and the blog page's own audio and video.
    private static func pauseOthers(than player: AVPlayer) {
        for other in all.allObjects where other !== player && other.rate > 0 { other.pause() }
        pauseWebMedia?()
    }

    /// Pauses every player of the app (the blog page started media the app does not know).
    static func pauseAll() {
        for player in all.allObjects where player.rate > 0 { player.pause() }
    }

    /// Set by the Blog tab: pauses the audio and video in its web page.
    static var pauseWebMedia: (() -> Void)?

    func pause() {
        player.pause()
        record()
    }

    func play() {
        started = true
        NowPlayingSkip.activate(self)
        Task {
            await prepare()
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: sessionMode)
            try? AVAudioSession.sharedInstance().setActive(true)
            player.playImmediately(atRate: speed)
        }
    }

    /// Plays from a given second: a video passage the search found.
    func play(from seconds: Double) {
        started = true
        NowPlayingSkip.activate(self)
        position = max(0, seconds)
        Task {
            await prepare()
            await player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            record()
            progress.flush()
            updateCaption()
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: sessionMode)
            try? AVAudioSession.sharedInstance().setActive(true)
            player.playImmediately(atRate: speed)
        }
    }

    /// Play or pause (the audio page's big button).
    func togglePlay() {
        if player.rate > 0 { pause() } else { play() }
    }

    /// To a second: the scrubber, a transcript line.
    func seek(to seconds: Double) {
        Task { await prepare(); jump(seconds - position) }
    }

    /// Pauses after the given minutes; nil clears the timer.
    func sleep(after minutes: Int?) {
        sleepTask?.cancel()
        guard let minutes else { sleepAt = nil; return }
        sleepAt = .now.addingTimeInterval(Double(minutes) * 60)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, let self else { return }
            self.player.pause()
            self.record()
            self.sleepAt = nil
        }
    }

    func skip(_ seconds: Double) {
        Task { await prepare(); jump(seconds) }
    }

    private func jump(_ seconds: Double) {
        let target = max(0, min(position + seconds, duration > 0 ? duration : .greatestFiniteMagnitude))
        position = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        record()
        progress.flush()
        updateCaption()
        NowPlaying.update(self)
    }

    /// A speed from the player's menu.
    func setSpeed(_ value: Float) {
        speed = value
        player.defaultRate = value
        if player.rate > 0 { player.rate = value }
        NowPlaying.update(self)
    }

    /// 1× → 1,25× → 1,5× → 2× → 1×.
    func nextSpeed() {
        let index = Self.speeds.firstIndex(of: speed) ?? 0
        speed = Self.speeds[(index + 1) % Self.speeds.count]
        player.defaultRate = speed
        if player.rate > 0 { player.rate = speed }
        NowPlaying.update(self)
    }

    static func speedLabel(_ speed: Float) -> String {
        speed == 1 ? "1×" : (speed.formatted(.number.locale(Locale(identifier: "de_DE")).precision(.fractionLength(0...2))) + "×")
    }

    /// Saves where it stands; called once a second while playing and when the page goes.
    /// PlaybackProgress hands it to ProgressSync, which sends at most every 15 s.
    func record() {
        guard duration > 0, position > 0 else { return }
        progress.record(videoID, position: position, duration: duration)
    }

    func stop() {
        record()
        progress.flush()
        player.pause()
        NowPlaying.release(self)
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        rateObserver = nil
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        if let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0, itemDuration != duration { duration = itemDuration; NowPlaying.update(self) }
        // Before the first frame the player reports 0; the saved position stays until it moves.
        if seconds > 0 || started { position = seconds }
        updateCaption()
        // Saved once a second, not on every tick.
        if player.rate > 0, Int(position) != lastRecorded { lastRecorded = Int(position); record() }
    }

    private func loadCaptions(_ url: URL) async {
        guard let (data, _) = try? await URLSession.shared.data(from: url), let text = String(data: data, encoding: .utf8) else { return }
        vtt = WebVTT(text)
        cues = vtt?.cues ?? []
        updateCaption()
    }

    private func updateCaption() {
        let text = captionsOn ? vtt?.cue(at: position)?.text : nil
        if text != caption { caption = text }
    }
}

/// The player a landscape turn opens over the episode page; closing it, by turning back or with
/// its own button, goes back to portrait.
final class RotatedFullScreen: AVPlayerViewController {
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        EpisodePlayerView.Coordinator.endFullScreen()
    }
}

/// The system player view, with the captions in its content overlay so they stay in full
/// screen, which turns to landscape (OrientationGate).
struct EpisodePlayerView: UIViewControllerRepresentable {
    @ObservedObject var model: EpisodePlayer

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = model.player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.speeds = EpisodePlayer.speeds.map { AVPlaybackSpeed(rate: $0, localizedName: EpisodePlayer.speedLabel($0)) }
        controller.delegate = context.coordinator
        context.coordinator.attach(controller, isAudio: model.episode?.isAudio == true)
        controller.view.backgroundColor = .black
        let label = context.coordinator.label
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .white
        label.font = .systemFont(ofSize: 17, weight: .semibold)
        label.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        label.layer.cornerRadius = 4
        label.layer.masksToBounds = true
        label.accessibilityIdentifier = "player.caption"
        label.translatesAutoresizingMaskIntoConstraints = false
        if let overlay = controller.contentOverlayView {
            // A podcast has no picture: its poster stands where the picture would be.
            if let poster = model.episode?.isAudio == true ? model.episode?.poster : nil {
                let image = UIImageView()
                image.contentMode = .scaleAspectFill
                image.clipsToBounds = true
                image.accessibilityIdentifier = "player.audioPoster"
                image.isAccessibilityElement = true
                image.accessibilityLabel = model.episode?.title
                image.translatesAutoresizingMaskIntoConstraints = false
                overlay.addSubview(image)
                NSLayoutConstraint.activate([
                    image.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
                    image.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
                    image.topAnchor.constraint(equalTo: overlay.topAnchor),
                    image.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
                ])
                Task { @MainActor in
                    if let (data, _) = try? await URLSession.shared.data(from: poster) { image.image = UIImage(data: data) }
                }
            }
            overlay.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                label.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -14),
                label.widthAnchor.constraint(lessThanOrEqualTo: overlay.widthAnchor, multiplier: 0.9),
            ])
        }
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        let label = context.coordinator.label
        let text = model.caption ?? ""
        // A little room around the words, as subtitles have.
        label.text = text.isEmpty ? nil : " \(text.replacingOccurrences(of: "\n", with: " \n ")) "
        label.isHidden = text.isEmpty
        label.accessibilityLabel = text
    }

    @MainActor
    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        let label = UILabel()
        private weak var inline: AVPlayerViewController?
        private weak var full: AVPlayerViewController?
        private var isAudio = false
        private var observer: NSObjectProtocol?

        /// Turning the iPhone to landscape opens the video full screen, turning it back closes
        /// it (Thorsten, 2026-12-06). Not for a podcast, and only while the episode page shows.
        func attach(_ controller: AVPlayerViewController, isAudio: Bool) {
            inline = controller
            self.isAudio = isAudio
            guard observer == nil else { return }
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            observer = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification,
                                                              object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.orientationChanged() }
            }
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        private func orientationChanged() {
            guard !isAudio, let inline, inline.view.window != nil else { return }
            let orientation = UIDevice.current.orientation
            if orientation.isLandscape, full == nil, inline.presentedViewController == nil {
                let full = RotatedFullScreen()
                full.player = inline.player
                full.speeds = inline.speeds
                full.modalPresentationStyle = .fullScreen
                full.modalTransitionStyle = .crossDissolve
                OrientationGate.allowLandscape = true
                self.full = full
                inline.present(full, animated: true) {
                    let mask: UIInterfaceOrientationMask = orientation == .landscapeLeft ? .landscapeRight : .landscapeLeft
                    inline.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
                }
            } else if orientation == .portrait, let full {
                full.dismiss(animated: true)
            }
        }

        nonisolated func playerViewController(_ controller: AVPlayerViewController,
                                  willBeginFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            MainActor.assumeIsolated { OrientationGate.allowLandscape = true }
        }

        nonisolated func playerViewController(_ controller: AVPlayerViewController,
                                  willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            coordinator.animate(alongsideTransition: nil) { _ in
                MainActor.assumeIsolated { Self.endFullScreen() }
            }
        }

        /// Back to portrait when full screen ends.
        static func endFullScreen() {
            OrientationGate.allowLandscape = false
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
                scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }
}

/// The app is portrait; a video in full screen may turn (spec: "full screen rotates to
/// landscape"). AppDelegate asks this.
enum OrientationGate {
    @MainActor static var allowLandscape = false
    @MainActor static var mask: UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return allowLandscape ? .allButUpsideDown : .portrait
    }
}

/// Captions on or off for every video in the app, kept on this device. Off by default.
enum CaptionsSetting {
    /// The stored name keeps the card videos' earlier choice (it was theirs alone until
    /// 2026-12-06).
    static let key = "cardCaptionsOn"
    /// Posted on the main thread when the setting changes.
    static let changed = Notification.Name("CaptionsSettingChanged")

    @MainActor static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set {
            guard newValue != isOn else { return }
            UserDefaults.standard.set(newValue, forKey: key)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }
}

/// The players of the #one tab, one per episode while its page is open. The tab owns them and
/// re-renders when one changes, so the pushed page follows (a page that owned its player did not
/// redraw on its own changes inside the tab's NavigationStack).
@MainActor
final class EpisodePlayers: ObservableObject {
    /// One for the app: an episode started on its page plays on after the page closes, in the
    /// mini player above the tab bar (Thorsten, 2026-12-06: "wie in Spotify").
    static let shared = EpisodePlayers()

    private var players: [String: EpisodePlayer] = [:]
    private var watches: [String: AnyCancellable] = [:]
    /// The episode that plays, or was paused, since it was started; the mini player shows it.
    @Published private(set) var nowPlaying: EpisodePlayer?

    func player(for episode: Episode) -> EpisodePlayer {
        if let known = players[episode.videoID] { return known }
        let player = EpisodePlayer(episode: episode, progress: .shared)
        players[episode.videoID] = player
        watches[episode.videoID] = player.objectWillChange.sink { [weak self, weak player] _ in
            self?.objectWillChange.send()
            // Started: it becomes the one the mini player shows; another one stops.
            DispatchQueue.main.async {
                guard let self, let player, player.started, self.nowPlaying !== player else { return }
                if let previous = self.nowPlaying, let episode = previous.episode { self.stopAndForget(episode) }
                self.nowPlaying = player
            }
        }
        return player
    }

    /// The page closed: an episode that was started plays on in the mini player; any other
    /// is saved, stopped and forgotten.
    func close(_ episode: Episode) {
        guard let player = players[episode.videoID], player !== nowPlaying else { return }
        stopAndForget(episode)
    }

    /// The mini player's ×: save, stop, gone.
    func dismissNowPlaying() {
        guard let episode = nowPlaying?.episode else { nowPlaying = nil; return }
        nowPlaying = nil
        stopAndForget(episode)
    }

    private func stopAndForget(_ episode: Episode) {
        players[episode.videoID]?.stop()
        players[episode.videoID] = nil
        watches[episode.videoID] = nil
        if nowPlaying?.episode?.videoID == episode.videoID { nowPlaying = nil }
    }
}
