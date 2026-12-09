import SwiftUI

/// One episode (spec-ios.md "Episode page"): the player inline at the top, the poster until it
/// plays; then number, date, duration and title, the post's discussion, and the show notes.
struct EpisodeView: View {
    let episode: Episode
    @ObservedObject var player: EpisodePlayer
    let router: Router
    let close: () -> Void

    var body: some View {
        Group {
            if episode.isAudio {
                AudioEpisodePage(episode: episode, player: player)
            } else {
                EpisodePage(episode: episode, player: player, router: router)
            }
        }
        .onDisappear(perform: close)
    }
}

/// The page itself, observing the player it is handed.
private struct EpisodePage: View {
    let episode: Episode
    @ObservedObject var player: EpisodePlayer
    let router: Router
    @ObservedObject private var progress = PlaybackProgress.shared

    @State private var notesOpen = false
    @Environment(\.dismiss) private var dismiss
    /// "Abbrechen" on the countdown: no autoplay for this ending.
    @State private var countdownCancelled = false

    var body: some View {
        // After YouTube (Thorsten, 2026-12-09): the player stays at the top and the page scrolls
        // under it; then title, the description box, the comments and "Als Nächstes".
        VStack(spacing: 0) {
            playerArea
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
        .background(Theme.background)
        // No title in the bar: the number stands over the episode's title; the bar keeps back and,
        // for an episode with captions, CC (the player has double tap ±10 s and speed itself).
        .navigationTitle(episode.isAudio ? episode.week.map { "KW \($0)" } ?? "Podcast" : episode.numberLabel ?? "Folge")
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            // Whenever the episode has captions, before it plays too (Thorsten, 2026-12-06: the
            // CC control was missing; it showed only once the player had loaded them).
            // CC sits in the player now (BrandVideoPlayer); before it plays, here.
            if !player.started, player.hasCaptions || episode.caption != nil {
                ToolbarItem(placement: .topBarTrailing) { CaptionsButton(player: player) }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var playerArea: some View {
        ZStack {
            // Only once it plays: a UIKit view under the poster would take its tap.
            if player.started {
                BrandVideoPlayer(model: player, minimize: { dismiss() }, autoplayControl: true)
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
                    AutoplaySetting.startNext = next.videoID
                    router.openEpisodeInPlace(next)
                } cancel: {
                    countdownCancelled = true
                }
            }
        }
        .onChange(of: player.ended) { _, ended in if !ended { countdownCancelled = false } }
        .onAppear {
            // Opened by autoplay: it plays at once.
            if AutoplaySetting.startNext == episode.videoID {
                AutoplaySetting.startNext = nil
                player.play()
            }
        }
    }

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
                        .lineLimit(2)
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
            .presentationDetents([.fraction(0.6), .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.6)))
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

/// "CC": the captions on or off, in the episode page and under an article card's video; the
/// web chat's button says the same (Thorsten's word, 2026-11-21).
struct CaptionsButton: View {
    @ObservedObject var player: EpisodePlayer

    var body: some View {
        Button { player.captionsOn.toggle() } label: {
            Text("CC")
                .font(.system(size: 13, weight: .bold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .foregroundStyle(player.captionsOn ? Theme.background : Theme.ink2)
                .background(player.captionsOn ? Theme.ink2 : .clear, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.ink2, lineWidth: 1.5))
                .frame(minWidth: 52, minHeight: 44)
        }
        .accessibilityLabel(player.captionsOn ? "Untertitel aus" : "Untertitel an")
        .accessibilityIdentifier("player.captions")
    }
}
