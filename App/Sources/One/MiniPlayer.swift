import CoreImage
import SwiftUI

/// The episode that plays, as a card above the tab bar on every tab, as in Spotify (Thorsten,
/// 2026-12-06, with Spotify's screen as the model): full width, its background the cover's colour
/// darkened, the cover left, title and "Folge 527" in white, AirPlay and play or pause right, a
/// thin line along the foot for how far it is. A tap opens its page in #one; the × or a swipe down ends it.
struct MiniPlayerHost: ViewModifier {
    @ObservedObject var players: EpisodePlayers
    @ObservedObject var router: Router
    @ObservedObject private var keyboard = KeyboardPresence.shared

    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Above the floating tab bar (iOS 26: about 62 pt over the bottom safe area).
    private static let overTabBar: CGFloat = 66
    /// On an iPad's regular-width window: a card this wide in the bottom trailing corner, since
    /// the tab bar stands at the top there (iPad design B, Thorsten 2026-12-06).
    static let cornerWidth: CGFloat = 400

    /// The room the tabs keep clear for it above the tab bar while it shows (#203, Kyrios
    /// 2026-12-07: "Der überdeckt auch an vielen Stellen die UI"): its 62 pt and a gap.
    static let room: CGFloat = 70

    /// Whether it shows over the selected tab: something plays, its own page is not open, and
    /// the tab is not Ich. In Ich it never shows (Thorsten, 2026-12-07: it covered "Abmelden");
    /// the episode plays on and the card is back on the next tab.
    static func isShown(_ players: EpisodePlayers, router: Router) -> Bool {
        // Not while a video shows in the system's small window (#243).
        guard let player = players.nowPlaying, router.tab != .me, !players.nowPlayingInPictureInPicture else { return false }
        return !showsOwnPage(player, router: router)
    }

    /// The card: a podcast, or a video where the system's Picture in Picture is switched off (a
    /// playing video goes into Picture in Picture; Thorsten, 2026-12-09).
    /// Not while the keyboard is up (#304): the card rode up with it and sat where the reply
    /// field of a room or a discussion goes. The episode plays on; the card is back with the
    /// keyboard gone.
    static func showsCard(_ players: EpisodePlayers, router: Router) -> Bool {
        isShown(players, router: router) && !KeyboardPresence.shared.isUp
    }

    func body(content: Content) -> some View {
        let corner = MediathekLayout.applies(sizeClass)
        return content.overlay(alignment: corner ? .bottomTrailing : .bottom) {
            if let player = players.nowPlaying, Self.showsCard(players, router: router) {
                MiniPlayer(player: player, router: router, players: players)
                    .frame(maxWidth: corner ? Self.cornerWidth : .infinity)
                    // Where the corner card stands, for the screens beside and under it (#385).
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { MiniPlayerCard.shared.frame = $0 }
                    .padding(.horizontal, corner ? 20 : 8)
                    .padding(.bottom, corner ? 20 : Self.overTabBar)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: players.nowPlaying != nil)
        .animation(.spring(duration: 0.35), value: Self.isShown(players, router: router))
        .animation(.easeOut(duration: 0.2), value: keyboard.isUp)
    }

    /// Its own page is open, with the full controls: no mini player over them (Thorsten,
    /// 2026-12-06; as Spotify hides it under the open player). A search's video page too.
    private static func showsOwnPage(_ player: EpisodePlayer, router: Router) -> Bool {
        guard let episode = player.episode else { return false }
        return router.watching == episode
    }
}

/// A tab's content keeps the mini player's room clear at the bottom while it shows: lists end
/// above it, a composer or the search field sits above it, the blog page's end clears it
/// (BlogHome reads the safe area). On every tab's root, from MainView, and on every screen a
/// tab's NavigationStack pushes (`miniPlayerRoom`): the padding on the stack reaches only its
/// root, so a room's composer and the Threads list's end stayed under the card (#242).
///
/// On an iPad's regular-width window the card is a corner card (MiniPlayerHost): a screen keeps
/// room only when it stands under the card, and only as much as the card's real height needs
/// (#385). The wide layout's list tabs keep it per column (LazyTab, WideListDetail), so the list
/// beside the open room or thread keeps its height.
struct MiniPlayerRoom: ViewModifier {
    @ObservedObject var players: EpisodePlayers
    @ObservedObject var router: Router
    /// With the keyboard up the card is gone, and so is its room: the field sits on the keyboard.
    @ObservedObject private var keyboard = KeyboardPresence.shared
    @ObservedObject private var card = MiniPlayerCard.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// This screen's frame in the window, and its foot without the safe area below it.
    @State private var place = MiniPlayerCard.Place()
    /// False: the screen's columns keep the room themselves (the wide layout's list tabs).
    var on = true

    /// Between the card's top and what ends above it.
    static let gap: CGFloat = 8

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.bottom, room)
            .onGeometryChange(for: MiniPlayerCard.Place.self) { proxy in
                let frame = proxy.frame(in: .global)
                return .init(frame: frame, foot: frame.maxY - proxy.safeAreaInsets.bottom)
            } action: { place = $0 }
    }

    private var room: CGFloat {
        guard on, MiniPlayerHost.showsCard(players, router: router) else { return 0 }
        guard MediathekLayout.applies(sizeClass) else { return MiniPlayerHost.room }
        return Self.cornerRoom(screen: place.frame, foot: place.foot, card: card.frame)
    }

    /// The room a screen keeps for the corner card: none beside it, else from the card's top
    /// (and a gap) down to the screen's foot. Before the card is measured, none.
    static func cornerRoom(screen: CGRect, foot: CGFloat, card: CGRect) -> CGFloat {
        guard !card.isEmpty, screen.maxX > card.minX, screen.minX < card.maxX else { return 0 }
        return max(0, foot - card.minY + gap)
    }
}

/// The corner card's frame in the window, measured by MiniPlayerHost (#385).
@MainActor
final class MiniPlayerCard: ObservableObject {
    static let shared = MiniPlayerCard()
    @Published var frame: CGRect = .zero

    struct Place: Equatable {
        var frame: CGRect = .zero
        var foot: CGFloat = 0
    }
}

extension View {
    /// The mini player's room on a screen a tab's NavigationStack pushes (MiniPlayerRoom).
    func miniPlayerRoom(_ router: Router) -> some View {
        modifier(MiniPlayerRoom(players: EpisodePlayers.shared, router: router))
    }
}

struct MiniPlayer: View {
    @ObservedObject var player: EpisodePlayer
    let router: Router
    let players: EpisodePlayers
    @State private var tint = Color(white: 0.22)
    @State private var drag: CGFloat = 0

    var body: some View {
        if let episode = player.episode {
            HStack(spacing: 12) {
                Button { open(episode) } label: {
                    HStack(spacing: 12) {
                        Rectangle().fill(.white.opacity(0.1))
                            .overlay { if let poster = episode.poster { CachedPoster(url: poster) } }
                            .frame(width: 46, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(episode.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(episode.kindLabel ?? "")
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(episode.title), öffnen")

                AirPlayButton(tint: .white)
                    .frame(width: 34, height: 34)

                Button { player.togglePlay() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .waitsForPlaybackConfirmation(!player.playing)
                .accessibilityLabel(player.playing ? "Pause" : "Abspielen")
                .accessibilityIdentifier("miniplayer.play")

                // Ends it, as a swipe down does (Thorsten, 2026-12-06: a small ×, as YouTube has).
                Button { players.dismissNowPlaying() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 32, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Wiedergabe beenden")
                .accessibilityIdentifier("miniplayer.close")
            }
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .frame(height: 62)
            .background(tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottom) { MiniProgress(player: player).padding(.horizontal, 10) }
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .offset(y: max(0, drag))
            .gesture(DragGesture(minimumDistance: 12)
                .onChanged { drag = $0.translation.height }
                .onEnded { value in
                    if value.translation.height > 50 { players.dismissNowPlaying() }
                    withAnimation(.spring(duration: 0.3)) { drag = 0 }
                })
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("miniplayer")
            .accessibilityAction(named: Text("Wiedergabe beenden")) { players.dismissNowPlaying() }
            .task(id: episode.poster) { await tintFromCover(episode) }
        }
    }

    /// Its page: a video's page over everything, a podcast's in #one.
    private func open(_ episode: Episode) {
        router.openEpisode(episode)
    }

    /// The cover's average colour, darkened so white text reads on it.
    private func tintFromCover(_ episode: Episode) async {
        guard let poster = episode.poster, let image = await PosterCache.shared.image(poster),
              let color = await Task.detached(priority: .utility, operation: { Self.average(image) }).value else { return }
        withAnimation(.easeOut(duration: 0.3)) { tint = color }
    }

    nonisolated private static func average(_ image: UIImage) -> Color? {
        guard let input = CIImage(image: image),
              let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)]),
              let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(output, toBitmap: &pixel, rowBytes: 4,
                                                                  bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        // Darkened to at most 45 % brightness: the text stays white and readable.
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
            .getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Color(hue: hue, saturation: min(saturation * 1.1, 0.8), brightness: min(brightness, 0.45))
    }
}

/// The thin line along the card's foot: how much has played.
private struct MiniProgress: View {
    @ObservedObject var player: EpisodePlayer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white)
                        .frame(width: proxy.size.width * (player.duration > 0 ? min(1, player.position / player.duration) : 0))
                }
            }
            .frame(height: 2)
        }
        .accessibilityHidden(true)
    }
}


/// Whether the software keyboard is on screen, from UIKit's notifications. A hardware keyboard
/// shows none, so `isUp` stays false and the mini player stays (#304).
@MainActor
final class KeyboardPresence: ObservableObject {
    static let shared = KeyboardPresence()
    @Published private(set) var isUp = false
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] note in
                let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
                MainActor.assumeIsolated {
                    let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.bounds }.first ?? frame
                    self?.set(Self.covers(frame, screen: screen))
                }
            },
            center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.set(false) }
            },
        ]
    }

    func set(_ up: Bool) {
        if isUp != up { isUp = up }
    }

    /// A keyboard frame that takes real room on screen: a hardware keyboard's shortcut bar is a
    /// sliver, and its hidden keyboard is reported below the screen.
    nonisolated static func covers(_ frame: CGRect, screen: CGRect) -> Bool {
        screen.intersection(frame).height > 100
    }
}
