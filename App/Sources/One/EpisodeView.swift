import SwiftUI

/// The video page as a layer above the tabs, the tab bar and the mini player, after YouTube
/// (Thorsten, 2026-12-09): it slides up from the bottom; a swipe down on the video shows the
/// tab beneath at once and hands the video to the mini player, whose tap brings it back.
struct VideoPageLayer: View {
    @ObservedObject var router: Router

    var body: some View {
        ZStack {
            if let request = router.videoRequest, router.watching == nil, let episodes = EpisodesModel.current {
                // A search hit's episode, while it is looked up.
                SearchVideoPage(postID: request.postID, seconds: request.seconds, page: request.page,
                                episodes: episodes, players: EpisodePlayers.shared, router: router)
                    .safeAreaInset(edge: .top) {
                        HStack {
                            PageCloseButton { router.videoRequest = nil }
                            Spacer()
                        }
                    }
                    .background(Theme.background.ignoresSafeArea())
                    .transition(.move(edge: .bottom))
            }
            if let episode = router.watching, episode.isAudio {
                AudioPageLayer(episode: episode, player: EpisodePlayers.shared.player(for: episode)) {
                    router.minimizePage()
                }
                .id(episode.videoID)
                .transition(.move(edge: .bottom))
            } else if let episode = router.watching {
                EpisodePage(episode: episode, player: EpisodePlayers.shared.player(for: episode), router: router,
                            collapse: { router.minimizePage() })
                    // A fresh page for each episode: its pull, countdown and sheets start over.
                    .id(episode.videoID)
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.spring(duration: 0.35), value: router.watching)
        .animation(.spring(duration: 0.35), value: router.videoRequest)
        // The page that closed: an episode never started is saved, stopped and forgotten; the one
        // playing goes on in the mini player (EpisodePlayers.close).
        .onChange(of: router.watching) { old, _ in
            if let old { EpisodePlayers.shared.close(old) }
        }
    }
}

/// The chevron that closes an episode page above the tabs: back to where it was opened from.
struct PageCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.down")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .accessibilityLabel("Schließen")
        .accessibilityIdentifier("episode.close")
    }
}

/// A podcast's page above the tabs, as the video's: the chevron, a swipe down on its top bar or
/// a swipe from the left edge closes it, back to where it was opened; a playing episode goes on
/// in the mini player.
private struct AudioPageLayer: View {
    let episode: Episode
    @ObservedObject var player: EpisodePlayer
    let close: () -> Void
    @State private var pull: CGFloat = 0
    @State private var edge: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(episode.week.map { "KW \($0)" } ?? "Podcast")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                HStack {
                    PageCloseButton(action: close)
                    Spacer()
                }
            }
            .frame(height: 44)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { pull = max(0, $0.translation.height) }
                .onEnded { drag in
                    if drag.translation.height > 120 || drag.predictedEndTranslation.height > 300 { close() }
                    else { withAnimation(.spring(duration: 0.3)) { pull = 0 } }
                })
            AudioEpisodePage(episode: episode, player: player)
        }
        // Opening an episode plays it, podcast or video alike (docs/players.md), once the
        // server has confirmed access.
        .task(id: episode.videoID) {
            while !EpisodePlayGate.shared.confirmed {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            if !player.started { player.play() }
        }
        .background(Theme.background.ignoresSafeArea())
        .offset(x: edge, y: pull)
        .overlay(alignment: .leading) {
            Color.clear
                .frame(width: 20)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { edge = max(0, $0.translation.width) }
                    .onEnded { drag in
                        if drag.translation.width > 90 || drag.predictedEndTranslation.width > 220 { close() }
                        else { withAnimation(.spring(duration: 0.3)) { edge = 0 } }
                    })
                .accessibilityHidden(true)
        }
        .accessibilityAction(.escape, close)
    }
}

/// The page itself, observing the player it is handed.
private struct EpisodePage: View {
    let episode: Episode
    @ObservedObject var player: EpisodePlayer
    let router: Router
    @ObservedObject private var progress = PlaybackProgress.shared

    @State private var notesOpen = false
    /// Closes the page (Router.minimizePage).
    let collapse: () -> Void
    /// How far the video has been pulled down. From the first point the page around it goes and
    /// the tab beneath shows; the video follows the finger, shrinking, and past `closeDistance`
    /// (or flung) goes to the mini player, as YouTube's (Thorsten, 2026-12-09, with its screens).
    @State private var pull: CGFloat = 0
    private static let closeDistance: CGFloat = 120
    /// How far the page has been pulled right from the left edge (the system's back swipe).
    @State private var edgePull: CGFloat = 0
    /// "Abbrechen" on the countdown: no autoplay for this ending.
    @State private var countdownCancelled = false

    var body: some View {
        GeometryReader { window in
            let travel = max(window.size.height * 0.55, 1)
            let progress = min(1, pull / travel)
            // The page around the video is gone after the first 50 pt.
            let fade = min(1, pull / 50)
            // After YouTube (Thorsten, 2026-12-09): the player stays at the top and the page
            // scrolls under it; then title, the description box, the comments and "Als Nächstes".
            VStack(spacing: 0) {
                playerArea
                    // iPad: the video at most 62 % of the window high, centred on black across the
                    // full width and up under the status bar, as YouTube; it stood as a box on the
                    // white page (Thorsten, 2026-12-10: "Broken").
                    .frame(maxWidth: .infinity, maxHeight: UIDevice.current.userInterfaceIdiom == .pad
                           && window.size.width > window.size.height * 1.1 ? window.size.height * 0.62 : nil)
                    .background(Color.black.ignoresSafeArea(edges: .top).opacity(1 - fade))
                    .scaleEffect(1 - progress * 0.5, anchor: .topTrailing)
                    .offset(y: pull)
                    .simultaneousGesture(pullDown(travel: travel), including: .all)
                    .zIndex(1)
                details
                    .opacity(1 - fade)
                    .allowsHitTesting(pull == 0)
            }
            .background(alignment: .top) {
                // Black behind the status bar, as the video's own frame.
                Color.black.frame(height: 0).ignoresSafeArea(edges: .top).opacity(1 - fade)
            }
            .background {
                ZStack {
                    // The tab beneath, dimmed while the video is pulled.
                    Color.black.opacity(0.35 * (1 - progress))
                    Theme.background.opacity(1 - fade)
                }
                .ignoresSafeArea()
            }
        }
        .navigationTitle(episode.numberLabel ?? "Folge")
        // No bar and no back button over the video (Thorsten, 2026-12-09: "not needed").
        .toolbar(.hidden, for: .navigationBar)
        // The page follows a swipe from the left edge too, and leaves as the swipe down does
        // (Thorsten, 2026-12-09).
        .offset(x: edgePull)
        .overlay(alignment: .leading) {
                Color.clear
                    .frame(width: 20)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                        .onChanged { drag in edgePull = max(0, drag.translation.width) }
                        .onEnded { drag in
                            if drag.translation.width > 90 || drag.predictedEndTranslation.width > 220 {
                                minimize()
                            } else {
                                withAnimation(.spring(duration: 0.3)) { edgePull = 0 }
                            }
                        })
                    .accessibilityHidden(true)
        }
        // VoiceOver's two-finger scrub leaves the page.
        .accessibilityAction(.escape) { collapse() }
    }

    /// Title, description, comments and "Als Nächstes", scrolling under the video.
    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(episode.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("episode.title")
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.top, 12)

                descriptionBox
                    .padding(.top, 12)

                EpisodeCommentsTeaser(episode: episode, router: router)
                    .padding(.top, 12)

                UpNextList(current: episode, router: router)
                    .padding(.top, 22)
                Color.clear.frame(height: 30)
            }
        }
    }

    private var playerArea: some View {
        ZStack {
            // Only once it plays: a UIKit view under the poster would take its tap.
            if player.started {
                BrandVideoPlayer(model: player, autoplayControl: true,
                                 minimize: { minimize() },
                                 next: nextEpisode.map { next in { router.openEpisodeInPlace(next) } })
            } else {
                Button { player.play() } label: {
                    EpisodePoster(episode: episode, entry: progress.entry(episode.videoID), showsNew: false, corner: 0)
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 64, height: 64)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                }
                .buttonStyle(.plain)
                .waitsForPlaybackConfirmation()
                .accessibilityLabel(resumeLabel)
                .accessibilityIdentifier("episode.play")
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(.black)
        .overlay {
            if player.ended, !countdownCancelled, AutoplaySetting.isOn, let next = nextEpisode {
                UpNextCountdown(next: next) {
                    router.openEpisodeInPlace(next)
                } cancel: {
                    countdownCancelled = true
                }
            }
        }
        .onChange(of: player.ended) { _, ended in if !ended { countdownCancelled = false } }
        // A video page plays as it opens, from where the reader left off, as YouTube's (Thorsten,
        // 2026-12-09): once the server has confirmed access (EpisodePlayGate).
        .task(id: episode.videoID) {
            while !EpisodePlayGate.shared.confirmed {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            if !player.started { player.play() }
        }
    }

    /// The swipe down on the video (poster or playing): mostly vertical, downwards.
    private func pullDown(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { drag in
                let dy = drag.translation.height
                guard dy > 0, pull > 0 || dy > abs(drag.translation.width) else { return }
                pull = dy
            }
            .onEnded { drag in
                let dy = drag.translation.height
                let fling = drag.predictedEndTranslation.height
                if pull > 0, dy > Self.closeDistance || fling > Self.closeDistance * 2.5 {
                    minimize()
                } else {
                    withAnimation(.spring(duration: 0.3)) { pull = 0 }
                }
            }
    }

    /// The page leaves, by the chevron, the swipe down or the swipe from the left edge.
    private func minimize() { collapse() }

    /// What autoplay plays: the first of "Als Nächstes".
    private var nextEpisode: Episode? {
        UpNext.pick(after: episode, in: EpisodesModel.current?.episodes ?? []) { progress.entry($0.videoID)?.finished == true }.first
    }

    /// The meta line and the first lines of the show notes in one box; "…mehr" opens them whole
    /// in a sheet, as YouTube's description.
    private var descriptionBox: some View {
        let notes = ShowNotes.text(episode.notesHTML)
        return Button { if notes != nil { notesOpen = true } } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(metaLine)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.ink)
                if let notes {
                    Text(String(notes.characters))
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.ink2)
                        // Five lines before "mehr" (Thorsten, 2026-12-09: "not just 2").
                        .lineLimit(5)
                        .multilineTextAlignment(.leading)
                    Text("mehr")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Size.groupCorner))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.Space.page)
        .accessibilityIdentifier("episode.description")
        .sheet(isPresented: $notesOpen) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(episode.title).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.ink)
                        Text(metaLine).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3)
                        if let notes {
                            Text(notes)
                                .font(Theme.Font.reading)
                                .foregroundStyle(Theme.ink2)
                                .tint(Theme.teal)
                                .accessibilityIdentifier("episode.notes")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Space.page)
                }
                .background(Theme.background)
                .navigationTitle("Beschreibung")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { notesOpen = false } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Schließen")
                    }
                }
            }
            .presentationDetents([VideoPageSheet.underTheVideo, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: VideoPageSheet.underTheVideo))
            .presentationBackground(Theme.background)
        }
    }

    /// "Folge 524 · Mi., 23. Sept. · 6:06"
    private var metaLine: String {
        ([episode.isAudio ? episode.kindLabel : episode.numberLabel, episode.dateLabel, length] as [String?])
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The length: the player's once known, else the route's or the last playback's.
    private var length: String? {
        let seconds = player.duration > 0 ? player.duration
            : progress.entry(episode.videoID)?.duration ?? episode.durationS.map(Double.init) ?? 0
        return seconds > 0 ? Episode.duration(seconds) : nil
    }

    private var resumeLabel: String {
        if let entry = progress.entry(episode.videoID), entry.started { return "Weiter ab \(Episode.duration(entry.position))" }
        return "Ansehen"
    }
}

/// The feed item's description: HTML to text with links (spec "Episode page"). Its own small
/// parser: NSAttributedString's HTML import runs WebKit in a nested run loop, which inside a
/// SwiftUI body stopped the page from redrawing. Paragraphs, line breaks, list items as bullets,
/// links, bold and italic; every other tag is dropped.
enum ShowNotes {
    static func text(_ html: String?) -> AttributedString? {
        guard let html, !html.isEmpty else { return nil }
        var result = AttributedString()
        var bold = 0, italic = 0
        var link: URL?
        var pendingBreak = false
        func append(_ raw: String) {
            let text = decode(raw.replacingOccurrences(of: "\n", with: " "))
            guard !text.isEmpty else { return }
            if pendingBreak, !result.characters.isEmpty { result.append(AttributedString("\n")) }
            pendingBreak = false
            var piece = AttributedString(text)
            var intent: InlinePresentationIntent = []
            if bold > 0 { intent.insert(.stronglyEmphasized) }
            if italic > 0 { intent.insert(.emphasized) }
            if !intent.isEmpty { piece.inlinePresentationIntent = intent }
            if let link { piece.link = link }
            result.append(piece)
        }
        var rest = Substring(html)
        while let open = rest.firstIndex(of: "<") {
            append(String(rest[..<open]))
            guard let close = rest[open...].firstIndex(of: ">") else { rest = rest[open...]; break }
            let tag = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            let name = tag.lowercased().split(whereSeparator: { $0 == " " || $0 == "/" }).first.map(String.init) ?? ""
            let closing = tag.hasPrefix("/")
            switch (name, closing) {
            case ("p", _), ("br", _), ("div", _), ("ul", _), ("ol", _): pendingBreak = true
            case ("li", false):
                pendingBreak = true
                append("• ")
            case ("li", true): pendingBreak = true
            case ("strong", false), ("b", false): bold += 1
            case ("strong", true), ("b", true): bold = max(0, bold - 1)
            case ("em", false), ("i", false): italic += 1
            case ("em", true), ("i", true): italic = max(0, italic - 1)
            case ("a", false): link = href(tag).flatMap(URL.init(string:))
            case ("a", true): link = nil
            default: break
            }
            rest = rest[rest.index(after: close)...]
        }
        append(String(rest))
        return result.characters.isEmpty ? nil : result
    }

    private static func href(_ tag: String) -> String? {
        guard let range = tag.range(of: #"href\s*=\s*"([^"]*)""#, options: .regularExpression) else { return nil }
        let match = tag[range]
        guard let first = match.firstIndex(of: "\""), let last = match.lastIndex(of: "\""), first < last else { return nil }
        return decode(String(match[match.index(after: first)..<last]))
    }

    private static func decode(_ text: String) -> String {
        var out = text
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#8211;", "–"), ("&#8217;", "’"), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: entity, with: value)
        }
        return out
    }
}

extension Router {
    /// Another video in place of the one on screen (Als Nächstes, autoplay).
    /// The page stays: no slide down and up again (Thorsten, 2026-12-09).
    func openEpisodeInPlace(_ next: Episode) {
        var now = Transaction()
        now.disablesAnimations = true
        withTransaction(now) { watching = next }
    }

    /// Closes the episode page on top, from its chevron, a swipe, or anything that opens
    /// somewhere else (docs/players.md, "Leaving a page"): a playing video goes on in the
    /// system's Picture in Picture window, which starts from the page's picture, so the page
    /// stays until the window has taken over; anything else goes on in the mini player card.
    func minimizePage() {
        guard let episode = watching else { return }
        let player = EpisodePlayers.shared.player(for: episode)
        let pip = player.pictureInPicture
        guard !episode.isAudio, player.playing, pip.possible else {
            watching = nil
            return
        }
        pip.startIfPossible(from: tab)
        Task { @MainActor in
            for _ in 0..<10 where !pip.active { try? await Task.sleep(for: .milliseconds(60)) }
            guard watching == episode else { return }
            // The window has the picture: the page goes at once, without sliding.
            var now = Transaction()
            now.disablesAnimations = true
            withTransaction(now) { watching = nil }
        }
    }
}
