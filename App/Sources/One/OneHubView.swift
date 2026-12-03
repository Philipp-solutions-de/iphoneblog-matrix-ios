import SwiftUI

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
    @ObservedObject private var progress = PlaybackProgress.shared

    init(session: ChatSession, router: Router, episodes: EpisodesModel) {
        self.session = session
        self.router = router
        self.episodes = episodes
        roomList = session.rooms
        forYou = session.forYou
    }

    private func summary(_ id: String) -> RoomSummary? { roomList.rooms.first { $0.id == id } }

    /// The threads you take part in, in #one's rooms, newest first.
    private var threads: [InvolvedThread] {
        let rooms = Set(session.oneRooms.map(\.id))
        return forYou.threads.filter { rooms.contains($0.roomID) }.sorted { $0.lastActivity > $1.lastActivity }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Episodes once the route answered with some; until then, or without the route,
                // the rooms alone.
                if !episodes.episodes.isEmpty {
                    HubSection("Videos") {
                        Button("Alle") { router.chatPath.append(.videos) }
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.teal)
                            .accessibilityLabel("Alle Videos, \(max(episodes.total, episodes.episodes.count)) Folgen")
                            .accessibilityIdentifier("one.videos.all")
                    }
                    EpisodeCoverFlow(episodes: Array(episodes.episodes.prefix(8)), progress: progress) { episode in
                        router.chatPath.append(.episode(episode))
                    }
                } else if let notice = episodes.notice {
                    // Never an empty space where the videos belong: say why, and offer a retry.
                    HubSection("Videos")
                    VStack(alignment: .leading, spacing: 10) {
                        Text(notice)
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
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("one.videos.notice")
                } else if !episodes.hasLoaded {
                    HubSection("Videos")
                    RoundedRectangle(cornerRadius: Theme.Size.corner).fill(Theme.surface)
                        .frame(width: EpisodeCoverFlow.cardWidth)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }

                // The rooms as cards (Thorsten's picture, 2026-12-02 21:10; "die Kachelvariante"):
                // icon, "#name", what is new, a chevron. News is red: Threads a red card, a room a
                // pink one; read rooms grey with the time of the last message.
                VStack(spacing: 10) {
                    if let latest = threads.first {
                        let unread = threads.filter(\.isUnread).count
                        Button { router.openThreadsList() } label: {
                            OneCard(icon: .threads, name: "Threads", hash: false,
                                    status: unread == 0 ? OneCard.read(latest.lastActivity)
                                        : "Neue Antworten in \(unread) \(unread == 1 ? "Thread" : "Threads")",
                                    style: unread == 0 ? .read : .strong, unread: unread)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("one.threads")
                    }
                    ForEach(session.oneRooms) { room in
                        let found = summary(room.id)
                        let unread = found?.unreadMessages ?? 0
                        let mention = (found?.unreadMentions ?? 0) > 0
                        Button { router.openChat(roomID: room.id) } label: {
                            OneCard(icon: .room(room.name), name: room.name, hash: true,
                                    status: unread == 0
                                        ? OneCard.read(found?.lastActivity.map { Date(timeIntervalSince1970: Double($0) / 1000) })
                                        : (mention ? "Erwähnt · " : "") + (unread == 1 ? "1 neue Nachricht" : "\(unread) neue Nachrichten"),
                                    style: unread == 0 ? .read : .soft, unread: unread)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("one.room.\(room.name)")
                    }
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.top, 20)
            }
            .padding(.bottom, 24)
            // With "#one" in the navigation bar the content began 8 pt lower than with the old
            // header in the page; it starts where it did (measured 2026-11-20).
            .padding(.top, -8)
        }
        .background(Theme.background)
        .navigationTitle("#one")
        .navigationBarTitleDisplayMode(.inline)
        // The root keeps a navigation bar, with "#one" and the search in it. Hidden here and
        // shown on the next screen, the bar made the back button jump to the screen's edge when a
        // back swipe was let go (Philip, 2026-11-20); with a bar on both it moves as the system's.
        .toolbar {
            // A title, not a button: no glass capsule behind it (iOS 26).
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarLeading) { hubTitle }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) { hubTitle }
            }
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            // The search keeps its own small circle, not the bar's glass button.
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarTrailing) { hubSearch }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) { hubSearch }
            }
        }
        .task { await episodes.load() }
        .refreshable { await episodes.load() }
    }
}

extension OneHubView {
    fileprivate var hubSearch: some View {
        // The search over blog and #one (ADR-0010); a room's own magnifier keeps Matrix's search.
        Button { router.showSiteSearch = true } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 36, height: 36)
                .background(Theme.surface, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Suchen")
        .accessibilityIdentifier("hub.search")
    }

    fileprivate var hubTitle: some View {
        Text("#one")
            .font(Theme.Font.screenTitle)
            .foregroundStyle(Theme.coralText)
            .accessibilityAddTraits(.isHeader)
            .fixedSize()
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
struct EpisodePoster: View {
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    var showsNew = true
    var corner: CGFloat = Theme.Size.corner

    var body: some View {
        // The picture lies over a 16:9 shape and cannot size it: in a ZStack a poster of another
        // ratio, filled, made the episode page wider than the screen (Thorsten, 2026-11-30,
        // Folge 525).
        Rectangle().fill(Theme.tealSoft)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                Image(systemName: "play.rectangle.fill").font(.system(size: 34)).foregroundStyle(Theme.teal.opacity(0.5))
            }
            .overlay {
                if let poster = episode.poster {
                    AsyncImage(url: poster) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                    }
                }
            }
            .clipped()
        .overlay(alignment: .bottomTrailing) {
            if let seconds = entry?.duration ?? episode.durationS.map(Double.init), seconds > 0 {
                Text(Episode.duration(seconds))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                    .padding(8)
                    .padding(.bottom, entry?.started == true ? 4 : 0)
            }
        }
        .overlay(alignment: .topLeading) {
            if showsNew, entry == nil {
                Text("Neu")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Theme.coralButton, in: Capsule())
                    .padding(8)
                    .accessibilityIdentifier("episode.new")
            }
        }
        .overlay(alignment: .bottom) {
            if let entry, entry.started {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.35))
                        Rectangle().fill(Theme.coral).frame(width: proxy.size.width * entry.fraction)
                    }
                }
                .frame(height: 4)
                .accessibilityIdentifier("episode.progress")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .contentShape(RoundedRectangle(cornerRadius: corner))
    }
}

/// The newest episodes as a cover flow: the centred card flat and in front, its neighbours turned
/// towards it in perspective and standing behind it, overlapping (Thorsten, #bugs 2026-12-01:
/// "im Winkel … dahinter stehen. Überlappend … echtes 3D"). A flick carries on over several
/// cards ("mehr Massenträgheit") and settles on one. Reduce Motion gets the row flat, side by side.
struct EpisodeCoverFlow: View {
    static let cardWidth: CGFloat = 262
    /// Centre to centre: a neighbour's inner part stands behind the centred card.
    static let stride: CGFloat = 112
    /// How far a flick carries past where a plain scroll view would stop it.
    static let inertia: CGFloat = 1.8
    let episodes: [Episode]
    @ObservedObject var progress: PlaybackProgress
    let open: (Episode) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// The card in the centre, from the scroll offset.
    @State private var centre = 0
    @State private var position = ScrollPosition(idType: Episode.ID.self)
    @State private var scroll = CoverFlowScroll()

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let flat = reduceMotion
            let stride = flat ? Self.cardWidth + 2 : Self.stride
            let margin = max(0, (width - Self.cardWidth) / 2)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: stride - Self.cardWidth) {
                    ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                        Button {
                            // A card at the side comes to the front first, as in Cover Flow.
                            if index == centre || voiceOver || flat {
                                open(episode)
                            } else {
                                withAnimation(.spring(duration: 0.45)) { position.scrollTo(x: CGFloat(index) * stride) }
                            }
                        } label: {
                            EpisodeCard(episode: episode, entry: progress.entry(episode.videoID), front: flat || index == centre)
                        }
                        .buttonStyle(.plain)
                        .frame(width: Self.cardWidth)
                        .accessibilityIdentifier("one.episode")
                        .visualEffect { content, card in
                            // The scroll view's space starts at the content margin: its centre is width / 2 - margin.
                            let d = flat ? 0 : (card.frame(in: .scrollView(axis: .horizontal)).midX - (width / 2 - margin)) / stride
                            let t = min(max(d, -1), 1)
                            let side: CGFloat = d < 0 ? -1 : 1
                            return content
                                // The first neighbour a little apart from the centred card, the
                                // ones further out stacked closer, as in Cover Flow.
                                .offset(x: t * 22 - side * max(abs(d) - 1, 0) * stride * 0.4)
                                .rotation3DEffect(.degrees(-t * 58), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                                .scaleEffect(1 - abs(t) * 0.12)
                                .brightness(-abs(t) * 0.12)
                        }
                        // The centred card in front, each further one behind the one before.
                        .zIndex(-Double(abs(index - centre)))
                    }
                }
                .scrollTargetLayout()
            }
            // The first episode starts in the centre, the next ones stand behind it to the right.
            .contentMargins(.horizontal, margin, for: .scrollContent)
            // A turned card reaches above and below the row.
            .scrollClipDisabled()
            .scrollPosition($position)
            .scrollTargetBehavior(CoverFlowSnap(stride: stride, count: episodes.count, margin: margin,
                                                inertia: flat ? 1 : Self.inertia, scroll: scroll))
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in
                scroll.offset = x
                let index = min(max(Int(((x + margin) / stride).rounded()), 0), max(episodes.count - 1, 0))
                if index != centre { centre = index }
            }
        }
        .frame(height: EpisodeCard.height)
        .accessibilityIdentifier("one.coverflow")
    }
}

/// Where the cover flow stands, for `CoverFlowSnap`. A plain class, so following the scroll
/// re-renders nothing.
final class CoverFlowScroll: @unchecked Sendable {
    /// The scroll view's content offset; nil until it first reports one.
    var offset: CGFloat?
}

/// Lands a scroll on a card, with the flick's own momentum stretched by `inertia`.
struct CoverFlowSnap: ScrollTargetBehavior {
    let stride: CGFloat
    let count: Int
    /// The content margin: at offset -margin the first card stands in the centre.
    let margin: CGFloat
    let inertia: CGFloat
    let scroll: CoverFlowScroll

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard count > 0 else { return }
        // The target counts from the start of the content margin, the offset from the first
        // card's leading edge: at offset -margin the target is 0 and the first card centred.
        let proposed = target.rect.minX - margin
        let now = scroll.offset ?? proposed
        // Only a flick carries further; a tap's scroll or a slow release lands where it aims.
        let carry = context.velocity.dx == 0 ? 1 : inertia
        let landing = now + (proposed - now) * carry + margin
        let index = min(max((landing / stride).rounded(), 0), CGFloat(count - 1))
        target.rect.origin.x = index * stride
    }
}

/// One episode in the cover flow: poster, "Folge N", the title, and "Weiter ab", "Gesehen" or
/// the date.
struct EpisodeCard: View {
    static let height: CGFloat = 147 + 74
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    /// The centred card in the cover flow: only it shows its text, the ones behind just the poster.
    var front = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            EpisodePoster(episode: episode, entry: entry)
            // Behind the centred card the text would run into its neighbour's: the poster alone.
            VStack(alignment: .leading, spacing: 2) {
                if let number = episode.numberLabel {
                    Text(number)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.coralText)
                        .padding(.top, 6)
                }
                Text(episode.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.top, episode.numberLabel == nil ? 6 : 0)
                Text(status)
                    .font(.system(size: 14, weight: entry?.started == true ? .semibold : .regular))
                    .foregroundStyle(entry?.started == true ? Theme.teal : Theme.ink3)
            }
            .opacity(front ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: front)
            Spacer(minLength: 0)
        }
        .frame(height: Self.height, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// As the Videos list says it: "Weiter ab 6:12", "Gesehen" (from 95 %), else the date.
    private var status: String {
        if let entry, entry.started { return "Weiter ab \(Episode.duration(entry.position))" }
        if entry?.finished == true { return "Gesehen" }
        return episode.dateLabel
    }
}

/// A card under the Videos: the Threads list or a room, with what is new there.
private struct OneCard: View {
    enum Icon { case threads, room(String) }
    /// Grey when everything is read, pink with red words for a room with news, solid red for
    /// Threads with news (Thorsten's picture, 2026-12-02).
    enum Style { case read, soft, strong }
    let icon: Icon
    let name: String
    /// "#" before the name, in red: rooms have it, Threads not.
    let hash: Bool
    let status: String
    let style: Style
    let unread: Int

    var body: some View {
        HStack(spacing: 14) {
            symbol
                .foregroundStyle(style == .strong ? Color.white : Theme.teal)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                (Text(hash ? "#" : "").foregroundStyle(style == .strong ? Color.white : Theme.teal)
                    + Text(name).foregroundStyle(style == .strong ? Color.white : Theme.ink))
                    .font(.system(size: 18, weight: .bold))
                    .lineLimit(1)
                Text(status)
                    .font(.system(size: 14, weight: style == .soft ? .semibold : .regular))
                    .foregroundStyle(style == .strong ? Color.white.opacity(0.9) : style == .soft ? Theme.teal : Theme.ink3)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(style == .strong ? Color.white : style == .soft ? Theme.teal : Theme.ink3)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityValue(unread > 0 ? "\(unread) ungelesen" : "")
    }

    private var background: Color {
        switch style {
        case .read: Theme.surface
        case .soft: Theme.tealSoft
        case .strong: Theme.button
        }
    }

    /// Each room its icon; a room the list does not know gets "#".
    @ViewBuilder private var symbol: some View {
        switch icon {
        case .threads:
            Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 21, weight: .medium))
        case .room(let name):
            if name.lowercased() == "entertainment" {
                // Feather's "smile" (MIT): SF's smiling faces are filled.
                FeatherSmile().stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .frame(width: 25, height: 25)
            } else if let symbol = Self.symbols[name.lowercased()] {
                Image(systemName: symbol).font(.system(size: 21, weight: .medium))
            } else {
                Text("#").font(.system(size: 22, weight: .semibold))
            }
        }
    }

    static let symbols = ["allgemein": "bubble.left.and.bubble.right", "market": "tag", "bugs": "ladybug",
                          "releases": "shippingbox"]

    /// "Alles gelesen · 12:08", with the last message's time: today the clock, then "gestern",
    /// then the day ("24. Nov.").
    static func read(_ date: Date?) -> String {
        guard let date else { return "Alles gelesen" }
        let calendar = Calendar.current
        let when = calendar.isDateInToday(date) ? date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            : calendar.isDateInYesterday(date) ? "gestern"
            : date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "de_DE")))
        return "Alles gelesen · " + when
    }
}

/// Feather's "smile" (feathericons.com, MIT licence) on its 24-point grid, as an outline.
private struct FeatherSmile: Shape {
    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var path = Path()
        path.addEllipse(in: CGRect(origin: p(2, 2), size: CGSize(width: 20 * k, height: 20 * k)))
        path.move(to: p(8, 14))
        path.addCurve(to: p(16, 14), control1: p(9.5, 16.5), control2: p(14.5, 16.5))
        path.move(to: p(9, 9)); path.addLine(to: p(9.01, 9))
        path.move(to: p(15, 9)); path.addLine(to: p(15.01, 9))
        return path
    }
}
