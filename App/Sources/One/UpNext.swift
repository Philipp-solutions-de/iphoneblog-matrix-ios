import SwiftUI

/// "Als Nächstes" under an episode (Thorsten, 2026-12-09: the video page after YouTube, with
/// recommended videos and autoplay). Videos only. First the episode that follows this one (the
/// next newer; for the newest, the one before it), then the newest ones not watched to the end,
/// then the rest, newest first. The first one is what autoplay plays next.
enum UpNext {
    static let limit = 10

    static func pick(after current: Episode, in episodes: [Episode], finished: (Episode) -> Bool) -> [Episode] {
        let videos = episodes.filter { !$0.isAudio }
        guard let index = videos.firstIndex(where: { $0.videoID == current.videoID }) else {
            return Array(videos.filter { $0.videoID != current.videoID }.prefix(limit))
        }
        var picked: [Episode] = []
        // The list is newest first: the one after this episode stands just before it.
        if index > 0 { picked.append(videos[index - 1]) } else if index + 1 < videos.count { picked.append(videos[index + 1]) }
        let rest = videos.filter { $0.videoID != current.videoID && !picked.contains($0) }
        picked += rest.filter { !finished($0) } + rest.filter(finished)
        return Array(picked.prefix(limit))
    }
}

/// The list under the comments: a row per episode, as in Alle Videos, opening it in this page's
/// place.
struct UpNextList: View {
    let current: Episode
    let router: Router
    @ObservedObject private var progress = PlaybackProgress.shared

    private var episodes: [Episode] {
        UpNext.pick(after: current, in: EpisodesModel.current?.episodes ?? []) { progress.entry($0.videoID)?.finished == true }
    }

    var body: some View {
        let list = episodes
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("ALS NÄCHSTES")
                    .font(Theme.Font.overline)
                    .tracking(0.5)
                    .foregroundStyle(Theme.ink3)
                    .accessibilityAddTraits(.isHeader)
                ForEach(list) { episode in
                    Button { router.openEpisodeInPlace(episode) } label: {
                        VideoRow(episode: episode, entry: progress.entry(episode.videoID), status: progress.label(episode.videoID))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("episode.upnext")
                }
            }
            .padding(.horizontal, Theme.Space.page)
            // A container: without it the list's identifier replaced each row's "episode.upnext",
            // and no test found the rows (rc10's full run: the red-pixel check left their coral
            // progress badge unmasked).
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("episode.upnext.list")
        }
    }
}

/// Autoplay (Thorsten, 2026-12-09): at a video's end the next one from "Als Nächstes" starts after
/// a short countdown. One setting for every video, on until someone turns it off in the player.
enum AutoplaySetting {
    private static let key = "player.autoplay"
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    /// Seconds between the end and the next video.
    static let countdown = 5
}

/// The player's autoplay switch: a small capsule with play or pause in its knob, in the player's
/// top bar.
struct AutoplaySwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(.white.opacity(isOn ? 0.9 : 0.35)).frame(width: 34, height: 14)
                Circle()
                    .fill(isOn ? .white : Color(white: 0.75))
                    .frame(width: 22, height: 22)
                    .overlay {
                        Image(systemName: isOn ? "play.fill" : "pause.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.black)
                    }
                    .shadow(radius: 1)
            }
            .frame(width: 44, height: 40)
            .animation(.snappy(duration: 0.18), value: isOn)
        }
        .accessibilityLabel("Autoplay")
        .accessibilityValue(isOn ? "An" : "Aus")
        .accessibilityIdentifier("player.autoplay")
    }
}

/// Over the player at a video's end, while autoplay is on: the next episode's picture and title,
/// a ring counting down, "Abbrechen". At zero, or on a tap on the picture, the next one opens.
struct UpNextCountdown: View {
    let next: Episode
    let open: () -> Void
    let cancel: () -> Void
    @State private var left = AutoplaySetting.countdown

    var body: some View {
        ZStack {
            Color.black.opacity(0.78)
            VStack(spacing: 10) {
                Text("Als Nächstes")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                Text(next.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
                Button(action: open) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.3), lineWidth: 3)
                        Circle()
                            .trim(from: 0, to: CGFloat(AutoplaySetting.countdown - left) / CGFloat(AutoplaySetting.countdown))
                            .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 1), value: left)
                        Image(systemName: "play.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                    }
                    .frame(width: 54, height: 54)
                }
                .accessibilityLabel("Jetzt abspielen")
                .accessibilityIdentifier("upnext.play")
                Button("Abbrechen", action: cancel)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(minHeight: 36)
                    .accessibilityIdentifier("upnext.cancel")
            }
        }
        .task {
            while left > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                left -= 1
            }
            open()
        }
    }
}
