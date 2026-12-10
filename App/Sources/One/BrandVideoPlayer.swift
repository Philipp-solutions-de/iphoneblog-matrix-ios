import AVFoundation
import AVKit
import SwiftUI

/// The video player in the iPhoneBlog look, after YouTube's (Thorsten, 2026-12-06: "nicht die iOS
/// native Controls … orientiere dich am YouTube-Player"). The picture alone; a tap shows the
/// controls over a dimmed picture and they go again after three seconds of playing: play or pause
/// in the middle; CC, speed and AirPlay top right; the time and full screen at the foot, over a
/// red bar to drag. A double tap on the left or right half jumps 10 s, and VoiceOver's swipe on
/// the bar does the same: no ±10 s buttons, as on YouTube (Thorsten, 2026-12-07, #219). Turning
/// the iPhone, or the full-screen button, opens the same player full screen; that button, or
/// turning back, closes it (no second close at the top, #219).
struct BrandVideoPlayer: View {
    @ObservedObject var model: EpisodePlayer
    var fullScreen = false
    var close: (() -> Void)?
    /// The autoplay switch: on the episode page's player, not under an article card's video.
    var autoplayControl = false
    /// The chevron top left: the video page goes to Picture in Picture (the video page only).
    var minimize: (() -> Void)?
    /// The next button beside play: the first of "Als Nächstes" (the video page only).
    var next: (() -> Void)?
    @State private var showControls = true
    /// Read from the player itself, not the model's `playing`: in the iPad's full-screen copy the
    /// model's value never reached the view, so the controls stayed and showed "Play" while the
    /// video played (Thorsten, 2026-12-10).
    @State private var isPlaying = false
    @State private var hideTask: Task<Void, Never>?
    @State private var flash: Int?   // -1 back, 1 on: the double tap's mark
    /// The seconds the double taps in a row add up to (+10, +20, …), and when the last one came.
    @State private var flashSeconds = 0
    @State private var lastJump = Date.distantPast
    @State private var flashTask: Task<Void, Never>?
    /// Held down: 2× while the finger stays, then the speed from before.
    @State private var boostedFrom: Float?
    @State private var presentFull = false
    @State private var autoplay = AutoplaySetting.isOn
    /// The full-screen copy's own; inline, the episode's, which outlives the page (#243).
    @StateObject private var ownPiP = PictureInPicture()
    private var pip: PictureInPicture { fullScreen ? ownPiP : model.pictureInPicture }
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        ZStack {
            Color.black
            // Leaving the app while it plays: on in the system's small window (Thorsten,
            // 2026-12-06). Inline only while no full-screen copy covers it, so one starts.
            PlayerLayerView(player: model.player, pip: pip, autoPiP: fullScreen || !presentFull)
            taps
            if let caption = model.caption, !caption.isEmpty {
                Text(caption)
                    .font(.system(size: fullScreen ? 20 : 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, showControls ? 46 : 14)
                    .padding(.horizontal, 24)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("player.caption")
            }
            if let flash { flashMark(flash) }
            if showControls || voiceOver || !isPlaying {
                controls.transition(.opacity)
            } else if !fullScreen {
                // As YouTube: a thin red line along the foot while the controls are away.
                ThinProgress(model: model)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: showControls)
        .onAppear { scheduleHide() }
        .onChange(of: isPlaying) { scheduleHide() }
        .onReceive(model.player.publisher(for: \.rate).receive(on: RunLoop.main)) { isPlaying = $0 > 0 }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            orientationChanged()
        }
        .fullScreenCover(isPresented: $presentFull, onDismiss: { OrientationGate.endFullScreen() }) {
            BrandVideoPlayer(model: model, fullScreen: true, close: { presentFull = false }, autoplayControl: autoplayControl,
                             next: next)
                .ignoresSafeArea()
                .statusBarHidden()
        }
    }

    // MARK: Taps

    private var taps: some View {
        HStack(spacing: 0) {
            ForEach([-1, 1], id: \.self) { side in
                Color.clear.contentShape(Rectangle())
                    .onTapGesture(count: 2) { jump(side) }
                    .onTapGesture { toggleControls() }
            }
        }
        // Held: 2× while the finger stays (after YouTube).
        .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 20) {
            guard boostedFrom == nil, isPlaying else { return }
            boostedFrom = model.speed
            model.setSpeed(2)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } onPressingChanged: { pressing in
            if !pressing, let from = boostedFrom {
                model.setSpeed(from)
                boostedFrom = nil
            }
        }
        // Up: full screen. Down: full screen closes, or inline the page goes to the mini player.
        .simultaneousGesture(
            DragGesture(minimumDistance: 24).onEnded { drag in
                let dy = drag.translation.height, dx = drag.translation.width
                guard abs(dy) > abs(dx) * 1.5, boostedFrom == nil else { return }
                if dy < -50, !fullScreen { openFullScreen() }
                // Inline, the page itself follows the finger down (EpisodeView's drag).
                else if dy > 60, fullScreen { close?() }
            }
        )
        .overlay(alignment: .top) {
            if boostedFrom != nil {
                Label("2×", systemImage: "forward.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(.top, 10)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("player.boost")
            }
        }
        .accessibilityHidden(true)
    }

    /// A double tap jumps 10 s; more double taps on the same side in a row add 10 s each, and
    /// the mark counts them up (+10, +20, +30), as on YouTube.
    private func jump(_ side: Int) {
        model.skip(Double(side) * 10)
        let streak = flash == side && Date().timeIntervalSince(lastJump) < 1
        flashSeconds = streak ? flashSeconds + 10 : 10
        lastJump = Date()
        withAnimation(.easeOut(duration: 0.15)) { flash = side }
        flashTask?.cancel()
        flashTask = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { flash = nil }
        }
    }

    private func flashMark(_ side: Int) -> some View {
        HStack {
            if side > 0 { Spacer() }
            VStack(spacing: 4) {
                Image(systemName: side < 0 ? "backward.fill" : "forward.fill").font(.system(size: 22, weight: .bold))
                Text("\(flashSeconds) Sekunden").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(width: 120, height: 120)
            .background(.white.opacity(0.18), in: Circle())
            .padding(.horizontal, 24)
            if side < 0 { Spacer() }
        }
        .allowsHitTesting(false)
    }

    private func toggleControls() {
        showControls.toggle()
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard showControls, isPlaying else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            showControls = false
        }
    }

    // MARK: Controls

    /// After YouTube's (Thorsten, 2026-12-09, with its screen), with the features we have: the
    /// chevron top left; autoplay, AirPlay, captions and the speed menu top right (no settings
    /// menu); restart, play or pause and next in the middle, in dark circles; the time
    /// in a pill bottom left, full screen in a circle bottom right; the red bar to drag.
    private var controls: some View {
        ZStack {
            Color.black.opacity(0.4).allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    if let leave = fullScreen ? close : minimize {
                        button("chevron.down", fullScreen ? "Vollbild verlassen" : "Verkleinern", size: 20, action: leave)
                            .accessibilityIdentifier("player.minimize")
                    }
                    Spacer()
                    if autoplayControl { AutoplaySwitch(isOn: $autoplay).padding(.trailing, 6) }
                    AirPlayButton(tint: .white).frame(width: 44, height: 44)
                    // A small CC switch, as YouTube's top right (Thorsten, 2026-12-09: the big
                    // button went, the switch must stay); filled while captions show.
                    if model.hasCaptions {
                        button(model.captionsOn ? "captions.bubble.fill" : "captions.bubble",
                               model.captionsOn ? "Untertitel aus" : "Untertitel an", size: 18) {
                            model.captionsOn.toggle()
                            scheduleHide()
                        }
                        .accessibilityIdentifier("player.captions")
                    }
                    Menu {
                        ForEach(EpisodePlayer.speeds, id: \.self) { value in
                            Button { model.setSpeed(value) } label: {
                                if value == model.speed { Label(EpisodePlayer.speedLabel(value), systemImage: "checkmark") }
                                else { Text(EpisodePlayer.speedLabel(value)) }
                            }
                        }
                    } label: {
                        Text(EpisodePlayer.speedLabel(model.speed))
                            .font(.system(size: 15, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Geschwindigkeit \(EpisodePlayer.speedLabel(model.speed))")
                    .accessibilityIdentifier("player.speed")
                }
                .padding(.horizontal, 6)
                .padding(.top, fullScreen ? 16 : 2)

                Spacer(minLength: 0)
                HStack(spacing: fullScreen ? 56 : 36) {
                    circle("backward.end.fill", "Von vorn", size: 20, diameter: 50) {
                        model.seek(to: 0); scheduleHide()
                    }
                    .accessibilityIdentifier("player.restart")
                    Button { model.togglePlay(); scheduleHide() } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 66, height: 66)
                            .background(.black.opacity(0.4), in: Circle())
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .waitsForPlaybackConfirmation(model.episode != nil && !isPlaying)
                    .accessibilityLabel(isPlaying ? "Pause" : "Abspielen")
                    .accessibilityIdentifier("player.playPause")
                    circle("forward.end.fill", "Nächstes Video", size: 20, diameter: 50) {
                        next?()
                    }
                    .opacity(next == nil ? 0.35 : 1)
                    .disabled(next == nil)
                    .accessibilityIdentifier("player.next")
                }
                Spacer(minLength: 0)

                HStack(alignment: .center) {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        Text("\(Episode.duration(model.position)) / \(Episode.duration(model.duration))")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                    Spacer()
                    circle(fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                           fullScreen ? "Vollbild verlassen" : "Vollbild", size: 16, diameter: 36) {
                        if let close { close() } else { openFullScreen() }
                    }
                    .accessibilityIdentifier("player.fullscreen")
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 2)
                VideoScrubber(model: model) { scheduleHide() }
                    .padding(.horizontal, fullScreen ? 16 : 0)
                    .padding(.bottom, fullScreen ? 18 : 0)
            }
        }
        .buttonStyle(.plain)
        .onChange(of: autoplay) { _, on in AutoplaySetting.isOn = on }
    }

    /// A control in a dark circle, as YouTube's middle row and full-screen button.
    private func circle(_ icon: String, _ label: String, size: CGFloat, diameter: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: diameter, height: diameter)
                .background(.black.opacity(0.4), in: Circle())
                .frame(width: max(diameter, 44), height: max(diameter, 44))
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private func button(_ icon: String, _ label: String, size: CGFloat = 18, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                // The whole 44 pt square takes the tap. Under the plain button style only the
                // icon's drawn pixels did: a tap in the hollow middle of the CC bubble or beside
                // the thin chevron did nothing (rc9's full run, #338).
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    // MARK: Full screen

    private func openFullScreen() {
        OrientationGate.allowLandscape = true
        presentFull = true
        let orientation = UIDevice.current.orientation
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            let mask: UIInterfaceOrientationMask = orientation == .landscapeRight ? .landscapeLeft : .landscapeRight
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
        }
    }

    /// Turned to landscape on the page: full screen; back to portrait: closed (not for the
    /// full-screen copy itself, and not for a podcast, which has no picture).
    private func orientationChanged() {
        guard !fullScreen, model.episode?.isAudio != true, model.started else { return }
        let orientation = UIDevice.current.orientation
        if orientation.isLandscape, !presentFull {
            OrientationGate.allowLandscape = true
            presentFull = true
        } else if orientation == .portrait, presentFull {
            presentFull = false
        }
    }
}

/// The red bar along the foot: how far it is, and a knob to drag to another place.
private struct VideoScrubber: View {
    @ObservedObject var model: EpisodePlayer
    let touched: () -> Void
    @State private var dragging: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let duration = max(model.duration, 1)
            let position = dragging ?? model.position
            GeometryReader { proxy in
                let knob: CGFloat = dragging == nil ? 12 : 18
                let x = ScrubberKnob.centre(progress: position / duration, width: proxy.size.width, diameter: knob)
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.3)).frame(height: dragging == nil ? 3 : 5)
                    Rectangle().fill(Theme.coral).frame(width: x, height: dragging == nil ? 3 : 5)
                    Circle().fill(Theme.coral).frame(width: knob, height: knob)
                        .offset(x: x - knob / 2)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged {
                        dragging = ScrubberKnob.progress(at: $0.location.x, width: proxy.size.width, diameter: knob) * duration
                        touched()
                    }
                    .onEnded { _ in if let dragging { model.seek(to: dragging) }; dragging = nil })
            }
            .frame(height: 24)
            .accessibilityElement()
            .accessibilityLabel("Fortschritt")
            .accessibilityValue("\(Episode.duration(position)) von \(Episode.duration(duration))")
            .accessibilityAdjustableAction { direction in
                model.skip(direction == .increment ? 10 : -10)
            }
        }
    }
}

/// Where the scrubber's knob stands (#307): its centre runs from half its width inside the left
/// edge to half its width inside the right one, so the whole dot shows at 0:00 and at the end.
/// The knob had its centre on the bar's ends and was cut in half there.
enum ScrubberKnob {
    static func centre(progress: Double, width: CGFloat, diameter: CGFloat) -> CGFloat {
        let radius = diameter / 2
        let track = max(0, width - diameter)
        return radius + track * CGFloat(min(max(progress, 0), 1))
    }

    /// The progress a finger at `x` asks for: the inverse of `centre`.
    static func progress(at x: CGFloat, width: CGFloat, diameter: CGFloat) -> Double {
        let track = width - diameter
        guard track > 0 else { return 0 }
        return Double(min(max((x - diameter / 2) / track, 0), 1))
    }
}

/// The thin red line along the foot while the controls are away.
private struct ThinProgress: View {
    @ObservedObject var model: EpisodePlayer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.25))
                    Rectangle().fill(Theme.coral)
                        .frame(width: proxy.size.width * min(1, model.position / max(model.duration, 1)))
                }
            }
            .frame(height: 2)
        }
        .accessibilityHidden(true)
    }
}


/// Picture in picture for one player layer: started by the button, by iOS itself when the app
/// goes to the background while the video plays, or when the video's page is left while it plays
/// (Router.minimizePage, docs/players.md). The inline player's lives on its
/// EpisodePlayer, so the window outlives the page; its restore button opens the page again.
@MainActor
final class PictureInPicture: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    @Published private(set) var possible = false
    @Published private(set) var active = false
    /// The episode it shows, for the restore button; nil for a card video or the full-screen copy.
    weak var owner: EpisodePlayer?
    /// The tab its page was left in: restore opens it there. Nil: #one.
    private var home: Router.Tab?
    private var controller: AVPictureInPictureController?
    private var observation: NSKeyValueObservation?
    /// A new page's layer while the window still shows the old one: taken once the window closes.
    private var pending: (layer: AVPlayerLayer, automatic: Bool)?
    /// The window is closing by its "back to the app" button, not by its ×.
    private var restoring = false
    /// Played when "back to the app" was tapped: it plays on in the page (Thorsten, 2026-12-09).
    /// The window's layer leaves with the old page, and the system pauses it as it stops.
    private var resumeAfterRestore = false

    func attach(_ layer: AVPlayerLayer, automatic: Bool) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        if active, controller?.playerLayer !== layer {
            pending = (layer, automatic)
            return
        }
        if controller?.playerLayer !== layer {
            let controller = AVPictureInPictureController(playerLayer: layer)
            controller?.delegate = self
            observation = controller?.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
                let possible = controller.isPictureInPicturePossible
                Task { @MainActor in self?.possible = possible }
            }
            self.controller = controller
        }
        if controller?.canStartPictureInPictureAutomaticallyFromInline != automatic {
            controller?.canStartPictureInPictureAutomaticallyFromInline = automatic
        }
    }

    func start() { controller?.startPictureInPicture() }

    func stop() {
        if active { controller?.stopPictureInPicture() }
    }

    /// The page is left while it plays: on in the small window, if the system allows it now.
    func startIfPossible(from tab: Router.Tab?) {
        home = tab
        guard let controller, controller.isPictureInPicturePossible, !controller.isPictureInPictureActive else { return }
        controller.startPictureInPicture()
    }

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            self.active = true
            EpisodePlayers.shared.pictureInPictureChanged()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            self.active = false
            // Closed by its ×: the video ends, as the mini player's × ends it; no mini player
            // with a paused picture comes up in its place.
            if !self.restoring, let owner = self.owner, EpisodePlayers.shared.nowPlaying === owner {
                EpisodePlayers.shared.dismissNowPlaying()
            }
            self.restoring = false
            if self.resumeAfterRestore, let owner = self.owner, !owner.playing { _ = owner.play() }
            self.resumeAfterRestore = false
            if let pending = self.pending {
                self.pending = nil
                self.attach(pending.layer, automatic: pending.automatic)
            }
            EpisodePlayers.shared.pictureInPictureChanged()
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
        Task { @MainActor in
            self.restoring = true
            self.resumeAfterRestore = self.owner?.playing ?? false
            // Its page again, where the window was opened from (EpisodePlayers.restore); the
            // window flies back once the page is there.
            if let episode = self.owner?.episode, let restore = EpisodePlayers.shared.restore {
                restore(episode, self.home == .blog ? .blog : .chat)
                try? await Task.sleep(for: .milliseconds(450))
            }
            completion(true)
        }
    }
}

/// The picture: an AVPlayerLayer, with picture in picture.
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let pip: PictureInPicture
    let autoPiP: Bool

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer } // swiftlint:disable:this force_cast
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        view.backgroundColor = .black
        pip.attach(view.playerLayer, automatic: autoPiP)
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        pip.attach(view.playerLayer, automatic: autoPiP)
    }
}
