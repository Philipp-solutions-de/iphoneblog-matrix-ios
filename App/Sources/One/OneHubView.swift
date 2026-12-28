import AVFoundation
import AudioToolbox
import OSLog
import IBChatKit
import SwiftUI
import UIKit

/// The #one tab's root for members, draft B (Thorsten, 2026-11-20: "The middle one (B). The
/// videos at the top with 'coverflow'"): the newest episodes as a cover flow, then Threads and
/// the rooms with their last message. A tap opens the episode, the Threads list or the room in
/// Chat under the room bar. It replaces the hub of 2026-11-18 (Neu für dich, Bereiche, Gerade
/// aktiv).
struct OneHubView: View {
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    @ObservedObject var episodes: EpisodesModel
    @ObservedObject private var roomList: RoomListModel
    @ObservedObject private var forYou: ForYouModel
    @ObservedObject private var direct: DirectMessages
    @ObservedObject private var progress = PlaybackProgress.shared
    #if DEBUG
    /// The hidden "Coverflow-Stil" switch: a long press on "#one" (debug builds only).
    @AppStorage(CoverFlowStyle.key) private var coverflowStyle = CoverFlowStyle.standard.rawValue
    #endif

    init(session: ChatSession, router: Router, episodes: EpisodesModel) {
        self.session = session
        self.router = router
        self.episodes = episodes
        roomList = session.rooms
        forYou = session.forYou
        direct = session.directMessages
    }

    /// "Alle Videos und Folgen", Threads and the #one rooms, for `OneRooms`.
    private var roomItems: [OneRooms.Item] {
        OneRooms.items(session: session, roomList: roomList, forYou: forYou, router: router,
                       videos: !episodes.episodes.isEmpty, wide: true)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // The notifications card in the page, above the videos: pinned over the page, the
                // cover flow slid under it while scrolling (#360).
                PushPrimerSlot()
                // Episodes once the route answered with some; until then, or without the route,
                // the rooms alone.
                if !episodes.episodes.isEmpty {
                    EpisodeCoverFlow(episodes: Array(episodes.episodes.prefix(EpisodeCoverFlow.maxCards)), total: episodes.total,
                                     progress: progress) { episode in
                        router.openEpisode(episode)
                    } showAll: {
                        router.places.chatPath.append(.videos)
                    }
                    // A turned neighbour's near edge grows in perspective and reached up into
                    // "Videos" and "Alle" (Thorsten, 2026-12-02): room for it above the row.
                    .padding(.top, 30)
                }
                if let notice = episodes.notice {
                    // Never an empty space where the videos belong: say why, and offer a retry.
                    EpisodesNotice(text: notice, episodes: episodes)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.Space.page)
                        .padding(.vertical, 12)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("one.videos.notice")
                } else if episodes.waitsForFirstPage {
                    // The spinner in the empty card, where the videos will stand. None over a kept
                    // page: it stood under the cover flow on every launch (hub#151).
                    RoundedRectangle(cornerRadius: Theme.Size.corner).fill(Theme.surface)
                        .frame(width: EpisodeCoverFlow.cardWidth, height: EpisodeCard.posterHeight)
                        .overlay { ProgressView() }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Videos werden geladen")
                        .accessibilityIdentifier("one.videos.loading")
                }

                // No Weiterschauen shelf here (#503, Thorsten 2026-12-20: "Das muss weg"): a started
                // episode shows its place in the cover flow ("Weiter ab"). The iPad's Mediathek keeps it.

                // The rooms without a heading of their own (Thorsten, 2026-12-02: live has three
                // rooms; "a layout that maybe even avoids the headline altogether").
                OneRoomTiles(items: { roomItems })
                    // "Alle Videos und Folgen" is the first tile now (Thorsten, 2026-12-06).
                    .padding(.top, episodes.episodes.isEmpty ? 12 : 16)
            }
            .padding(.bottom, 24)
            // With "#one" in the navigation bar the content began 8 pt lower than with the old
            // header in the page; it starts where it did (measured 2026-11-20).
            .padding(.top, -8)
        }
        .background(Theme.background)
        .navigationTitle("#one")
        .navigationBarTitleDisplayMode(.inline)
        .task { await episodes.load() }
        .refreshable { await episodes.load() }
    }
}

/// "#one" large on the left, as Music and Podcasts name their tabs (Thorsten, 2026-12-04: design A),
/// now on every tab (#200), here on the hub. Not `.tabTitle`: this title carries the debug menu.
///
/// It stands in the navigation bar, as on every tab, except under a room: a bar belongs to no page, and a
/// room has none, so it came over the whole width, over the room, as a back swipe began (hub#239). Under an
/// open room the title is part of the hub's page, at the same place, and moves with it. Under every other
/// page the bar stays: without it that page's back button jumped to the screen's edge when a back swipe was
/// let go (Philip, 2026-11-20).
struct OneHubTitleBar: ViewModifier {
    /// The first page over the hub; nil: the hub is in front.
    let page: Router.ChatRoute?
    /// The iPad's Mediathek has no title.
    let isWide: Bool
    @State private var isUnderRoom = false
    @State private var change: Task<Void, Never>?

    private var inPage: Bool { !isWide && isUnderRoom }
    private var inBar: Bool { !isWide && !isUnderRoom }

    /// The title changes places only when nothing moves: under a room that covers the hub, and on the hub at
    /// rest. As a page comes or goes, the bar's own change would show.
    private func follow(from old: Router.ChatRoute?, to new: Router.ChatRoute?) {
        change?.cancel()
        guard old != new, new == nil || new == .chat else { return isUnderRoom = new == .chat }
        change = Task {
            // Longer than the system takes to slide a page in or out.
            guard (try? await Task.sleep(for: .seconds(0.8))) != nil else { return }
            isUnderRoom = new == .chat
        }
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if inPage { OneHubTitle().modifier(OneHubTitlePlace()) }
            }
            .toolbar(inBar ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                if inBar {
                    if #available(iOS 26.0, *) {
                        ToolbarItem(placement: .topBarLeading) { OneHubTitle() }.sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarLeading) { OneHubTitle() }
                    }
                    ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                }
            }
            .onChange(of: page, initial: true) { follow(from: $0, to: $1) }
    }
}

/// The title in the page, where the system's bar has it: that is 44 points high, and since iOS 26 has 10
/// more below its items.
private struct OneHubTitlePlace: ViewModifier {
    private var below: CGFloat { if #available(iOS 26.0, *) { 10 } else { 0 } }

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.bottom, below)
            .background(Theme.background.ignoresSafeArea(edges: .top))
    }
}

private struct OneHubTitle: View {
    #if DEBUG
    @AppStorage(CoverFlowStyle.key) private var coverflowStyle = CoverFlowStyle.standard.rawValue
    #endif

    var body: some View { title }

    private var title: some View {
        // The one red word in the tab (Thorsten, 2026-12-04): everything else is teal.
        // The tab title every tab has (#200); "#one" keeps its red.
        // Design C3 (ios#460): the C3 red at weight 640.
        TabTitleLabel(text: "#one", id: "one", color: Theme.oneRed, font: Theme.Font.oneTitle)
            #if DEBUG
            // Design variants for audio against video in the cover flow (Thorsten, 2026-12-06),
            // to compare on the phone: a long press on "#one" picks one.
            .contextMenu {
                Picker("Coverflow-Stil", selection: $coverflowStyle) {
                    ForEach(CoverFlowStyle.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
            }
            #endif
    }
}

/// A small section title, with an optional action on the right ("Alle").
struct HubSection<Accessory: View>: View {
    let title: String
    let accessory: Accessory

    init(_ title: String, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.accessory = accessory()
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            accessory
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.top, 20)
        .padding(.bottom, 8)
    }
}

extension HubSection where Accessory == EmptyView {
    init(_ title: String) { self.init(title) { EmptyView() } }
}

/// The poster, 16:9, with the duration, "Neu" while unwatched and a progress bar once started.
/// How far an episode is watched, as YouTube shows it: a red bar along the picture's foot, full
/// width once watched (Thorsten, 2026-12-06: taller, the iPhoneBlog red, watched = 100 %).
struct EpisodeProgressBar: View {
    let entry: PlaybackProgress.Entry?

    var body: some View {
        if let entry, entry.started || entry.finished {
            PlaybackBar(fraction: entry.finished ? 1 : entry.fraction,
                        style: .init(track: .white.opacity(0.45), fill: Theme.coral, height: 5))
                .accessibilityIdentifier("episode.progress")
        }
    }
}

struct EpisodePoster: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    var showsNew = true
    var corner: CGFloat = Theme.Size.corner
    /// The duration in the corner; the cover flow's card writes it in its caption instead.
    var showsDuration = true
    /// The frame's ratio; the picture fills it and is cut at the sides when narrower than 16:9.
    var ratio: CGFloat = 16 / 9
    /// The full picture over the small copy once it has loaded, for a poster as wide as the page.
    var full = false
    /// Text laid over the picture, under the badges and the progress bar (the cover flow's caption).
    var caption: AnyView? = nil
    @Environment(\.episodeAccent) private var accent
    @Environment(\.episodeAccentSoft) private var accentSoft

    var body: some View {
        // The picture lies over a 16:9 shape and cannot size it: in a ZStack a poster of another
        // ratio, filled, made the episode page wider than the screen (Thorsten, 2026-11-30,
        // Folge 525).
        Rectangle().fill(accentSoft)
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                Image(systemName: "play.rectangle.fill").font(.system(size: 34)).foregroundStyle(accent.opacity(0.5))
                    .accessibilityHidden(true)
            }
            .overlay {
                if let poster = episode.poster {
                    // A podcast's picture holds the square cover in the middle of a wide white
                    // field: zoomed to the cover, so it fills the frame (Thorsten, 2026-12-06).
                    ZStack {
                        CachedPoster(url: poster)
                        if full { HeroPoster(url: poster) }
                    }
                    .scaleEffect(episode.isAudio ? min(ratio, 16 / 9) : 1)
                }
            }
            .clipped()
        .overlay(alignment: .bottomLeading) { caption }
        .overlay(alignment: .bottomTrailing) {
            if showsDuration, let seconds = entry?.duration ?? episode.durationS.map(Double.init), seconds > 0 {
                Text(Episode.duration(seconds))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                    .padding(8)
                    .padding(.bottom, entry?.started == true || entry?.finished == true ? 5 : 0)
            }
        }
        .overlay(alignment: .topLeading) {
            if showsNew, entry == nil {
                Text("Neu")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(accent, in: Capsule())
                    .padding(8)
                    .accessibilityIdentifier("episode.new")
            }
        }
        .overlay(alignment: .bottom) { EpisodeProgressBar(entry: entry) }
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .contentShape(RoundedRectangle(cornerRadius: corner))
    }
}

/// The newest episodes as a cover flow: the centred card flat and in front, its neighbours turned
/// towards it in perspective and standing behind it, overlapping (Thorsten, #bugs 2026-12-01:
/// "im Winkel … dahinter stehen. Überlappend … echtes 3D"). A flick carries on over several
/// cards and settles on one. Reduce Motion gets the row flat, side by side.
struct EpisodeCoverFlow: View {
    /// 3:2, the 16:9 poster cut a little at both sides, so more cards fit on the screen
    /// (Thorsten, 2026-12-02; it was 262 wide, 16:9).
    static let cardWidth: CGFloat = 220
    /// Centre to centre: a neighbour's inner part stands behind the centred card (was 112).
    static let stride: CGFloat = 96
    /// The newest 60, then the "Alle Videos" card (Thorsten, 2026-12-04: "die letzten 50 bis 100
    /// Videos und danach alle Videos"; a timeline over all 500 was dropped).
    static let maxCards = 60
    /// Posters decoded into memory ahead of the centre, either side (from the small copies on
    /// disk, a few milliseconds each).
    static let prefetchAhead = 30
    /// Cards drawn either side of the centre: more than a screen and a fast frame's travel.
    static let liveCards = 8
    /// How far a flick carries, against where the scroll view would stop it: a picker wheel's
    /// free momentum, and a flick while it still spins adds to it (Thorsten, 2026-12-04:
    /// "multiple flicks to keep it running … like a wheel of fortune"). 1.8 flew too far on a
    /// small flick (#bugs 2026-12-02); 0.6 and a cap of three, then two, felt dead.
    static let inertia: CGFloat = 1
    /// Friction that follows the flick (Thorsten, 2026-12-04): a slow flick means "put it
    /// exactly there" and gets a little more friction, a fast one means "take me elsewhere" and
    /// glides freely. A flick the scroll view would carry `slowReach` or less keeps
    /// `slowCarry` of it, from `fastReach` on `fastCarry`, eased in between (0.72 and 1 were
    /// "much better"; Thorsten asked for a bigger difference).
    static let slowCarry: CGFloat = 0.6
    /// 1.15 was right for the feel; more, so a fast flick crosses all the episodes sooner
    /// (Thorsten, 2026-12-04: "mehr Beschleunigung beim schnellen Flicken").
    static let fastCarry: CGFloat = 1.5
    /// A flick while the row still spins carries this much further than the one before, up to
    /// `maxBoost`: momentum builds up ("Momentum aufbauen können"); a stop starts again at 1.
    static let boostPerFlick: CGFloat = 0.5
    static let maxBoost: CGFloat = 3
    static let slowReach: CGFloat = 2 * stride
    static let fastReach: CGFloat = 10 * stride
    /// How hard the row brakes once the finger is off, a millisecond: a plain scroll view's 0.998
    /// with a little more friction, one smooth curve to the end (Thorsten, 2026-12-04: 0.993
    /// stopped too soon; cutting the slow end short made it jump, "completely unnatural").
    static let deceleration: CGFloat = 0.997
    let episodes: [Episode]
    /// All episodes the route knows, for the last card.
    let total: Int
    @ObservedObject var progress: PlaybackProgress
    let open: (Episode) -> Void
    /// The last card, `VideosNames.heading`: the list the button opens.
    let showAll: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// The card in the centre, from the scroll offset.
    @State private var centre = 0
    @State private var position = ScrollPosition(idType: Episode.ID.self)
    @State private var scroll = CoverFlowScroll()
    /// Counts landings, for the haptic tap when the wheel stops.
    @State private var landings = 0

    var body: some View {
        row
            // Red in the Cover Flow (Kyrios, 2026-12-05); the same posters stay teal elsewhere.
            .environment(\.episodeAccent, Theme.coralButton)
            .environment(\.episodeAccentSoft, Theme.coralSoft)
            .accessibilityIdentifier("one.coverflow")
            .onChange(of: episodes.count, initial: true) {
                // Every poster small on disk, and all of them decoded in memory: a spin never
                // waits for a picture (Thorsten, 2026-12-04: "nicht nachladen").
                let posters = episodes.compactMap(\.poster)
                PosterCache.shared.keepOnDisk(posters)
                PosterCache.shared.prefetch(posters)
            }
            // The click's engine ready before the first swipe, off the main thread (PickerClick).
            .onAppear { if !reduceMotion { PickerClick.shared.warmUp() } }
            .onDisappear { PickerClick.shared.rest() }
    }

    private var row: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let flat = reduceMotion
            let stride = flat ? Self.cardWidth + 2 : Self.stride
            let margin = max(0, (width - Self.cardWidth) / 2)
            ScrollView(.horizontal, showsIndicators: false) {
                // Not lazy: a LazyHStack with the cards' negative spacing put them elsewhere than
                // the snap and the centre counted, so the row stopped between covers (2026-12-04).
                HStack(spacing: stride - Self.cardWidth) {
                    ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                        // Real cards only around the centre; the rest are empty boxes of the
                        // same size, so the positions and the snap stay as they are. Each cover
                        // passing the centre redrew all 61 cards (their order and front flag
                        // change), 37 to 53 frames a second on the iPhone 15 (Instruments,
                        // 2026-12-06). VoiceOver reads them all.
                        if abs(index - centre) > Self.liveCards, !voiceOver {
                            Color.clear.frame(width: Self.cardWidth, height: EpisodeCard.height)
                        } else {
                        Button {
                            // A card at the side comes to the front first, as in Cover Flow.
                            if index == centre || voiceOver || flat {
                                open(episode)
                            } else {
                                withAnimation(.spring(duration: 0.45)) { position.scrollTo(x: CGFloat(index) * stride) }
                            }
                        } label: {
                            EpisodeCard(episode: episode, entry: progress.entry(episode.videoID), front: flat || index == centre)
                                // The caption is an overlay, which the button does not read: its own
                                // label was the placeholder symbol's "Diashow" (the nightly run).
                                .accessibilityLabel(EpisodeCard.label(episode, progress.entry(episode.videoID)))
                        }
                        .buttonStyle(.plain)
                        .opensEpisodePage()
                        .frame(width: Self.cardWidth)
                        .accessibilityIdentifier("one.episode")
                        // In the row's order, the front card first: by position alone a turned
                        // neighbour, whose 3D frame reaches higher, came before it (the nightly run).
                        .accessibilitySortPriority(Double(episodes.count - index + 1))
                        .modifier(CoverFlowPlacement(flat: flat, width: width, margin: margin, stride: stride))
                        // The centred card in front, each further one behind the one before.
                        .zIndex(-Double(abs(index - centre)))
                        }
                    }
                    let last = episodes.count
                    Button {
                        if last == centre || voiceOver || flat {
                            showAll()
                        } else {
                            withAnimation(.spring(duration: 0.45)) { position.scrollTo(x: CGFloat(last) * stride) }
                        }
                    } label: {
                        AllVideosCard(total: max(total, episodes.count))
                    }
                    .buttonStyle(.plain)
                    .frame(width: Self.cardWidth)
                    .accessibilityIdentifier("one.videos.allCard")
                    .modifier(CoverFlowPlacement(flat: flat, width: width, margin: margin, stride: stride))
                    .zIndex(-Double(abs(last - centre)))
                }
                .scrollTargetLayout()
                .background(ScrollDeceleration(rate: flat ? nil : Self.deceleration, scroll: scroll))
            }
            // The first episode starts in the centre, the next ones stand behind it to the right.
            .contentMargins(.horizontal, margin, for: .scrollContent)
            // A turned card reaches above and below the row.
            .scrollClipDisabled()
            .scrollPosition($position)
            .scrollTargetBehavior(CoverFlowSnap(stride: stride, count: episodes.count + 1, margin: margin,
                                                inertia: flat ? 1 : Self.inertia, slowCarry: flat ? 1 : Self.slowCarry,
                                                fastCarry: flat ? 1 : Self.fastCarry,
                                                slowReach: Self.slowReach, fastReach: Self.fastReach, maxCards: nil,
                                                scroll: scroll))
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { old, x in
                scroll.offset = x
                // The click straight from the scroll callback, not after a re-render, so it is
                // on the frame the cover crosses the centre.
                // The `VideosNames.heading` card is the last place.
                let last = episodes.count
                let crossed = min(max(Int(((x + margin) / stride).rounded()), 0), last)
                if crossed != scroll.clicked {
                    if scroll.clicked != nil, !flat { PickerClick.shared.play() }
                    scroll.clicked = crossed
                    // The posters around the centre, before they come into view.
                    if !episodes.isEmpty {
                        let ahead = Self.prefetchAhead
                        let around = episodes[max(crossed - ahead, 0)...min(crossed + ahead, episodes.count - 1)]
                        PosterCache.shared.prefetch(around.compactMap(\.poster))
                    }
                }
                if crossed != centre { centre = crossed }
            }
            // Like a wheel of fortune: a tick for every cover that passes the centre, so a fast
            // spin rattles, and a tap where it stops (Thorsten, 2026-12-04; no swing back).
            .onScrollPhaseChange { old, new in
                if new == .interacting {
                    scroll.resetRate()
                    // A finger on the row while it still spins continues the run; a stop ends it.
                    if old == .decelerating { scroll.boost = min(scroll.boost + Self.boostPerFlick, Self.maxBoost) }
                }
                if new == .idle { scroll.boost = 1 }
                if new == .idle, old == .decelerating, !flat { landings += 1 }
            }
            // The detent's tap comes with its tock (PickerClick), not a second one here; a flat
            // row (Reduce Motion) has no tock and keeps the selection tap.
            .sensoryFeedback(trigger: centre) { _, _ in flat ? .selection : nil }
            .sensoryFeedback(.impact(weight: .light, intensity: 0.45), trigger: landings)
        }
        .frame(height: EpisodeCard.height)
    }
}

/// A card's place in the cover flow, from how far it stands from the centre: the centred one flat,
/// its neighbours turned towards it in perspective, smaller and darker.
struct CoverFlowPlacement: ViewModifier {
    let flat: Bool
    let width: CGFloat
    let margin: CGFloat
    let stride: CGFloat

    func body(content: Content) -> some View {
        content.visualEffect { [flat, width, margin, stride] content, card in
            // The scroll view's space starts at the content margin: its centre is width / 2 - margin.
            let d = flat ? 0 : (card.frame(in: .scrollView(axis: .horizontal)).midX - (width / 2 - margin)) / stride
            let t = min(max(d, -1), 1)
            let side: CGFloat = d < 0 ? -1 : 1
            return content
                // The first neighbour a little apart from the centred card, the ones further out
                // stacked closer, as in Cover Flow.
                .offset(x: t * 22 - side * max(abs(d) - 1, 0) * stride * 0.4)
                .rotation3DEffect(.degrees(-t * 58), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                .scaleEffect(1 - abs(t) * 0.12)
                .brightness(-abs(t) * 0.12)
        }
    }
}

/// What the list of every episode is called (#469), in one place so a new wording is one change.
enum VideosNames {
    /// The heading: the cover flow's last card.
    static let heading = String(localized: "Alle Videos und Wochenrückblicke")
    /// The hub's tile, without "Alle" so it fits on the smallest phone.
    static let tile = String(localized: "Videos und Wochenrückblicke")
}

/// The cover flow's last card: `VideosNames.heading` with the number of episodes, and its reflection.
struct AllVideosCard: View {
    let total: Int

    private var face: some View {
        RoundedRectangle(cornerRadius: Theme.Size.corner).fill(Theme.coralButton)
            .frame(width: EpisodeCoverFlow.cardWidth, height: EpisodeCard.posterHeight)
    }

    var body: some View {
        VStack(spacing: 2) {
            face.overlay {
                VStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2.fill").font(.system(size: 30, weight: .semibold))
                    Text(VideosNames.heading).font(.system(size: 18, weight: .bold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                    Text("\(total) Folgen").font(.system(size: 14)).opacity(0.85)
                }
                .foregroundStyle(.white)
            }
            face
                .frame(height: EpisodeCard.reflectionHeight, alignment: .top)
                .clipped()
                .mask(LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
        }
        .frame(height: EpisodeCard.height, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(VideosNames.heading), \(total) Folgen")
    }
}

/// The detent for every cover that passes the centre: a short, low, dry "tock" with a soft tap of
/// the Taptic Engine on the same frame, as a better Haptic Touch would sound and feel (Thorsten,
/// 2026-12-06: "Der Klick muss klingen wie ein verbesserter Haptic Touch, Haptic Tap"). iOS's own
/// picker tick was too high and too loud ("zu hoch und zu laut").
///
/// **Synthesized, not a system sound.** A few milliseconds of a low sine with a little noise,
/// a fast attack and an exponential decay, rendered once into a buffer at the hardware's rate.
/// No file to find, no fallback to the system tick, and no pitch trick that depends on how the
/// mixer converts (a system tick played at a lowered sample rate did not reliably sound lower).
///
/// **One engine, several players.** AudioServicesPlaySystemSound came late and dropped clicks on
/// a fast spin, and a limit of one click per 30 ms dropped more (2026-12-04: they came
/// late or not at all). So the tock is played at once, every time, on one of a dozen players, so
/// quick clicks overlap instead of cutting each other off. The ambient session leaves other
/// audio playing and goes quiet with the silent switch, as the picker does. A video or podcast
/// sets the session to .playback, which ignores the switch, and the clicks sounded on silent
/// after any video (Kyrios, #bugs 2026-12-05): each click puts .ambient back first, and while
/// one of the app's players holds the session, the tap alone. An iPad has no Taptic Engine and
/// gets the sound alone.
///
/// **Off the main thread, and warm before the first swipe.** Building the engine, activating the
/// session and starting the engine took the main thread for tens of milliseconds when the first
/// cover crossed the centre, so the first swipe after a launch hitched and the later ones did
/// not (Thorsten, 2026-12-06; docs/performance.md, "The first swipe"). The cover flow calls
/// `warmUp()` when it appears and `rest()` when it goes; every engine and session call runs on
/// the click's own serial queue, the main thread only hands it the click and plays the tap.
///
/// **Started once, not on every visit.** A stop or start of the engine is a round trip to the
/// audio server, and CoreAudio aborts the app when the server does not answer in time ("Cleanup:
/// RPC timeout. Apparently deadlocked. Aborting now."). That killed the app in CI when #one went
/// to a room and came back (testRoomsAndThreadsRows) and could on a device too, under load or
/// after the audio server restarts. So leaving the cover flow stops nothing: the engine pauses
/// only after `idlePause` off screen, and a return before that finds it running. A click while
/// the queue still waits on the server is dropped, not played late in a burst, and a reset of
/// the audio server drops the engine for a new one.
final class PickerClick: @unchecked Sendable {
    @MainActor static let shared = PickerClick()

    // The knobs, for tuning after Thorsten has felt it.
    /// The tock's tone: low, a knock rather than a tick (220 Hz could be lower, Thorsten
    /// 2026-12-06).
    static let frequency: Double = 160
    /// From the first sample to silence: short and dry, no ring.
    static let length: Double = 0.012
    /// The attack, so the tock does not snap.
    static let attack: Double = 0.0008
    /// How much of the tock is noise rather than tone: a little gives the dry, woody edge.
    static let noise: Double = 0.25
    /// Peak amplitude, full scale 1: 0.06 is 24 dB under full scale. 0.25 was "way too loud"
    /// (Thorsten, 2026-12-06).
    static let gain: Float = 0.06
    /// The tap of the Taptic Engine with each tock.
    static let hapticStyle: UIImpactFeedbackGenerator.FeedbackStyle = .soft
    static let hapticIntensity: CGFloat = 0.6
    /// How long the cover flow is off screen before the engine pauses: a room visit and back
    /// keeps it running, a longer stay does not spend audio for nothing.
    static let idlePause: TimeInterval = 60
    /// Clicks waiting on the queue beyond which a click plays its tap without the tock: the
    /// queue is stuck on the audio server, and a tock late is worse than none.
    static let maxPending = 2

    /// Every engine and session call, in order. User-interactive: a click is due on this frame.
    private let queue = DispatchQueue(label: "de.iphoneblog.picker-click", qos: .userInteractive)
    // The engine's state below is touched on `queue` only.
    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var buffer: AVAudioPCMBuffer?
    private var next = 0
    private var configurationObserver: NSObjectProtocol?
    private var resetObserver: NSObjectProtocol?
    /// Whether the cover flow is on screen, and which `rest()` an idle pause belongs to.
    private var onScreen = false
    private var restCount = 0
    /// Clicks handed to `queue` and not yet done. Under `pendingLock`, from any thread.
    private var pending = 0
    private let pendingLock = NSLock()
    private let log = Logger(subsystem: Brand.bundleID, category: "picker-click")
    /// Main thread only.
    private let haptic: UIImpactFeedbackGenerator

    @MainActor private init() {
        haptic = UIImpactFeedbackGenerator(style: Self.hapticStyle)
    }

    /// Builds the tock and the engine and starts it, off the main thread, so the first click
    /// costs a swipe nothing. Not while an episode holds the session: .ambient would drop it
    /// from the lock screen; the first click then waits for its session as before.
    /// No sound in the simulator unless IPHONEBLOG_CLICK_SOUND=1: on the loaded CI Mac the
    /// simulator's audio server stalled the engine ("Cleanup: RPC timeout. Apparently
    /// deadlocked. Aborting now."), which ended the app in the UI test that leaves #one for a
    /// room and comes back (PR #192, testRoomsAndThreadsRows). A device has the sound always.
    static let soundOn: Bool = {
        #if targetEnvironment(simulator)
        TestSwitches.isOn("IPHONEBLOG_CLICK_SOUND")
        #else
        true
        #endif
    }()

    @MainActor func warmUp() {
        haptic.prepare()
        guard Self.soundOn else { return }
        let holds = EpisodePlayer.holdsSession
        queue.async { [self] in
            onScreen = true
            // Mixable before the engine is even built (#276): prepared under iOS's default
            // .soloAmbient, it paused other apps' music as soon as the cover flow appeared.
            if !holds { Self.mixable(AVAudioSession.sharedInstance()) }
            load()
            guard !holds, let engine, !engine.isRunning else { return }
            start(engine)
        }
    }

    /// The cover flow went off screen. The engine keeps running for `idlePause`, so a room
    /// visit and back costs no stop and start; after that it pauses (keeping what prepare()
    /// set up), unless the cover flow came back in between.
    @MainActor func rest() {
        guard Self.soundOn else { return }
        queue.async { [self] in
            onScreen = false
            restCount += 1
            let mine = restCount
            queue.asyncAfter(deadline: .now() + Self.idlePause) { [self] in
                guard !onScreen, restCount == mine, let engine, engine.isRunning else { return }
                engine.pause()
                log.notice("click: engine paused after \(Self.idlePause, privacy: .public) s off screen")
            }
        }
    }

    @MainActor func play() {
        // The tap at once, on this frame; the next one prepared.
        haptic.impactOccurred(intensity: Self.hapticIntensity)
        haptic.prepare()
        // Playing or paused in the mini player: the session stays the episode's (else the lock
        // screen loses it, and its play button with it); the tap alone.
        if EpisodePlayer.holdsSession, AVAudioSession.sharedInstance().category != .ambient { return }
        guard Self.soundOn, enqueue() else { return }
        queue.async { [self] in
            defer { dequeue() }
            // The session first, then the engine (#276).
            Self.takeAmbient(AVAudioSession.sharedInstance(), stopping: engine)
            load()
            guard let buffer, let engine, !players.isEmpty, start(engine) else { return }
            let player = players[next]
            next = (next + 1) % players.count
            player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        }
    }

    /// Counts a click in, or says no when `maxPending` already wait: the queue is stuck.
    private func enqueue() -> Bool {
        pendingLock.lock(); defer { pendingLock.unlock() }
        guard pending < Self.maxPending else { return false }
        pending += 1
        return true
    }

    private func dequeue() {
        pendingLock.lock(); pending -= 1; pendingLock.unlock()
    }

    /// A video or podcast left the session in .playback, which ignores the silent switch: back
    /// to .ambient before the tock, the engine stopped first (a category change under a running
    /// engine stops it anyway). On `queue`; a test calls it without an engine, since a simulator's
    /// audio server on a loaded CI Mac deadlocks the engine.
    static func takeAmbient(_ session: AVAudioSession, stopping engine: AVAudioEngine?) {
        guard !isMixable(session) else { return }
        engine?.stop()
        mixable(session)
    }

    /// The app's quiet default (#276: for testers, opening the app paused what another
    /// app was playing): .ambient mixed with others, so nothing but a real play of
    /// an episode or a voice message (.playback) ever pauses another app's audio. Set at launch
    /// without activating, and before the click's engine is built. Only when it changes: each
    /// set is a call to the audio server.
    static func mixable(_ session: AVAudioSession) {
        guard !isMixable(session) else { return }
        try? session.setCategory(.ambient, options: .mixWithOthers)
    }

    static func isMixable(_ session: AVAudioSession) -> Bool {
        session.category == .ambient && session.categoryOptions.contains(.mixWithOthers)
    }

    /// The tock and the engine with a dozen players, once. On `queue`.
    private func load() {
        guard engine == nil else { return }
        // The hardware's own rate, so the mixer has nothing to convert; 48 kHz before a session.
        let rate = AVAudioSession.sharedInstance().sampleRate > 0 ? AVAudioSession.sharedInstance().sampleRate : 48_000
        guard let buffer = Self.tock(sampleRate: rate) else { log.error("click: no buffer for the tock"); return }
        self.buffer = buffer
        let engine = AVAudioEngine()
        // A dozen, so even a race of 40 covers a second never cuts a click short.
        for _ in 0..<12 {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
            players.append(player)
        }
        engine.prepare()
        self.engine = engine
        log.notice("click: tock of \(buffer.frameLength, privacy: .public) frames at \(rate, privacy: .public) Hz")
        // A route or sample-rate change (a video, headphones) stops the engine. Its players are
        // connected again, and the next click starts it.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                guard let engine = self.engine, let buffer = self.buffer else { return }
                self.log.notice("click: audio configuration changed, players reconnected")
                // The engine stopped itself; a stop on top is one more call to the server.
                if engine.isRunning { engine.stop() }
                for player in self.players { engine.connect(player, to: engine.mainMixerNode, format: buffer.format) }
                engine.prepare()
            }
        }
        // The audio server restarted: this engine is dead. The next click builds a new one.
        resetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                self.log.notice("click: audio server reset, engine dropped")
                self.dropEngine()
            }
        }
    }

    /// Forgets the engine and its players without a call to the server. On `queue`.
    private func dropEngine() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        if let resetObserver { NotificationCenter.default.removeObserver(resetObserver) }
        configurationObserver = nil
        resetObserver = nil
        engine = nil
        players = []
        next = 0
    }

    /// The tock, mono: a sine at `frequency` mixed with a share of noise, rising over `attack`
    /// and decaying exponentially to -60 dB at `length`, its peak at `gain`.
    static func tock(sampleRate rate: Double) -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return nil }
        let frames = AVAudioFrameCount((length * rate).rounded(.up))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frames
        // -60 dB at the end: e^(-length / tau) = 0.001.
        let tau = length / Foundation.log(1000)
        var seed: UInt32 = 0x9E37_79B9
        for i in 0..<Int(frames) {
            let t = Double(i) / rate
            let rise = min(t / attack, 1)
            let envelope = rise * exp(-t / tau)
            // A fixed seed: the same tock every time and in every build.
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let white = Double(seed >> 8) / Double(1 << 24) * 2 - 1
            let wave = (1 - noise) * sin(2 * .pi * frequency * t) + noise * white
            samples[i] = Float(envelope * wave)
        }
        // `gain` is the peak, whatever the shape.
        var peak: Float = 0
        for i in 0..<Int(frames) { peak = max(peak, abs(samples[i])) }
        if peak > 0 { for i in 0..<Int(frames) { samples[i] *= gain / peak } }
        return buffer
    }

    /// The session active and the engine running, its players ready. On `queue`.
    @discardableResult
    private func start(_ engine: AVAudioEngine) -> Bool {
        guard !engine.isRunning else { return true }
        do { try AVAudioSession.sharedInstance().setActive(true); try engine.start() } catch {
            log.error("click: engine did not start: \(error.localizedDescription, privacy: .public)")
            return false
        }
        players.forEach { $0.play() }
        return true
    }
}

/// Where the cover flow stands, for `CoverFlowSnap`. A plain class, so following the scroll
/// re-renders nothing.
final class CoverFlowScroll: @unchecked Sendable {
    /// The scroll view's content offset; nil until it first reports one.
    var offset: CGFloat?
    /// The cover the last click was for.
    var clicked: Int?
    /// How much further this flick carries: 1, and more for each flick while it still spins.
    var boost: CGFloat = 1
    /// The UIScrollView under the row, from `ScrollDeceleration`.
    weak var view: UIScrollView?
    /// The row's own deceleration, which every drag starts from.
    var baseRate: CGFloat?

    /// Back to the row's own deceleration when a finger takes the row.
    func resetRate() {
        if let view, let baseRate { view.decelerationRate = UIScrollView.DecelerationRate(rawValue: baseRate) }
    }

    /// An even slowdown to the landing point (Thorsten, 2026-12-04: "improve the slowdown at the
    /// end … more even"). The friction curve's carry moves a flick's landing nearer or further
    /// than the scroll view's own glide; UIKit then bent its curve to meet it, braking harder at
    /// the end. This sets the deceleration so the glide's own curve ends there: one exponential
    /// slowdown from release to rest. With the same release speed, a glide's length goes with
    /// rate / (1 - rate).
    func decelerate(towards distance: CGFloat, natural: CGFloat) {
        guard let view, distance > 1, natural > 1 else { return }
        let rate = view.decelerationRate.rawValue
        let k = rate / (1 - rate) * distance / natural
        view.decelerationRate = UIScrollView.DecelerationRate(rawValue: min(max(k / (1 + k), 0.985), 0.9997))
    }
}

/// Sets the deceleration of the UIScrollView around it; SwiftUI has no modifier for it. nil
/// leaves the scroll view's own.
struct ScrollDeceleration: UIViewRepresentable {
    let rate: CGFloat?
    /// Gets the scroll view and the rate, for `CoverFlowScroll.decelerate`.
    var scroll: CoverFlowScroll?

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard let rate else { return }
        // The scroll view is an ancestor once the view is in the hierarchy, a moment after.
        DispatchQueue.main.async {
            var next = view.superview
            while let candidate = next, !(candidate is UIScrollView) { next = candidate.superview }
            guard let found = next as? UIScrollView else { return }
            found.decelerationRate = UIScrollView.DecelerationRate(rawValue: rate)
            scroll?.view = found
            scroll?.baseRate = rate
        }
    }
}

/// Lands a scroll on a card, with the flick's own momentum stretched by `inertia`.
struct CoverFlowSnap: ScrollTargetBehavior {
    let stride: CGFloat
    let count: Int
    /// The content margin: at offset -margin the first card stands in the centre.
    let margin: CGFloat
    let inertia: CGFloat
    /// The share of a slow flick's glide it keeps; a fast one keeps all (`EpisodeCoverFlow`).
    let slowCarry: CGFloat
    let fastCarry: CGFloat
    let slowReach: CGFloat
    let fastReach: CGFloat
    /// At most this many cards from the one the flick was released over; nil, no limit.
    let maxCards: Int?
    let scroll: CoverFlowScroll

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard count > 0 else { return }
        // The target counts from the start of the content margin, the offset from the first
        // card's leading edge: at offset -margin the target is 0 and the first card centred.
        let proposed = target.rect.minX - margin
        let now = scroll.offset ?? proposed
        // Only a flick carries further; a tap's scroll or a slow release lands where it aims.
        let reach = abs(proposed - now)
        let fast = min(max((reach - slowReach) / (fastReach - slowReach), 0), 1)
        let eased = fast * fast * (3 - 2 * fast)
        let carry = context.velocity.dx == 0 ? 1 : inertia * (slowCarry + (fastCarry - slowCarry) * eased) * scroll.boost
        let landing = now + (proposed - now) * carry + margin
        var index = (landing / stride).rounded()
        if let maxCards {
            let released = ((now + margin) / stride).rounded()
            index = min(max(index, released - CGFloat(maxCards)), released + CGFloat(maxCards))
        }
        index = min(max(index, 0), CGFloat(count - 1))
        target.rect.origin.x = index * stride
        scroll.decelerate(towards: abs(index * stride - (now + margin)), natural: abs(proposed - now))
    }
}

/// How the cover flow tells a podcast from a video (Thorsten, 2026-12-06: "3 Designvarianten").
/// Debug builds pick one with a long press on "#one" (or `-coverflowStyle <raw value>` at launch);
/// every other build shows `.standard`. Thorsten chose D (2026-12-06).
enum CoverFlowStyle: String, CaseIterable, Identifiable {
    case heute, farbe, mitte, badge, dauer, film
    static let key = "coverflowStyle"
    static let standard = CoverFlowStyle.dauer
    var id: String { rawValue }
    var title: String {
        switch self {
        case .heute: "Vorher · Form + Kreis"
        case .farbe: "A · Video-Icon rot"
        case .mitte: "B · Play-Button mittig"
        case .badge: "C · Badge in der Ecke"
        case .dauer: "D · Dauer mit Icon (Standard)"
        case .film: "E · Filmstreifen"
        }
    }
}

/// One episode in the cover flow: the poster with "Folge N", the title and "Weiter ab", "Gesehen"
/// or the date laid over its lower part (Thorsten, 2026-12-02: the text as an overlay over the
/// video, not under it), and the poster mirrored below it, fading out, as in the original Cover
/// Flow.
struct EpisodeCard: View {
    static let posterHeight: CGFloat = 147
    static let ratio = EpisodeCoverFlow.cardWidth / posterHeight
    /// Shorter, so the cover flow takes less height (Thorsten, 2026-12-06; was 56).
    static let reflectionHeight: CGFloat = 34
    static let height: CGFloat = posterHeight + 2 + reflectionHeight
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    /// The centred card in the cover flow: only it shows its text, the ones behind just the poster.
    var front = true

    @AppStorage(CoverFlowStyle.key) private var storedStyle = CoverFlowStyle.standard.rawValue

    /// Debug builds follow the hidden switch; every other build shows the standard, D.
    private var style: CoverFlowStyle {
        #if DEBUG
        CoverFlowStyle(rawValue: storedStyle) ?? .standard
        #else
        .standard
        #endif
    }

    var body: some View {
        VStack(spacing: 2) {
            poster
            reflection
        }
        .frame(height: Self.height, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var poster: some View {
        if style == .film && !episode.isAudio {
            filmStrip
        } else {
            // A podcast square, a video 3:2: audio and video tell apart by their shape (Thorsten,
            // 2026-12-06: "unterschiedliche Aspect Ratio").
            EpisodePoster(episode: episode, entry: entry, showsNew: false, showsDuration: false,
                          ratio: episode.isAudio ? 1 : Self.ratio, caption: AnyView(caption))
                .frame(width: width)
                .overlay { centrePlay }
                // Audio or video at a glance (Thorsten, 2026-12-06): a podcast carries the
                // headphones, as in the list; a video the play mark.
                .overlay(alignment: .topLeading) { cornerMark }
                .overlay(alignment: .topTrailing) { durationPill }
        }
    }

    private var typeSymbol: String { episode.isAudio ? "headphones" : "play.fill" }
    private var typeName: String { episode.isAudio ? "Podcast" : "Video" }

    /// The mark in the top-left corner: today's dark circle, A's coloured one, C's corner badge.
    @ViewBuilder private var cornerMark: some View {
        switch style {
        case .heute, .film:
            circleMark(fill: .black.opacity(0.55), size: 26)
        case .farbe:
            // A: the video's mark in the #one red, larger; the podcast's stays dark.
            circleMark(fill: episode.isAudio ? .black.opacity(0.55) : Theme.coral, size: 32)
                .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
        case .mitte:
            // B: the video carries the play button in the middle; only the podcast a corner mark.
            if episode.isAudio { circleMark(fill: .black.opacity(0.55), size: 26) }
        case .badge:
            // C: a badge that sits in the card's corner, as the App Store's and Photos' do.
            HStack(spacing: 4) {
                Image(systemName: typeSymbol).font(.system(size: 10, weight: .bold))
                Text(typeName.uppercased()).font(.system(size: 11, weight: .heavy)).tracking(0.4)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(episode.isAudio ? AnyShapeStyle(.black.opacity(0.6)) : AnyShapeStyle(Theme.coral),
                        in: UnevenRoundedRectangle(bottomTrailingRadius: 10))
            .accessibilityLabel(typeName)
        case .dauer:
            EmptyView()
        }
    }

    private func circleMark(fill: Color, size: CGFloat) -> some View {
        Image(systemName: typeSymbol)
            .font(.system(size: size * 0.46, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .padding(7)
            .accessibilityLabel(typeName)
    }

    /// B: a frosted play button in the middle of a video, as Photos and the TV app show one.
    @ViewBuilder private var centrePlay: some View {
        if style == .mitte && !episode.isAudio {
            Image(systemName: "play.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: 2)
                .frame(width: 48, height: 48)
                .background(.ultraThinMaterial, in: Circle())
                // A shade under the frost, so the button holds on a light picture too.
                .background(.black.opacity(0.3), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                .environment(\.colorScheme, .dark)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                // Above the caption on the centred card; in the middle on the ones behind.
                .offset(y: front ? -28 : 0)
                .animation(.easeOut(duration: 0.15), value: front)
                .accessibilityLabel("Video")
        }
    }

    /// D: the length with the type's symbol in the top-right corner, "▶ 25:32" or "🎧 45 Min".
    /// D: the length with the type's symbol in the top-right corner (EpisodeLengthBadge).
    @ViewBuilder private var durationPill: some View {
        if style == .dauer { EpisodeLengthBadge(episode: episode, entry: entry).padding(7) }
    }

    /// The length for D's badge: what the player measured (kept and synced with the progress),
    /// else the route's `duration_s`; nil when neither knows one. A podcast without the upload
    /// center's manifest has no `duration_s` from the route.
    nonisolated static func length(_ episode: Episode, _ entry: PlaybackProgress.Entry?) -> Double? {
        if let measured = entry?.duration, measured > 0 { return measured }
        if let route = episode.durationS, route > 0 { return Double(route) }
        return nil
    }

    /// E: a video framed as a strip of film, perforated along the top and the foot.
    private var filmStrip: some View {
        let band: CGFloat = 12
        return VStack(spacing: 0) {
            sprockets(band)
            EpisodePoster(episode: episode, entry: entry, showsNew: false, corner: 0, showsDuration: false,
                          ratio: width / (Self.posterHeight - 2 * band), caption: AnyView(caption))
            sprockets(band)
        }
        .frame(width: width)
        .background(Color(white: 0.07))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Size.corner))
        .accessibilityLabel("Video")
    }

    private func sprockets(_ band: CGFloat) -> some View {
        HStack(spacing: 7) {
            ForEach(0..<14, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1.5).fill(.white.opacity(0.8)).frame(width: 8, height: 5)
            }
        }
        .frame(width: width, height: band)
        .clipped()
        .accessibilityHidden(true)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let label = headline {
                Text(label)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            // Larger (Thorsten, 2026-12-04: "Episodetitel Font-Size bitte größer"; was 15).
            Text(style == .dauer && episode.isAudio ? episode.titleWithoutWeek : episode.title)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
            // D has the length in its badge: two lines, no third (Thorsten, 2026-12-06).
            if style != .dauer {
                Text(status)
                    .font(.system(size: 12, weight: entry?.started == true ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
        .padding(.horizontal, 10)
        .padding(.top, 28)
        .padding(.bottom, entry?.started == true ? 12 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        // Behind the centred card the text would be turned away: the poster alone.
        .opacity(front ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: front)
    }

    /// The small line above the title: "KW 48/2026", or "Folge 525 · 3. Nov. 2026". No "Podcast" in the
    /// cover flow (2026-12-08): the headphones badge says it already.
    private var headline: String? {
        if episode.isAudio { return episode.weekLabel }
        guard style == .dauer else { return episode.kindLabel }
        let parts = [episode.numberLabel, episode.shortDateLabel].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A podcast's card is square, a video's 3:2.
    private var width: CGFloat { episode.isAudio ? Self.posterHeight : EpisodeCoverFlow.cardWidth }

    /// The poster upside down under the card, fading to nothing.
    private var reflection: some View {
        Rectangle().fill(Theme.coralSoft)
            .frame(width: width, height: Self.posterHeight)
            .overlay {
                if let poster = episode.poster { CachedPoster(url: poster) }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: Theme.Size.corner))
            .scaleEffect(x: 1, y: -1)
            .frame(height: Self.reflectionHeight, alignment: .top)
            .clipped()
            .mask(LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
    }

    /// "Weiter ab 6:12", "Gesehen" (from 95 %), else the date, then the length.
    /// What VoiceOver reads for a card: "Folge 527, Fokus-Modi, die wirklich helfen, Di., 17. Nov. · 25:32".
    static func label(_ episode: Episode, _ entry: PlaybackProgress.Entry?) -> String {
        ([episode.spokenKindLabel, episode.title, status(episode, entry)] as [String?]).compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var status: String { Self.status(episode, entry) }

    private static func status(_ episode: Episode, _ entry: PlaybackProgress.Entry?) -> String {
        var parts: [String] = []
        if let resume = entry?.resumeLabel { parts.append(resume) }
        else if entry?.finished == true { parts.append("Gesehen") }
        else if !episode.dateLabel.isEmpty { parts.append(episode.dateLabel) }
        if let seconds = episode.length(entry: entry) { parts.append(Episode.duration(seconds)) }
        return parts.joined(separator: " · ")
    }
}

/// The #one rooms under the cover flow as tiles, two side by side, with no heading over them
/// (Thorsten, 2026-12-02: live has three rooms, "a layout that avoids the headline"; the design
/// canvas, "Kacheln 2×2"). Each tile: Philip's icon, "#name", the unread count; no message line.
/// A tile with unread messages is red-tinted, its icon red.
extension OneRooms {
    /// "Alle Videos und Folgen" (when there are episodes), Threads (once there are yours or named
    /// ones in #one) and the rooms. On the hub the first two are full-width tiles at half height
    /// above the rooms two by two (Thorsten, 2026-12-06); the iPad's Mediathek lists Threads as a
    /// tile among the rooms and names "Alle" in its shelves instead (`videos: false, wide: false`).
    @MainActor
    static func items(session: ChatSession, roomList: RoomListModel, forYou: ForYouModel, router: Router,
                      videos: Bool, wide: Bool) -> [Item] {
        var items: [Item] = []
        if videos {
            items.append(.init(id: "videos", name: VideosNames.tile, threads: true, wide: wide,
                               accessibilityID: "one.videos.all") { [router] in router.places.chatPath.append(.videos) })
        }
        // Every named thread is listed.
        let rooms = Set(session.oneRooms.map(\.id))
        let threads = forYou.threads.filter { rooms.contains($0.roomID) }
        let named = forYou.threadNames.keys.contains { rooms.contains(String($0.split(separator: "|").first ?? "")) }
        let news = router.threadsMark
        // Read, a thread the reader never wrote in is listed all the same: the tile stays.
        let hasThreads = ChatNewsStore.shared.rooms.values.contains { room in
            rooms.contains(room.id) && room.threads.contains { !$0.replies.isEmpty }
        }
        // Aufholen (hub#202): always in its place, so nothing below it moves (ios#639).
        let catchUp = CatchUpGroups.wayIn(.shared, roomIDs: session.catchUpRoomIDs)
        items.append(.init(id: "catchup", name: "Aufholen", threads: true, wide: wide, detail: catchUp.line,
                           opens: catchUp.hasNews, spoken: catchUp.spoken,
                           accessibilityID: "one.catchup") { [router] in router.openCatchUp() })
        // Without a connection after a start: those the phone knows (ios#596).
        let hasKept = !rooms.isDisjoint(with: ChatThreadsKept.shared.roomsWithThreads)
        if !threads.isEmpty || named || news != .none || hasThreads || hasKept {
            items.append(.init(id: "threads", name: "Threads", threads: true, wide: wide,
                               mark: news,
                               accessibilityID: "one.threads") { [router] in router.openThreadsList() })
        }
        // Direkt (hub#234): the conversations of two, only while direct messages are on.
        if session.directMessages.isOn {
            items.append(.init(id: "direct", name: DirectMessagesTexts.title, threads: true, wide: wide,
                               mark: router.directMark, spoken: DirectMessagesTexts.spoken(router.directMark),
                               accessibilityID: "one.direct") { [router] in router.openDirects() })
        }
        for room in OneRoomList.rooms(session.oneRooms, in: .tiles) {
            items.append(.init(id: room.id, name: room.name, threads: false,
                               mark: RoomSummary.mark(room.id, roomList.rooms.first { $0.id == room.id }),
                               setMark: room.locked ? nil : { [session] in session.markRoom(room.id, unread: $0) },
                               readAll: { [session] in session.markAllRoomsRead() },
                               accessibilityID: "one.room.\(room.name)") { [router] in router.openChat(roomID: room.id) })
        }
        return items
    }
}

/// The hub's tiles, drawn again on their own when the news move: a mark can come after the room list
/// that caused it, and the cover flow above has nothing to do with it (ios#551).
struct OneRoomTiles: View {
    let items: () -> [OneRooms.Item]
    @ObservedObject var news = ChatNewsStore.shared
    @ObservedObject var kept = ChatThreadsKept.shared

    var body: some View { OneRooms(items: items()) }
}

struct OneRooms: View {
    struct Item: Identifiable {
        let id: String
        let name: String
        let threads: Bool
        /// Full width at half height, above the rooms (videos, Threads).
        var wide = false
        /// A wide tile's line beside its name ("3 Räume, 4 Threads").
        var detail: String? = nil
        /// False: a wide tile that stands in its place and leads nowhere now ("Aufholen" without news).
        var opens = true
        var mark: ChatNews.Mark = .none
        /// What VoiceOver says of the mark where its own words do not fit.
        var spoken: String? = nil
        /// A room's menu (RoomMarkMenu). Nil: no menu.
        var setMark: ((_ unread: Bool) -> Void)? = nil
        var readAll: () -> Void = {}
        let accessibilityID: String
        let open: () -> Void
    }

    let items: [Item]
    @ObservedObject private var steps = ChatSteps.shared
    /// Two by two on the iPhone; the iPad's Mediathek fills its width with tiles of 200 pt or more.
    var columns: [GridItem] = Array(repeating: GridItem(.flexible(), spacing: 10), count: 2)

    init(items: [Item], columns: [GridItem] = Array(repeating: GridItem(.flexible(), spacing: 10), count: 2)) {
        self.items = items
        self.columns = columns
    }

    var body: some View {
        // A wider gap after each wide tile, so they stand apart from the rooms (2026-12-06).
        VStack(spacing: 16) {
            ForEach(items.filter(\.wide)) { item in
                if item.opens {
                    Button(action: item.open) { wideTile(item) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(item.accessibilityID)
                } else {
                    wideTile(item).accessibilityIdentifier(item.accessibilityID)
                }
            }
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(items.filter { !$0.wide }) { item in
                    Button(action: item.open) { tile(item) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let setMark = item.setMark {
                                RoomMarkMenu(roomID: item.id, mark: item.mark, anyNews: items.contains { $0.setMark != nil && $0.mark != .none },
                                             setMark: setMark, readAll: item.readAll)
                            }
                        }
                        .accessibilityIdentifier(item.accessibilityID)
                }
            }
        }
        .padding(.horizontal, Theme.Space.page)
    }

    /// A full-width tile at half a room tile's height: icon, name, badge, chevron.
    private func wideTile(_ item: Item) -> some View {
        HStack(spacing: 12) {
            OneRoomIcon.image(Self.symbol(item))
                .font(.system(size: 20))
                .foregroundStyle(iconColor(item))
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(item.name)
                .font(.system(size: 17, weight: nameWeight(item)))
                .foregroundStyle(nameColor(item))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let detail = item.detail {
                Text(detail).font(.system(size: 14)).foregroundStyle(Theme.ink3).lineLimit(1)
            }
            NewsMark(mark: item.mark).frame(minWidth: 22, minHeight: 22)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.ink3)
                .opacity(item.opens ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        // 20 % above half a room tile (Thorsten, 2026-12-06).
        .frame(maxWidth: .infinity, minHeight: 55, maxHeight: 55)
        .background(background(item), in: CardShape.shape)
        .contentShape(CardShape.shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spoken ?? NewsMark.spoken([item.name, item.detail].compactMap(\.self).joined(separator: ", "), item.mark))
    }

    private func tile(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                OneRoomIcon.image(Self.symbol(item))
                    .font(.system(size: 22))
                    // The tiles' icons in the #one red, their "#" grey (Thorsten, 2026-12-06).
                    .foregroundStyle(iconColor(item))
                    .frame(height: 26)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                NewsMark(mark: item.mark).frame(minWidth: 22, minHeight: 22)
            }
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                (item.threads ? Text(item.name) : Text("#" + item.name))
                    .font(.system(size: 17, weight: nameWeight(item)))
                    .foregroundStyle(nameColor(item))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                ChatStepSign(step: step(item)).foregroundStyle(Theme.ink3)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 83, maxHeight: 83, alignment: .topLeading)
        .background(background(item), in: CardShape.shape)
        .contentShape(CardShape.shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NewsMark.spoken(item.threads ? item.name : "#" + item.name, item.mark))
        .accessibilityValue(ChatStepSign.spoken(step(item)) ?? "")
    }

    /// The room's step; the Threads and video tiles have none.
    private func step(_ item: Item) -> ChatStep? { item.threads ? nil : steps.room(item.id) }

    // MARK: Looks (ios#460, design C3)

    /// C3: the same ground, grey icon and bold ink name for read and new; red only for the marks.
    private func background(_ item: Item) -> Color { Theme.surface }
    private func iconColor(_ item: Item) -> Color { item.opens ? Theme.ink2 : Theme.ink3 }
    private func nameColor(_ item: Item) -> Color { step(item) == .muted ? Theme.ink3 : Theme.ink }
    private func nameWeight(_ item: Item) -> Font.Weight { .bold }

    /// Philip's icons per room; a plain number sign for a room he named none for.
    static func symbol(_ item: Item) -> String {
        if item.id == "videos" { return "play.rectangle.on.rectangle" }
        if item.id == "catchup" { return "square.stack" }
        if item.id == "direct" { return "bubble.left" }
        if item.threads { return "bubble.left.and.text.bubble.right" }
        return OneRoomIcon.symbol(forRoom: item.name)
    }

    /// "09:12" today, "gestern", else the day ("17. Nov.").
    static func time(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) }
        if calendar.isDateInYesterday(date) { return "gestern" }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "de_DE")))
    }
}
