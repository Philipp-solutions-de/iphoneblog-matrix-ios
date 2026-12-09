import CoreImage
import SwiftUI

/// The episode that plays, as a card above the tab bar on every tab, as in Spotify (Thorsten,
/// 2026-12-06, with Spotify's screen as the model): full width, its background the cover's colour
/// darkened, the cover left, title and "Folge 527" in white, AirPlay and play or pause right, a
/// thin line along the foot for how far it is. A tap opens its page in #one; the × or a swipe down ends it.
struct MiniPlayerHost: ViewModifier {
    @ObservedObject var players: EpisodePlayers
    @ObservedObject var router: Router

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

    /// A video plays in a small floating picture instead of the card, as YouTube's (Thorsten,
    /// 2026-12-09); the card is for podcasts.
    static func showsCard(_ players: EpisodePlayers, router: Router) -> Bool {
        isShown(players, router: router) && players.nowPlaying?.episode?.isAudio == true
    }

    func body(content: Content) -> some View {
        let corner = MediathekLayout.applies(sizeClass)
        return content.overlay {
            if let player = players.nowPlaying, player.episode?.isAudio == false, Self.isShown(players, router: router) {
                FloatingVideo(player: player, router: router, players: players)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: corner ? .bottomTrailing : .bottom) {
            if let player = players.nowPlaying, Self.showsCard(players, router: router) {
                MiniPlayer(player: player, router: router, players: players)
                    .frame(maxWidth: corner ? Self.cornerWidth : .infinity)
                    .padding(.horizontal, corner ? 20 : 8)
                    .padding(.bottom, corner ? 20 : Self.overTabBar)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: players.nowPlaying != nil)
        .animation(.spring(duration: 0.35), value: Self.isShown(players, router: router))
    }

    /// Its own page is open, with the full controls: no mini player over them (Thorsten,
    /// 2026-12-06; as Spotify hides it under the open player). A search's video page too.
    private static func showsOwnPage(_ player: EpisodePlayer, router: Router) -> Bool {
        guard let episode = player.episode else { return false }
        if router.watching == episode { return true }
        switch router.tab {
        case .chat:
            guard let last = router.chatPath.last else { return false }
            if last == .episode(episode) { return true }
            if case .video = last { return true }
            return false
        case .blog:
            return router.blogPath.last == .episode(episode)
        default:
            return false
        }
    }
}

/// A tab's content keeps the mini player's room clear at the bottom while it shows: lists end
/// above it, a composer or the search field sits above it, the blog page's end clears it
/// (BlogHome reads the safe area). On every tab's root, from MainView, and on every screen a
/// tab's NavigationStack pushes (`miniPlayerRoom`): the padding on the stack reaches only its
/// root, so a room's composer and the Threads list's end stayed under the card (#242).
struct MiniPlayerRoom: ViewModifier {
    @ObservedObject var players: EpisodePlayers
    @ObservedObject var router: Router

    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, MiniPlayerHost.showsCard(players, router: router) ? MiniPlayerHost.room : 0)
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

/// The video that plays, small and floating over the tabs, where the swipe down on its page let
/// go of it (Thorsten, 2026-12-09, after YouTube). A tap opens its page again; a drag moves it;
/// flung off the side, or its ×, ends it.
struct FloatingVideo: View {
    @ObservedObject var player: EpisodePlayer
    @ObservedObject var router: Router
    let players: EpisodePlayers
    @State private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { space in
            let frame = Self.clamped(router.floatingVideo ?? Self.corner(in: space.size), in: space.size)
            PlayerLayerView(player: player.player, pip: player.pictureInPicture, autoPiP: true)
                .allowsHitTesting(false)
                .frame(width: frame.width, height: frame.height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    Button { players.dismissNowPlaying() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(.black.opacity(0.55), in: Circle())
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Wiedergabe beenden")
                    .accessibilityIdentifier("miniplayer.close")
                }
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                .contentShape(Rectangle())
                .onTapGesture { if let episode = player.episode { router.openEpisode(episode) } }
                .gesture(DragGesture(minimumDistance: 6)
                    .onChanged { drag = $0.translation }
                    .onEnded { value in
                        let moved = frame.offsetBy(dx: value.translation.width, dy: value.translation.height)
                        let flung = frame.offsetBy(dx: value.predictedEndTranslation.width, dy: 0)
                        // Flung off the side: ended, as YouTube's.
                        if flung.maxX < frame.width * 0.4 || flung.minX > space.size.width - frame.width * 0.4 {
                            withAnimation(.easeOut(duration: 0.2)) { drag.width = value.predictedEndTranslation.width }
                            Task { try? await Task.sleep(for: .milliseconds(200)); players.dismissNowPlaying(); drag = .zero }
                            return
                        }
                        withAnimation(.spring(duration: 0.3)) {
                            router.floatingVideo = Self.clamped(moved, in: space.size)
                            drag = .zero
                        }
                    })
                .position(x: frame.midX + drag.width, y: frame.midY + drag.height)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(player.episode.map { "\($0.title), öffnen" } ?? "Video")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("miniplayer")
                .accessibilityAction { if let episode = player.episode { router.openEpisode(episode) } }
        }
        .ignoresSafeArea()
    }

    /// Without a place of its own: the bottom trailing corner, above the tab bar.
    static func corner(in size: CGSize) -> CGRect {
        let width = min(size.width * 0.5, 320)
        let height = width * 9 / 16
        return CGRect(x: size.width - width - 10, y: size.height - 150 - height, width: width, height: height)
    }

    /// Kept on screen, clear of the status bar and the tab bar.
    static func clamped(_ frame: CGRect, in size: CGSize) -> CGRect {
        var frame = frame
        frame.origin.x = min(max(frame.minX, 8), size.width - frame.width - 8)
        frame.origin.y = min(max(frame.minY, 54), size.height - 100 - frame.height)
        return frame
    }
}
