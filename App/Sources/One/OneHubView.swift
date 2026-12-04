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

    /// Threads (when there are any) and the #one rooms, for `OneRooms`.
    private var roomItems: [OneRooms.Item] {
        var items: [OneRooms.Item] = []
        // Threads once there are yours or named ones in #one (every named thread is listed).
        let rooms = Set(session.oneRooms.map(\.id))
        let named = forYou.threadNames.keys.contains { rooms.contains(String($0.split(separator: "|").first ?? "")) }
        if !threads.isEmpty || named {
            items.append(.init(id: "threads", name: "Threads", threads: true,
                               badge: threads.filter(\.isUnread).count, mention: false,
                               accessibilityID: "one.threads") { [router] in router.openThreadsList() })
        }
        for room in session.oneRooms {
            let found = summary(room.id)
            items.append(.init(id: room.id, name: room.name, threads: false,
                               badge: found?.unreadMessages ?? 0, mention: (found?.unreadMentions ?? 0) > 0,
                               accessibilityID: "one.room.\(room.name)") { [router] in router.openChat(roomID: room.id) })
        }
        return items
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
                    EpisodeCoverFlow(episodes: Array(episodes.episodes.prefix(EpisodeCoverFlow.maxCards)), total: episodes.total,
                                     progress: progress) { episode in
                        router.chatPath.append(.episode(episode))
                    } showAll: {
                        router.chatPath.append(.videos)
                    }
                    // A turned neighbour's near edge grows in perspective and reached up into
                    // "Videos" and "Alle" (Thorsten, 2026-12-02): room for it above the row.
                    .padding(.top, 30)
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
                        .frame(width: EpisodeCoverFlow.cardWidth, height: EpisodeCard.posterHeight)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }

                // The rooms without a heading of their own (Thorsten, 2026-12-02: live has three
                // rooms; "a layout that maybe even avoids the headline altogether").
                OneRooms(items: roomItems)
                    .padding(.top, 12)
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
    /// The duration in the corner; the cover flow's card writes it in its caption instead.
    var showsDuration = true
    /// The frame's ratio; the picture fills it and is cut at the sides when narrower than 16:9.
    var ratio: CGFloat = 16 / 9
    /// Text laid over the picture, under the badges and the progress bar (the cover flow's caption).
    var caption: AnyView? = nil

    var body: some View {
        // The picture lies over a 16:9 shape and cannot size it: in a ZStack a poster of another
        // ratio, filled, made the episode page wider than the screen (Thorsten, 2026-11-30,
        // Folge 525).
        Rectangle().fill(Theme.tealSoft)
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                Image(systemName: "play.rectangle.fill").font(.system(size: 34)).foregroundStyle(Theme.teal.opacity(0.5))
            }
            .overlay {
                if let poster = episode.poster {
                    CachedPoster(url: poster)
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
/// cards and settles on one. Reduce Motion gets the row flat, side by side.
struct EpisodeCoverFlow: View {
    /// 3:2, the 16:9 poster cut a little at both sides, so more cards fit on the screen
    /// (Thorsten, 2026-12-02; it was 262 wide, 16:9).
    static let cardWidth: CGFloat = 220
    /// Centre to centre: a neighbour's inner part stands behind the centred card (was 112).
    static let stride: CGFloat = 96
    /// The whole first page of the route (Thorsten, 2026-12-02: "More Videos"; it was 8).
    static let maxCards = 30
    /// How far a flick carries, against where a plain scroll view would stop it. Below 1 the
    /// row brakes harder: 1.8 flew over several cards on a small flick ("zu wenig Widerstand …
    /// fummelig", phlp and Thorsten, #bugs 2026-12-02; Thorsten: "more friction"), and
    /// `maxFlick` caps it.
    static let inertia: CGFloat = 0.6
    /// The most cards one flick moves on from the card it was released over (#110).
    static let maxFlick = 3
    let episodes: [Episode]
    /// All episodes the route knows, for the last card.
    let total: Int
    @ObservedObject var progress: PlaybackProgress
    let open: (Episode) -> Void
    /// The last card, "Alle Videos": the list the "Alle" button opens (Thorsten, 2026-12-02).
    let showAll: () -> Void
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
                        .modifier(CoverFlowPlacement(flat: flat, width: width, margin: margin, stride: stride))
                        // The centred card in front, each further one behind the one before.
                        .zIndex(-Double(abs(index - centre)))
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
            }
            // The first episode starts in the centre, the next ones stand behind it to the right.
            .contentMargins(.horizontal, margin, for: .scrollContent)
            // A turned card reaches above and below the row.
            .scrollClipDisabled()
            .scrollPosition($position)
            .scrollTargetBehavior(CoverFlowSnap(stride: stride, count: episodes.count + 1, margin: margin,
                                                inertia: flat ? 1 : Self.inertia, maxCards: flat ? nil : Self.maxFlick,
                                                scroll: scroll))
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in
                scroll.offset = x
                let index = min(max(Int(((x + margin) / stride).rounded()), 0), episodes.count)
                if index != centre { centre = index }
            }
        }
        .frame(height: EpisodeCard.height)
        .accessibilityIdentifier("one.coverflow")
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

/// The cover flow's last card: "Alle Videos" with the number of episodes, and its reflection.
struct AllVideosCard: View {
    let total: Int

    private var face: some View {
        RoundedRectangle(cornerRadius: Theme.Size.corner).fill(Theme.teal)
            .frame(width: EpisodeCoverFlow.cardWidth, height: EpisodeCard.posterHeight)
    }

    var body: some View {
        VStack(spacing: 2) {
            face.overlay {
                VStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2.fill").font(.system(size: 30, weight: .semibold))
                    Text("Alle Videos").font(.system(size: 18, weight: .bold))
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
        .accessibilityLabel("Alle Videos, \(total) Folgen")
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
        let carry = context.velocity.dx == 0 ? 1 : inertia
        let landing = now + (proposed - now) * carry + margin
        var index = (landing / stride).rounded()
        if let maxCards {
            let released = ((now + margin) / stride).rounded()
            index = min(max(index, released - CGFloat(maxCards)), released + CGFloat(maxCards))
        }
        index = min(max(index, 0), CGFloat(count - 1))
        target.rect.origin.x = index * stride
    }
}

/// One episode in the cover flow: the poster with "Folge N", the title and "Weiter ab", "Gesehen"
/// or the date laid over its lower part (Thorsten, 2026-12-02: the text as an overlay over the
/// video, not under it), and the poster mirrored below it, fading out, as in the original Cover
/// Flow.
struct EpisodeCard: View {
    static let posterHeight: CGFloat = 147
    static let ratio = EpisodeCoverFlow.cardWidth / posterHeight
    static let reflectionHeight: CGFloat = 56
    static let height: CGFloat = posterHeight + 2 + reflectionHeight
    let episode: Episode
    let entry: PlaybackProgress.Entry?
    /// The centred card in the cover flow: only it shows its text, the ones behind just the poster.
    var front = true

    var body: some View {
        VStack(spacing: 2) {
            EpisodePoster(episode: episode, entry: entry, showsNew: false, showsDuration: false, ratio: Self.ratio, caption: AnyView(caption))
            reflection
        }
        .frame(height: Self.height, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let label = episode.kindLabel {
                Text(label)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .accessibilityIdentifier(episode.isAudio ? "episode.podcastLabel" : "episode.number")
            }
            Text(episode.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(status)
                .font(.system(size: 12, weight: entry?.started == true ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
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

    /// The poster upside down under the card, fading to nothing.
    private var reflection: some View {
        Rectangle().fill(Theme.tealSoft)
            .frame(width: EpisodeCoverFlow.cardWidth, height: Self.posterHeight)
            .overlay {
                if let poster = episode.poster { CachedPoster(url: poster) }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Size.corner))
            .scaleEffect(x: 1, y: -1)
            .frame(height: Self.reflectionHeight, alignment: .top)
            .clipped()
            .mask(LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
    }

    /// "Weiter ab 6:12", "Gesehen" (from 95 %), else the date, then the length.
    private var status: String {
        var parts: [String] = []
        if let entry, entry.started { parts.append("Weiter ab \(Episode.duration(entry.position))") }
        else if entry?.finished == true { parts.append("Gesehen") }
        else if !episode.dateLabel.isEmpty { parts.append(episode.dateLabel) }
        if let seconds = entry?.duration ?? episode.durationS.map(Double.init), seconds > 0 { parts.append(Episode.duration(seconds)) }
        return parts.joined(separator: " · ")
    }
}

/// The #one rooms under the cover flow as tiles, two side by side, with no heading over them
/// (Thorsten, 2026-12-02: live has three rooms, "a layout that avoids the headline"; the design
/// canvas, "Kacheln 2×2"). Each tile: Philip's icon, "#name", the unread count; no message line.
/// A tile with unread messages is red-tinted, its icon red.
struct OneRooms: View {
    struct Item: Identifiable {
        let id: String
        let name: String
        let threads: Bool
        let badge: Int
        let mention: Bool
        let accessibilityID: String
        let open: () -> Void
    }

    let items: [Item]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
            ForEach(items) { item in
                Button(action: item.open) { tile(item) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(item.accessibilityID)
            }
        }
        .padding(.horizontal, Theme.Space.page)
    }

    private func tile(_ item: Item) -> some View {
        let unread = item.badge > 0
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Image(systemName: Self.symbol(item))
                    .font(.system(size: 22))
                    .foregroundStyle(unread || item.threads ? Theme.coralText : Theme.ink3)
                    .frame(height: 26)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                if unread {
                    Text((item.mention ? "@" : "") + (item.badge > 99 ? "99+" : "\(item.badge)"))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(Theme.coralButton, in: Capsule())
                }
            }
            Spacer(minLength: 8)
            (item.threads ? Text(item.name) : Text("#").foregroundStyle(Theme.coralText) + Text(item.name))
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 92, maxHeight: 92, alignment: .topLeading)
        .background(unread ? Theme.coralSoft : Theme.surface, in: RoundedRectangle(cornerRadius: 18))
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((item.threads ? item.name : "#" + item.name)
                            + (unread ? ", \(item.badge) ungelesen" + (item.mention ? ", mit Erwähnung" : "") : ""))
    }

    /// Philip's icons per room; a plain number sign for a room he named none for.
    static func symbol(_ item: Item) -> String {
        if item.threads { return "bubble.left.and.text.bubble.right" }
        switch item.name.lowercased() {
        case "allgemein": return "bubble.left.and.bubble.right"
        case "entertainment": return "face.smiling"
        case "market": return "tag"
        case "bugs": return "ladybug"
        case "releases": return "shippingbox"
        default: return "number"
        }
    }

    /// "09:12" today, "gestern", else the day ("17. Nov.").
    static func time(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) }
        if calendar.isDateInYesterday(date) { return "gestern" }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "de_DE")))
    }
}
