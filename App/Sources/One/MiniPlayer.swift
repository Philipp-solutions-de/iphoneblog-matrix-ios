import SwiftUI

/// The episode that plays, above the tab bar on every tab, as in Spotify (Thorsten, 2026-12-06):
/// the cover, the title, play or pause and a ×; a thin red line shows how far it is. A tap opens
/// its page in #one. On iOS 26.1 and later the system's tab bar accessory holds it, so it sits on
/// the tab bar's glass and folds with it when a list scrolls; before, a bar over the tab bar.
struct MiniPlayerHost: ViewModifier {
    @ObservedObject var players: EpisodePlayers
    let router: Router

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: players.nowPlaying != nil) {
                if let player = players.nowPlaying { MiniPlayer(player: player, router: router, players: players) }
            }
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                if let player = players.nowPlaying {
                    MiniPlayer(player: player, router: router, players: players)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.horizontal, 12)
                        .padding(.bottom, 56)
                }
            }
        }
    }
}

struct MiniPlayer: View {
    @ObservedObject var player: EpisodePlayer
    let router: Router
    let players: EpisodePlayers

    var body: some View {
        if let episode = player.episode {
            HStack(spacing: 10) {
                Button { open(episode) } label: {
                    HStack(spacing: 10) {
                        Rectangle().fill(Theme.surface)
                            .overlay {
                                if let poster = episode.poster {
                                    // A podcast's picture holds its square cover in a wide field.
                                    CachedPoster(url: poster).scaleEffect(episode.isAudio ? 1 : 1)
                                }
                            }
                            .frame(width: episode.isAudio ? 34 : 48, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(episode.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                            Text(episode.kindLabel ?? "")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.ink3)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(episode.title), öffnen")

                Button { player.togglePlay() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 36, height: 36)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.playing ? "Pause" : "Abspielen")
                .accessibilityIdentifier("miniplayer.play")

                Button { players.dismissNowPlaying() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.ink3)
                        .frame(width: 28, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Wiedergabe beenden")
            }
            .padding(.horizontal, 10)
            .frame(height: 48)
            .overlay(alignment: .bottom) { MiniProgress(player: player).padding(.horizontal, 14) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("miniplayer")
        }
    }

    /// Its page in #one, on top of what #one shows, unless it is open there already.
    private func open(_ episode: Episode) {
        router.tab = .chat
        if router.chatPath.last != .episode(episode) { router.chatPath.append(.episode(episode)) }
    }
}

/// The thin line under the mini player: how much has played.
private struct MiniProgress: View {
    @ObservedObject var player: EpisodePlayer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            GeometryReader { proxy in
                Capsule().fill(Theme.coral)
                    .frame(width: proxy.size.width * (player.duration > 0 ? min(1, player.position / player.duration) : 0))
            }
            .frame(height: 2)
        }
        .accessibilityHidden(true)
    }
}
