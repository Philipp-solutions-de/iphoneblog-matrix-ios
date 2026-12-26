import AVKit
import SwiftUI

/// A podcast's page, as a podcast player (Thorsten, 2026-12-06, with a podcast app as the
/// model): on top three pages to swipe, the cover, the description and the transcript; below,
/// fixed, the progress with its times, 15 s back, play and 30 s on, and a row with speed,
/// AirPlay and the sleep timer. The video page keeps the system player.
struct AudioEpisodePage: View {
    let episode: Episode
    @ObservedObject var player: EpisodePlayer
    @State private var page = 0
    @State private var follow = true
    @Environment(\.layoutMode) private var layout
    /// iPad: the pages sit in a card of one width in the middle, the controls under it in the
    /// same width; full width left the transcript a narrow column at the left edge (Thorsten,
    /// 2026-12-10).
    private var wide: Bool { layout.isWide }
    private static let cardWidth: CGFloat = 640

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                cover.tag(0)
                notes.tag(1)
                transcript.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .padding(.vertical, wide ? 8 : 0)
            .background(wide ? Theme.background : .clear)
            .clipShape(RoundedRectangle(cornerRadius: wide ? 26 : 0, style: .continuous))
            .frame(maxWidth: wide ? Self.cardWidth : .infinity)
            .padding(.top, wide ? 12 : 0)

            VStack(spacing: 0) {
                dots.padding(.vertical, 8)
                if !player.started { EpisodePageNotice() }
                AudioScrubber(player: player)
                    .waitsForPlaybackConfirmation(!player.started)
                    .padding(.horizontal, Theme.Space.page)
                transport.padding(.top, 10)
                extras.padding(.top, 14).padding(.bottom, 12)
            }
            .frame(maxWidth: wide ? Self.cardWidth : .infinity)
        }
        .frame(maxWidth: .infinity)
        .background(wide ? Color(.systemGroupedBackground) : Theme.background)
        .navigationTitle(episode.weekLabel ?? "Podcast")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
        // The captions load with the file, so the transcript is there before playing; not before
        // the server has confirmed access, since the page opens earlier (hub#151).
        .task {
            if !player.mayStart {
                guard await EpisodePlayGate.shared.confirmation() else { return }
            }
            await player.prepare()
        }
    }

    // MARK: Pages

    private var cover: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(episode.metaLine(length: nil).uppercased())
                .font(.system(size: 12, weight: .semibold))
                .kerning(0.4)
                .foregroundStyle(Theme.ink3)
            Text(episode.title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("episode.title")
            Spacer(minLength: 12)
            // The blog's picture holds the square cover in the middle of a wide field: zoomed.
            Rectangle().fill(Theme.surface)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let poster = episode.poster {
                        // The small copy at once and offline, the full picture over it once loaded:
                        // the small one's middle is 370 pixels for a square of up to 1,210.
                        CachedPoster(url: poster)
                        HeroPoster(url: poster)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.top, 8)
    }

    private var notes: some View {
        ScrollView {
            if let notes = ShowNotes.text(episode.notesHTML) {
                Text(notes)
                    .font(Theme.Font.reading)
                    .foregroundStyle(Theme.ink2)
                    .tint(Theme.teal)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Space.page)
                    .accessibilityIdentifier("episode.notes")
            } else {
                Text("Keine Beschreibung.").font(Theme.Font.body).foregroundStyle(Theme.ink3).padding(Theme.Space.page)
            }
        }
    }

    private var transcript: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Transkript").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.ink)
                Spacer()
                Button { follow.toggle() } label: {
                    Image(systemName: follow ? "arrow.up.and.down.circle.fill" : "arrow.up.and.down.circle")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.teal)
                }
                .accessibilityLabel(follow ? "Mitlaufen aus" : "Mitlaufen an")
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, 8)
            if player.cues.isEmpty {
                Text(episode.caption == nil ? "Für diese Folge gibt es kein Transkript." : "Das Transkript lädt …")
                    .font(Theme.Font.body).foregroundStyle(Theme.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                    TranscriptList(cues: player.cues, now: player.position, follow: follow) { player.seek(to: $0) }
                }
            }
        }
    }

    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(0..<3, id: \.self) { index in
                Circle().fill(index == page ? Theme.ink2 : Theme.line).frame(width: 7, height: 7)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Controls

    private var transport: some View {
        HStack(spacing: 44) {
            Button { player.skip(-15) } label: { Image(systemName: "gobackward.15").font(.system(size: 30, weight: .medium)) }
                .waitsForPlaybackConfirmation(!player.started)
                .accessibilityLabel("15 Sekunden zurück").accessibilityIdentifier("player.back")
            Button { player.togglePlay() } label: {
                PlayMark(symbol: player.playing ? "pause.fill" : "play.fill", waits: !player.playing)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(Theme.coral, in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .waitsForPlaybackConfirmation(!player.playing)
            .accessibilityLabel(player.playing ? "Pause" : "Abspielen").accessibilityIdentifier("episode.play")
            Button { player.skip(30) } label: { Image(systemName: "goforward.30").font(.system(size: 30, weight: .medium)) }
                .waitsForPlaybackConfirmation(!player.started)
                .accessibilityLabel("30 Sekunden vor").accessibilityIdentifier("player.forward")
        }
        .foregroundStyle(Theme.ink)
        .buttonStyle(.plain)
    }

    private var extras: some View {
        HStack(spacing: 0) {
            Button { player.nextSpeed() } label: {
                Text(EpisodePlayer.speedLabel(player.speed))
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .frame(width: 56, height: 36)
            }
            .accessibilityLabel("Geschwindigkeit \(EpisodePlayer.speedLabel(player.speed))")
            .accessibilityIdentifier("player.speed")
            Spacer()
            AirPlayButton().frame(width: 44, height: 36)
            Spacer()
            Menu {
                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                    Button("\(minutes) Minuten") { player.sleep(after: minutes) }
                }
                if player.sleepAt != nil { Button("Aus", role: .destructive) { player.sleep(after: nil) } }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: player.sleepAt == nil ? "moon.zzz" : "moon.zzz.fill")
                    if let at = player.sleepAt { Text(at, style: .timer).monospacedDigit() }
                }
                .font(.system(size: 17, weight: .medium))
                .frame(minWidth: 56, minHeight: 36)
            }
            .accessibilityLabel("Schlaf-Timer")
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, Theme.Space.page + 12)
    }
}

/// The progress: a bar to drag (the one `Scrubber`, #395), the time played left and the time left right.
private struct AudioScrubber: View {
    @ObservedObject var player: EpisodePlayer
    @State private var dragging: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let duration = max(player.duration, 1)
            let position = dragging ?? player.position
            VStack(spacing: 6) {
                Scrubber(position: player.position, duration: duration, dragging: $dragging, style: .audio) {
                    player.seek(to: $0)
                }
                HStack {
                    Text(Episode.duration(position))
                    Spacer()
                    Text("−" + Episode.duration(max(0, duration - position)))
                }
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.ink3)
            }
            .accessibilityElement()
            .accessibilityLabel("Fortschritt")
            .accessibilityValue("\(Episode.duration(position)) von \(Episode.duration(duration))")
        }
    }
}

/// The transcript: every caption line with its time; the current one fills in word by word as it
/// is spoken (the lines carry times, the words do not: spread evenly over the line), the rest grey;
/// a tap plays from there; it follows the playback, the current line in the upper third, unless
/// turned off (Thorsten, 2026-12-06, after a podcast app's live transcript).
private struct TranscriptList: View {
    let cues: [WebVTT.Cue]
    let now: Double
    let follow: Bool
    let seek: (Double) -> Void

    private var current: Int? { cues.lastIndex { $0.start <= now } }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(cues.enumerated()), id: \.offset) { index, cue in
                        Button { seek(cue.start) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Episode.duration(cue.start))
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundStyle(Theme.ink3)
                                Text(index == current ? spoken(cue) : AttributedString(cue.text))
                                    .font(.system(size: 18, weight: index == current ? .medium : .regular))
                                    .foregroundStyle(index < (current ?? -1) ? Theme.ink2 : Theme.ink3)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .id(index)
                    }
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.bottom, 20)
            }
            .onChange(of: current) {
                guard follow, let current else { return }
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(current, anchor: UnitPoint(x: 0.5, y: 0.3)) }
            }
        }
    }

    /// The current line, dark up to the word being spoken.
    private func spoken(_ cue: WebVTT.Cue) -> AttributedString {
        var text = AttributedString(cue.text)
        let share = cue.end > cue.start ? min(1, max(0, (now - cue.start) / (cue.end - cue.start))) : 1
        let words = cue.text.split(separator: " ", omittingEmptySubsequences: true)
        let count = Int((Double(words.count) * share).rounded(.up))
        guard count > 0 else { return text }
        let length = words.prefix(count).reduce(0) { $0 + $1.count + 1 } - 1
        let end = text.index(text.startIndex, offsetByCharacters: min(length, cue.text.count))
        text[text.startIndex..<end].foregroundColor = Theme.ink
        return text
    }
}

/// The system's AirPlay button.
struct AirPlayButton: UIViewRepresentable {
    var tint: Color = Theme.ink

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor(tint)
        view.activeTintColor = UIColor(Theme.coral)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
