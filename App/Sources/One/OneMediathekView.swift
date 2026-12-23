import AVFoundation
import SwiftUI

/// #one's start screen on an iPad in a regular-width window, design B "Mediathek" (Thorsten,
/// 2026-12-06): the newest episode as a hero across the full width, below the tab bar; then
/// shelves that scroll sideways (Weiterschauen, Videos, Kalenderwochen). No rooms: they live in
/// the Foyer (Thorsten, 2026-12-10). It is the wide layout's "Mediathek" tab; a compact window
/// shows `OneHubView` in "one" instead (`MediathekLayout`).
struct OneMediathekView: View {
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    @ObservedObject var episodes: EpisodesModel
    @ObservedObject private var progress = PlaybackProgress.shared
    @Environment(\.layoutMode) private var layout

    init(session: ChatSession, router: Router, episodes: EpisodesModel) {
        self.session = session
        self.router = router
        self.episodes = episodes
    }

    private var shelves: MediathekShelves { MediathekShelves(episodes: episodes.episodes, progress: progress.entries, trending: episodes.trending) }

    var body: some View {
        GeometryReader { window in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // The notifications card, once, above the carousel, scrolling with the page as
                    // on the iPhone's hub (#360): the wide layout has no hub, and without it the
                    // iPad never asked for push permission (#439). A compact window shows the hub
                    // and its card instead. A card's width, not the page's.
                    if layout.isWide {
                        PushPrimerSlot()
                            .frame(maxWidth: PushPrimerCard.wideWidth, alignment: .leading)
                    }
                    let shelves = shelves
                    if shelves.hero != nil {
                        MediathekCarousel(list: shelves.carousel, window: window.size, router: router)
                        if episodes.notice != nil { notice.padding(.top, 16) }
                    } else {
                        notice.padding(.top, 16)
                    }
                    ContinueWatchingShelf(episodes: shelves.continueWatching, place: "mediathek", width: 300, router: router)
                    if !shelves.videos.isEmpty {
                        EpisodeShelf(title: "Videos", id: "mediathek.videos", episodes: shelves.videos, width: 280,
                                     router: router, all: { router.openVideosList() })
                    }
                    if !shelves.weeks.isEmpty {
                        EpisodeShelf(title: "Kalenderwochen", id: "mediathek.weeks", episodes: shelves.weeks, width: 220,
                                     router: router, all: { router.openVideosList() })
                    }
                }
                .padding(.bottom, 96)
            }
            .accessibilityIdentifier("one.mediathek")
        }
        // The Mediathek's one highlight colour is the #one red: "Neu", "Alle", the progress
        // (Thorsten, 2026-12-10).
        .environment(\.episodeAccent, Theme.coral)
        .environment(\.episodeAccentSoft, Theme.coralSoft)
        .tint(Theme.coralText)
        // On the iPad no card: the full width on the system background (WideListDetail is cards).
        .background(router.wide ? Color(.systemBackground) : Theme.background)
        .navigationTitle("Mediathek")
        .navigationBarTitleDisplayMode(.inline)
        // No "#one" title and no bar of its own: the tab says what this is, and the hero starts
        // right under the tabs (Thorsten, 2026-12-10).
        .toolbar(.hidden, for: .navigationBar)
        .task { await episodes.load() }
        // The Videos shelf's order on its own: the list never waits for it (#341).
        .task { await episodes.loadTrending() }
        .refreshable {
            async let list: Void = episodes.load()
            async let trending: Void = episodes.loadTrending()
            _ = await (list, trending)
        }
    }

    /// Where the hero would stand: why there is none, or a quiet frame while the list loads.
    @ViewBuilder
    private var notice: some View {
        if let text = episodes.notice {
            EpisodesNotice(text: text, episodes: episodes, accent: Theme.coralText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Space.page)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("one.videos.notice")
        } else {
            RoundedRectangle(cornerRadius: Theme.Size.corner).fill(Theme.surface)
                .frame(height: 300)
                .padding(.horizontal, Theme.Space.page)
                .accessibilityHidden(true)
        }
    }
}

/// The five newest episodes side by side, swiped by hand, never on a timer; the next one shows
/// at the edge. The front one plays muted (Thorsten, 2026-12-10).
///
/// A view of its own, and nothing in it changes from frame to frame: how far each card is on
/// screen was state of the whole page, so every frame of a swipe built the page again, with both
/// copies of every card and all the shelves, and the swipe stuttered (hub#155).
private struct MediathekCarousel: View {
    let list: [Episode]
    let window: CGSize
    let router: Router
    @ObservedObject private var progress = PlaybackProgress.shared
    /// The front card, for the scroll view: it stays in place when the window turns.
    @State private var front: Episode.ID?
    /// The card that plays, muted.
    @State private var playing: Episode.ID?
    @State private var preview = CarouselPreview()
    /// The front video's sound: off until the reader turns it on, and off again on the next card.
    @State private var previewMuted = true
    /// The reflection's height under the carousel.
    private static let reflection: CGFloat = 72
    private static let spacing: CGFloat = 14

    /// Each card in its picture's shape: a video 16:9, a Kalenderwoche square.
    private static func width(_ episode: Episode, height: CGFloat) -> CGFloat {
        height * (episode.isAudio ? 1 : 16 / 9)
    }

    /// Where each card starts, counted from the first.
    private func starts(height: CGFloat) -> [(id: Episode.ID, x: CGFloat)] {
        var x: CGFloat = 0
        return list.map { episode in
            defer { x += Self.width(episode, height: height) + Self.spacing }
            return (episode.id, x)
        }
    }

    var body: some View {
        // The shelves' margin, so the cards line up with the rows below (Thorsten, 2026-12-10).
        let inset = Theme.Space.page
        let height = MediathekLayout.heroHeight(width: window.width, height: window.height)
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: Self.spacing) {
                ForEach(list) { episode in
                    let card = MediathekHero(episode: episode, entry: progress.entry(episode.videoID),
                                             height: height,
                                             previewing: playing == episode.id,
                                             muted: $previewMuted) {
                        router.openEpisode(episode)
                    } play: {
                        router.openEpisode(episode)
                        EpisodePlayers.shared.player(for: episode).play()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    VStack(spacing: 4) {
                        card
                        // Its reflection in the gap below, as in Cover Flow: the card itself
                        // mirrored, the playing video included, fading out (Thorsten, 2026-12-10).
                        card
                            .environment(\.carouselReflection, true)
                            .scaleEffect(x: 1, y: -1)
                            .frame(height: Self.reflection, alignment: .top)
                            .clipped()
                            .mask(LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .frame(width: Self.width(episode, height: height))
                    // Only a card (nearly) wholly in view matters, so the action runs as a card
                    // arrives or leaves, not on every frame between.
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        let frame = proxy.frame(in: .scrollView)
                        guard let view = proxy.bounds(of: .scrollView), frame.width > 0 else { return 0 }
                        return CarouselPreview.whole(max(0, frame.intersection(view).width) / frame.width)
                    } action: {
                        preview.shown[episode.id] = $0
                        update()
                    }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, inset, for: .scrollContent)
        .scrollTargetBehavior(CarouselLanding(starts: starts(height: height), preview: preview))
        .scrollPosition(id: $front)
        .onScrollPhaseChange { _, phase in
            switch phase {
            case .idle: preview.row = .resting
            case .tracking, .interacting: preview.row = .held; preview.landing = nil
            default: preview.row = .gliding
            }
            update()
        }
        .onChange(of: list) { update() }
        .onChange(of: playing) { previewMuted = true }
        .padding(.top, 8)
        .accessibilityIdentifier("mediathek.carousel")
    }

    private func update() {
        let next = preview.playing(in: list, now: playing)
        if next != playing { playing = next }
    }
}

/// Which card of the Mediathek's carousel plays: of the videos wholly on screen, the one with the
/// most of it showing; none while no video is wholly in view (Thorsten, 2026-12-10). A plain
/// class, so following the scroll redraws nothing (as `CoverFlowScroll`).
final class CarouselPreview {
    /// How much of each card is on screen, 0 to 1; 0 for one not wholly in view (`whole`).
    var shown: [Episode.ID: CGFloat] = [:]
    enum Row { case held, gliding, resting }
    /// The row is under the finger, moves on its own, or stands still.
    var row = Row.resting
    /// The card a released row comes to rest on.
    var landing: Episode.ID?

    /// The share of a card on screen, 0 unless it counts as wholly in view.
    static func whole(_ share: CGFloat) -> CGFloat { share > 0.98 ? share : 0 }

    /// The card whose start is nearest to where the row lands.
    static func card(at x: CGFloat, starts: [(id: Episode.ID, x: CGFloat)]) -> Episode.ID? {
        starts.min { abs($0.x - x) < abs($1.x - x) }?.id
    }

    /// The card that plays next. While the row moves a video that leaves stops, and only the one
    /// the row lands on starts, as soon as it is wholly in view: a player set up for every card
    /// that passes held up the swipe (hub#155).
    func playing(in list: [Episode], now current: Episode.ID?) -> Episode.ID? {
        let candidates = list.filter { !$0.isAudio && (shown[$0.id] ?? 0) > 0 }
        if row != .resting {
            if row == .gliding, candidates.contains(where: { $0.id == landing }) { return landing }
            return candidates.contains { $0.id == current } ? current : nil
        }
        return candidates.max { (shown[$0.id] ?? 0) < (shown[$1.id] ?? 0) }?.id
    }
}

/// The system's snapping to a card, unchanged; it only notes which card the row lands on.
private struct CarouselLanding: ScrollTargetBehavior {
    let starts: [(id: Episode.ID, x: CGFloat)]
    let preview: CarouselPreview

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        ViewAlignedScrollTargetBehavior().updateTarget(&target, context: context)
        // As in `CoverFlowSnap`, the target counts from the first card's leading edge.
        preview.landing = CarouselPreview.card(at: target.rect.minX, starts: starts)
    }
}

/// The newest episode across the full width: its picture, a dark band at the foot with the
/// kicker in the #one red, the title, the line under it, "Abspielen" and the discussion.
private struct MediathekHero: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    let height: CGFloat
    /// The carousel's front card: its video plays under the text, muted and looping.
    var previewing = false
    @Binding var muted: Bool
    /// The mirrored copy under the carousel: no sound button, its video only shown.
    @Environment(\.carouselReflection) private var reflection
    let open: () -> Void
    let play: () -> Void

    var body: some View {
        // The picture lies over a frame of the hero's size and cannot size it: filled, a poster
        // grew the stack past the frame and pushed the buttons out of the clipped area.
        Color.black
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay {
                if let poster = episode.poster {
                    // The small cached copy at once, the full picture over it once loaded: the
                    // hero is three times the cover flow's card.
                    CachedPoster(url: poster)
                    HeroPoster(url: poster)
                }
            }
            .overlay {
                if previewing, !episode.isAudio, let url = episode.file(cellular: NetworkKind.shared.cellular)?.url {
                    MutedPreview(url: url, muted: muted, videoID: episode.videoID,
                                 duration: Double(episode.durationS ?? 0), mirror: reflection)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.4), value: previewing)
            .clipped()
            .overlay { LinearGradient(colors: [.black.opacity(0), .black.opacity(0.78)], startPoint: .center, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(MediathekShelves.kicker(episode, entry: entry).uppercased())
                        .font(.system(size: 13, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Theme.coral)
                    Text(episode.title)
                        .font(.system(size: 34, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Text(MediathekShelves.meta(episode))
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.8))
                    // The first that fits the card's width (ios#448): both buttons with their
                    // words; "Zur Folge" as a round button; and "Weiter ab" over its time, the
                    // symbol on the first line. A square Kalenderwoche on an iPad mini in
                    // portrait has about 260 pt for them. No label wraps inside its capsule.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { playButton(twoLines: false); openButton(round: false) }
                        HStack(spacing: 10) { playButton(twoLines: false); openButton(round: true) }
                        HStack(spacing: 10) { playButton(twoLines: true); openButton(round: true) }
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, Theme.Space.page + 6)
                .padding(.bottom, 24)
                .frame(maxWidth: 720, alignment: .leading)
            }
        .overlay(alignment: .bottomTrailing) {
            // Sound on or off for the playing card; only heard, it counts as watched.
            if previewing, !episode.isAudio, !reflection {
                Button { muted.toggle() } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.5), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(20)
                .accessibilityLabel(muted ? "Ton an" : "Ton aus")
                .accessibilityIdentifier("mediathek.hero.mute")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if EpisodePlayGate.shared.opensPages { open() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mediathek.hero")
    }
}

extension MediathekHero {
    /// "Abspielen" or "Weiter ab 6:12" on white. `twoLines`: "Weiter ab" over the time, centred,
    /// the symbol on the first line's height, in a rounded box of the same padding (ios#448).
    @ViewBuilder func playButton(twoLines: Bool) -> some View {
        let label = MediathekShelves.playLabel(episode, entry: entry)
        let lines = MediathekShelves.playLines(label)
        Button(action: play) {
            Group {
                if twoLines, let lines {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "play.fill")
                        VStack(spacing: 0) { Text(lines.0); Text(lines.1).monospacedDigit() }
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    Label(label, systemImage: "play.fill")
                        .padding(.horizontal, 20)
                        .frame(height: 44)
                        .background(.white, in: Capsule())
                }
            }
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(.black)
            .lineLimit(1)
            .fixedSize()
        }
        .buttonStyle(.plain)
        // It opens the page, which waits for the confirmation and then starts by itself.
        .opensEpisodePage()
        .accessibilityLabel(label)
        .accessibilityIdentifier("mediathek.hero.play")
    }

    /// "Zur Folge" outlined, or `round`: its symbol in a ring, named "Zur Folge" for VoiceOver.
    @ViewBuilder func openButton(round: Bool) -> some View {
        Button(action: open) {
            Group {
                if round {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1))
                } else {
                    Text("Zur Folge")
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .overlay(Capsule().stroke(.white.opacity(0.7), lineWidth: 1))
                }
            }
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opensEpisodePage()
        .accessibilityLabel("Zur Folge")
        .accessibilityIdentifier("mediathek.hero.open")
    }
}

/// A video playing muted and looping, filled to its frame, with no controls: the Mediathek's front
/// card. Its own player, so it records no progress and takes no audio session; it stops when it
/// leaves the screen.
/// The carousel's preview players, one per file, shared by a card and its reflection: two layers
/// on one player show the same frame. Kept while a view holds them.
@MainActor
private final class PreviewPlayers {
    static let shared = PreviewPlayers()
    private var held: [URL: (player: AVQueuePlayer, looper: AVPlayerLooper, count: Int)] = [:]

    func acquire(_ url: URL) -> AVQueuePlayer {
        if var entry = held[url] {
            entry.count += 1
            held[url] = entry
            return entry.player
        }
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        held[url] = (player, looper, 1)
        player.play()
        return player
    }

    func release(_ url: URL) {
        guard var entry = held[url] else { return }
        entry.count -= 1
        if entry.count > 0 { held[url] = entry; return }
        entry.player.pause()
        entry.looper.disableLooping()
        held[url] = nil
    }
}

private struct MutedPreview: UIViewRepresentable {
    let url: URL
    var muted = true
    var videoID = ""
    var duration: Double = 0
    /// The reflection's copy: shows the card's player, owns nothing of it.
    var mirror = false

    final class Coordinator {
        var player: AVQueuePlayer?
        var url: URL?
        var observer: Any?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        let player = PreviewPlayers.shared.acquire(url)
        context.coordinator.player = player
        context.coordinator.url = url
        if !mirror {
            // Muted it counts for nothing; with the sound on, where it is goes into the progress
            // as the episode player's would (Thorsten, 2026-12-10).
            let videoID = videoID, duration = duration
            context.coordinator.observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 1),
                                                                          queue: .main) { [weak player] time in
                guard let player, !player.isMuted, duration > 0 else { return }
                MainActor.assumeIsolated {
                    PlaybackProgress.shared.record(videoID, position: time.seconds, duration: duration)
                }
            }
        }
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        guard !mirror, let player = context.coordinator.player, player.isMuted != muted else { return }
        if !muted { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback) }
        player.isMuted = muted
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: Coordinator) {
        if let observer = coordinator.observer { coordinator.player?.removeTimeObserver(observer) }
        if let url = coordinator.url { PreviewPlayers.shared.release(url) }
        view.playerLayer.player = nil
    }

    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer } // swiftlint:disable:this force_cast
    }
}

extension EnvironmentValues {
    /// The carousel card drawn as its reflection.
    @Entry var carouselReflection = false
}
