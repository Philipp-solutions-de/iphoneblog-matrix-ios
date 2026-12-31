import AVKit
import Combine
import SwiftUI

/// Plays one episode (spec-ios.md "Player"); BrandVideoPlayer draws its controls (play, the bar,
/// double tap ±10 s, speed, "CC", picture-in-picture, AirPlay, full screen) and the captions
/// from captions.de.vtt over the picture, inline and full screen.
@MainActor
final class EpisodePlayer: ObservableObject {
    static let speeds: [Float] = [1, 1.25, 1.5, 2]

    /// Nil for an article's card video (CardVideo), which plays through the same player.
    let episode: Episode?
    let videoID: String
    let player = AVPlayer()
    /// The inline player's picture in picture: here, not on the page, so the window stays open
    /// after the page is left (#243).
    private(set) lazy var pictureInPicture: PictureInPicture = {
        let pip = PictureInPicture()
        pip.owner = self
        return pip
    }()
    /// Silent in the simulator when the UI tests say so (IPHONEBLOG_MUTED=1, docs/ui-tests.md,
    /// "Quiet"): a test that plays a video otherwise plays it through the Mac's speakers. The
    /// player still plays, so the tests still see it play. A device plays with sound always.
    static let muted: Bool = {
        #if targetEnvironment(simulator)
        TestSwitches.isOn("IPHONEBLOG_MUTED")
        #else
        false
        #endif
    }()
    /// Every player the app made, to know whether one plays (PickerClick keeps quiet then).
    private static let all = NSHashTable<AVPlayer>.weakObjects()
    static var anyPlaying: Bool { all.allObjects.contains { $0.rate > 0 } }
    /// The app holds the playback session: one plays, or one is paused in the mini player and
    /// the lock screen (the cover flow's click must not take the session away then).
    @MainActor static var holdsSession: Bool { anyPlaying || EpisodePlayers.shared.nowPlaying != nil || NowPlaying.current != nil }
    @Published private(set) var started = false
    /// Set when the video played to its end: the page offers the next one (autoplay); nil again
    /// once it plays or seeks.
    @Published private(set) var ended = false
    private var endWatch: AnyCancellable?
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
    /// Whose places these are (`record`).
    private let owner: String?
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

    convenience init(episode: Episode, progress: PlaybackProgress) {
        self.init(episode: episode, videoID: episode.videoID, durationS: episode.durationS.map(Double.init),
                  captions: episode.caption?.url, progress: progress,
                  resolveFile: { episode.file(cellular: NetworkKind.shared.cellular)?.url })
    }

    /// An article's video in its Blog card: the same player, controls and captions.
    convenience init(videoID: String, durationS: Double?, captions: URL?, progress: PlaybackProgress,
                     resolveFile: @escaping @MainActor () async -> URL?) {
        self.init(episode: nil, videoID: videoID, durationS: durationS, captions: captions, progress: progress,
                  resolveFile: resolveFile)
    }

    /// Both kinds: the player starts where the last playback left off, once past five seconds.
    private init(episode: Episode?, videoID: String, durationS: Double?, captions: URL?, progress: PlaybackProgress,
                 resolveFile: @escaping @MainActor () async -> URL?) {
        self.episode = episode
        self.videoID = videoID
        self.progress = progress
        owner = progress.owner
        captionURL = captions
        self.resolveFile = resolveFile
        Self.all.add(player)
        player.isMuted = Self.muted
        duration = durationS ?? 0
        if let entry = progress.entry(videoID), entry.started { position = entry.position }
        hasCaptions = captions != nil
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
        endWatch = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.ended = true } }
        if position > 0 { player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in } }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        rateObserver = player.observe(\.rate, options: [.new]) { [weak self] player, _ in
            let rate = player.rate
            Task { @MainActor in
                guard let self else { return }
                // Started past `play()` (Picture in Picture's own button, the system's controls)
                // while the episode may not start: paused again at once.
                if rate > 0, !self.playing, !self.mayStart { self.player.pause(); return }
                // Started from the system controls too: the lock screen follows it (NowPlaying.take below).
                if rate > 0 { self.started = true; self.ended = false; if Self.speeds.contains(rate) { self.speed = rate } }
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

    /// Pauses every other player of the app, the blog page's own audio and video, and the chat's videos.
    private static func pauseOthers(than player: AVPlayer) {
        for other in all.allObjects where other !== player && other.rate > 0 { other.pause() }
        pauseWebMedia?()
        pauseChatVideos?()
    }

    /// Pauses every player of the app (the blog page started media the app does not know).
    static func pauseAll() {
        for player in all.allObjects where player.rate > 0 { player.pause() }
    }

    /// Set by BlogMedia: pauses the audio and video of every live blog page (ios#382).
    static var pauseWebMedia: (() -> Void)?
    /// Set by the chat: pauses the videos that play in it.
    static var pauseChatVideos: (() -> Void)?

    func pause() {
        player.pause()
        record()
    }

    /// A #one episode starts only after the server has confirmed access in this session
    /// (EpisodesModel.playbackConfirmed). An article's video is no #one episode and always may.
    var mayStart: Bool { episode == nil || episode?.isArticleVideo == true || EpisodePlayGate.shared.confirmed }

    /// Starts playing; false, and nothing happens, while the episode may not start (`mayStart`).
    /// Every start goes through here or `play(from:)`, so no caller is missed.
    @discardableResult
    func play() -> Bool { start(at: nil) }

    /// Plays from a given second: a video passage the search found. False, as `play()`.
    @discardableResult
    func play(from seconds: Double) -> Bool { start(at: seconds) }

    /// Both starts: from where it stands, or from `seconds`, which is recorded and sent at once.
    private func start(at seconds: Double?) -> Bool {
        guard mayStart else { return false }
        started = true
        // The one now-playing holder (ios#472): the lock screen and its skip buttons move this
        // player from the press on, before its rate rises.
        NowPlaying.take(self)
        if let seconds { position = max(0, seconds) }
        Task {
            await prepare()
            if seconds != nil {
                await player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                record()
                progress.flush()
                updateCaption()
            }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: sessionMode)
            try? AVAudioSession.sharedInstance().setActive(true)
            player.playImmediately(atRate: speed)
        }
        return true
    }

    /// Play or pause (the audio page's big button).
    func togglePlay() {
        if player.rate > 0 { pause() } else { play() }
    }

    /// To a second: the scrubber, a transcript line.
    func seek(to seconds: Double) {
        ended = false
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
        // Another account signed in since: this place is not theirs (ios#594).
        guard owner == progress.owner || !PlaybackProgress.syncs(videoID) else { return }
        progress.record(videoID, position: position, duration: duration)
    }

    func stop() {
        pictureInPicture.stop()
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

/// Whether #one episodes may start now, for the player's gate and the play controls. The truth
/// is the app's episode list (`EpisodesModel.current`, `playbackConfirmed`); this object only
/// tells the controls when it changes, so a page without the list redraws too. No list, no start.
@MainActor
final class EpisodePlayGate: ObservableObject {
    static let shared = EpisodePlayGate()

    var confirmed: Bool { EpisodesModel.current?.playbackConfirmed == true }
    /// Whether an episode's page opens from a list (`EpisodesModel.opensPages`).
    var opensPages: Bool { EpisodesModel.current?.opensPages == true }
    /// The server has not answered in this session yet: a play button says so (`PlayMark`).
    var answerPending: Bool { EpisodesModel.current.map { !$0.hasLoaded && !$0.playbackConfirmed } ?? false }
}

/// The triangle of an episode page's play button, or a spinner in its place while the server has
/// not confirmed access yet: the page opens before that (`opensEpisodePage`) and starts by itself
/// after (`playsOnceConfirmed`), so the wait shows where the reader looks.
struct PlayMark: View {
    let symbol: String
    /// False for a video that needs no confirmation, or one that plays.
    var waits = true
    @ObservedObject private var gate = EpisodePlayGate.shared

    var body: some View {
        if waits, gate.answerPending {
            ProgressView().tint(.white)
        } else {
            Image(systemName: symbol)
        }
    }
}

/// A control that starts a #one episode, while the episode may not start: dimmed, disabled, and
/// VoiceOver says why.
private struct WaitsForPlaybackConfirmation: ViewModifier {
    let applies: Bool
    /// The control only opens the episode's page.
    var opens = false
    @ObservedObject private var gate = EpisodePlayGate.shared

    func body(content: Content) -> some View {
        let waits = applies && !(opens ? gate.opensPages : gate.confirmed)
        content
            .disabled(waits)
            .opacity(waits ? 0.45 : 1)
            .accessibilityHint(waits ? "Spielt ab, sobald der Server den Zugang bestätigt hat." : "")
    }
}

extension View {
    /// See `WaitsForPlaybackConfirmation`. `applies` false: a control that starts nothing gated
    /// (a pause button, a card video).
    func waitsForPlaybackConfirmation(_ applies: Bool = true) -> some View {
        modifier(WaitsForPlaybackConfirmation(applies: applies))
    }

    /// A card or a row that opens an episode's page, not the player: usable from the kept page at
    /// once, dimmed only after a load that failed. Before (#271) the whole kept page stood dimmed
    /// and dead on every launch until the website answered (hub#151).
    func opensEpisodePage() -> some View {
        modifier(WaitsForPlaybackConfirmation(applies: true, opens: true))
    }
}

/// The app is portrait; a video in full screen may turn (spec: "full screen rotates to
/// landscape"). AppDelegate asks this.
///
/// Full screen turns a landscape video to landscape by itself, as the YouTube app does, with the
/// orientation lock on too (Thorsten, 2026-12-23, hub#184); a portrait video stays upright, and
/// the iPad turns with the device only. iOS turns only once the app's and the view controllers'
/// orientations allow it: they are asked again first (`setNeedsUpdateOfSupportedInterfaceOrientations`),
/// before that the request went unheard and full screen stayed upright.
enum OrientationGate {
    @MainActor static var allowLandscape = false

    /// Whether full screen turns by itself: an iPhone, and a video not taller than wide (one
    /// whose size is not known yet counts as wide: nearly every #one video is).
    nonisolated static func turns(videoSize: CGSize, onPad: Bool) -> Bool {
        !onPad && !(videoSize.height > videoSize.width)
    }

    /// The side to turn to: the one the phone is held in, else with the top of the picture to
    /// the left (`landscapeRight`). A device turned to the right shows the interface's left side up.
    nonisolated static func landscape(heldAs device: UIDeviceOrientation) -> UIInterfaceOrientationMask {
        device == .landscapeRight ? .landscapeLeft : .landscapeRight
    }

    /// Full screen opens: landscape allowed for a video that turns, and turned to at once.
    @MainActor static func beginFullScreen(videoSize: CGSize) {
        guard turns(videoSize: videoSize, onPad: LayoutMode.onPad) else { return }
        allowLandscape = true
        turn(to: landscape(heldAs: UIDevice.current.orientation))
    }

    /// Full screen closes: upright first, and `close` once the turn is done, so the page does
    /// not show half turned under the closing video. At once when nothing has to turn.
    @MainActor static func leaveFullScreen(_ close: @escaping @MainActor () -> Void) {
        let wide = !LayoutMode.onPad && scenes.contains { $0.effectiveGeometry.interfaceOrientation.isLandscape }
        allowLandscape = false
        guard wide else { return close() }
        turn(to: .portrait)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { close() }
    }

    /// Back to portrait when full screen has ended (BrandVideoPlayer's full-screen copy closing,
    /// however it closed).
    @MainActor static func endFullScreen() {
        allowLandscape = false
        guard !LayoutMode.onPad else { return }
        turn(to: .portrait)
    }

    @MainActor static var mask: UIInterfaceOrientationMask {
        if LayoutMode.onPad { return .all }
        return allowLandscape ? .allButUpsideDown : .portrait
    }

    @MainActor private static var scenes: [UIWindowScene] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    }

    @MainActor private static func turn(to orientations: UIInterfaceOrientationMask) {
        for scene in scenes {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { error in
                print("[orientation] no turn to \(orientations.rawValue): \(error.localizedDescription)")
            }
        }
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
    /// Opens an episode's page again, in the tab it was left from: the Picture in Picture
    /// window's restore button (#243). Set by MainView.
    var restore: ((Episode, Router.Tab) -> Void)?

    /// Whether the episode that plays shows in the system's small window: no mini player then.
    var nowPlayingInPictureInPicture: Bool { nowPlaying?.pictureInPicture.active == true }

    func pictureInPictureChanged() { objectWillChange.send() }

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

    /// The server refused the episode list: every #one episode stops, and the mini player, the lock
    /// screen and Picture in Picture let go of it. A blog article's own video is none of them and
    /// plays on.
    func stopEpisodes() {
        for episode in players.values.compactMap(\.episode) where !episode.isArticleVideo { stopAndForget(episode) }
    }

    /// Another account, or signed out: whatever plays stops.
    func stopAll() {
        for episode in players.values.compactMap(\.episode) { stopAndForget(episode) }
        nowPlaying = nil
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
