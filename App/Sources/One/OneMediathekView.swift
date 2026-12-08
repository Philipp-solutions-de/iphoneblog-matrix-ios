import SwiftUI

/// #one's start screen on an iPad in a regular-width window, design B "Mediathek" (Thorsten,
/// 2026-12-06): the newest episode as a hero across the full width, below the tab bar; then
/// shelves that scroll sideways (Weiterschauen, Videos, Kalenderwochen) and the rooms as tiles
/// across the width. A compact window shows `OneHubView` instead (`MediathekLayout`).
struct OneMediathekView: View {
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    @ObservedObject var episodes: EpisodesModel
    @ObservedObject private var roomList: RoomListModel
    @ObservedObject private var forYou: ForYouModel
    @ObservedObject private var progress = PlaybackProgress.shared

    init(session: ChatSession, router: Router, episodes: EpisodesModel) {
        self.session = session
        self.router = router
        self.episodes = episodes
        roomList = session.rooms
        forYou = session.forYou
    }

    private var shelves: MediathekShelves { MediathekShelves(episodes: episodes.episodes, progress: progress.entries) }

    var body: some View {
        GeometryReader { window in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let shelves = shelves
                    if let hero = shelves.hero {
                        MediathekHero(episode: hero, entry: progress.entry(hero.videoID),
                                      height: MediathekLayout.heroHeight(width: window.size.width, height: window.size.height)) {
                            router.chatPath.append(.episode(hero))
                        } play: {
                            router.chatPath.append(.episode(hero))
                            EpisodePlayers.shared.player(for: hero).play()
                        }
                        if episodes.notice != nil { notice.padding(.top, 16) }
                    } else {
                        notice.padding(.top, 16)
                    }
                    if !shelves.continueWatching.isEmpty {
                        shelf("Weiterschauen", id: "continue", episodes: shelves.continueWatching, width: 300)
                    }
                    if !shelves.videos.isEmpty {
                        shelf("Videos", id: "videos", episodes: shelves.videos, width: 280, all: true)
                    }
                    if !shelves.weeks.isEmpty {
                        shelf("Kalenderwochen", id: "weeks", episodes: shelves.weeks, width: 220, all: true)
                    }
                    HubSection("Räume")
                    OneRooms(items: OneRooms.items(session: session, roomList: roomList, forYou: forYou, router: router,
                                                   videos: false, wide: false),
                             columns: [GridItem(.adaptive(minimum: 200), spacing: 10)])
                    ArchiveRoomsSection(rooms: session.archiveRooms) { router.openRoom($0) }
                }
                .padding(.bottom, 96)
            }
            .accessibilityIdentifier("one.mediathek")
        }
        .background(Theme.background)
        .navigationTitle("#one")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(OneHubTitleBar())
        .task { await episodes.load() }
        .refreshable { await episodes.load() }
    }

    /// Where the hero would stand: why there is none, or a quiet frame while the list loads.
    @ViewBuilder
    private var notice: some View {
        if let text = episodes.notice {
            VStack(alignment: .leading, spacing: 10) {
                Text(text)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                if episodes.error != .notMember {
                    Button("Nochmal versuchen") { Task { await episodes.load() } }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.teal)
                }
            }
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

    /// One shelf: a heading, "Alle" for the full list, and cards that scroll sideways; the next
    /// card shows at the edge, so the row reads as more.
    private func shelf(_ title: String, id: String, episodes list: [Episode], width: CGFloat, all: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HubSection(title) {
                if all {
                    Button("Alle") { router.chatPath.append(.videos) }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.teal)
                        .accessibilityIdentifier("mediathek.\(id).all")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(list) { episode in
                        Button { router.chatPath.append(.episode(episode)) } label: {
                            MediathekCard(episode: episode, entry: progress.entry(episode.videoID), width: width)
                        }
                        .buttonStyle(.plain)
                        .waitsForPlaybackConfirmation()
                        .accessibilityIdentifier("mediathek.\(id).episode")
                    }
                }
                .padding(.horizontal, Theme.Space.page)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mediathek.\(id)")
        }
    }
}

/// The newest episode across the full width: its picture, a dark band at the foot with the
/// kicker in the #one red, the title, the line under it, "Abspielen" and the discussion.
private struct MediathekHero: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    let height: CGFloat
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
                    AsyncImage(url: poster, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                    }
                }
            }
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
                    HStack(spacing: 10) {
                        Button(action: play) {
                            Label(MediathekShelves.playLabel(episode, entry: entry), systemImage: "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 20)
                                .frame(height: 44)
                                .background(.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .waitsForPlaybackConfirmation()
                        .accessibilityIdentifier("mediathek.hero.play")
                        Button(action: open) {
                            Text("Zur Folge")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 18)
                                .frame(height: 44)
                                .overlay(Capsule().stroke(.white.opacity(0.7), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .waitsForPlaybackConfirmation()
                        .accessibilityIdentifier("mediathek.hero.open")
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, Theme.Space.page + 6)
                .padding(.bottom, 24)
                .frame(maxWidth: 720, alignment: .leading)
            }
        .contentShape(Rectangle())
        .onTapGesture { if EpisodePlayGate.shared.confirmed { open() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mediathek.hero")
    }
}

/// A shelf's card: the poster with its badges and progress, the title, and the date or length.
private struct MediathekCard: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            EpisodePoster(episode: episode, entry: entry)
            // The line stays when empty, so every card's title stands at the same height.
            Text(episode.kindLabel ?? " ")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.ink3)
            Text(episode.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
        }
        .frame(width: width)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([episode.spokenKindLabel, episode.title, PlaybackProgress.shared.label(episode.videoID)].compactMap { $0 }.joined(separator: ", "))
    }
}
