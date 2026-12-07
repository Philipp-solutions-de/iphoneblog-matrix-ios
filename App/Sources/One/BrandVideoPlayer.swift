import AVFoundation
import AVKit
import SwiftUI

/// The video player in the iPhoneBlog look, after YouTube's (Thorsten, 2026-12-06: "nicht die iOS
/// native Controls … orientiere dich am YouTube-Player"). The picture alone; a tap shows the
/// controls over a dimmed picture and they go again after three seconds of playing: play or pause
/// in the middle with 10 s back and on beside it; CC, speed and AirPlay top right; the time and
/// full screen at the foot, over a red bar to drag. A double tap on the left or right half jumps
/// 10 s. Turning the iPhone, or the full-screen button, opens the same player full screen.
struct BrandVideoPlayer: View {
    @ObservedObject var model: EpisodePlayer
    var fullScreen = false
    var close: (() -> Void)?
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var flash: Int?   // -1 back, 1 on: the double tap's mark
    @State private var presentFull = false
    @StateObject private var pip = PictureInPicture()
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
            if showControls || voiceOver || !model.playing { controls.transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.2), value: showControls)
        .onAppear { scheduleHide() }
        .onChange(of: model.playing) { scheduleHide() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            orientationChanged()
        }
        .fullScreenCover(isPresented: $presentFull, onDismiss: { EpisodePlayerView.Coordinator.endFullScreen() }) {
            BrandVideoPlayer(model: model, fullScreen: true) { presentFull = false }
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
        .accessibilityHidden(true)
    }

    private func jump(_ side: Int) {
        model.skip(Double(side) * 10)
        withAnimation(.easeOut(duration: 0.15)) { flash = side }
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            withAnimation(.easeOut(duration: 0.25)) { flash = nil }
        }
    }

    private func flashMark(_ side: Int) -> some View {
        HStack {
            if side > 0 { Spacer() }
            VStack(spacing: 4) {
                Image(systemName: side < 0 ? "backward.fill" : "forward.fill").font(.system(size: 22, weight: .bold))
                Text("10 Sekunden").font(.system(size: 12, weight: .semibold))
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
        guard showControls, model.playing else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            showControls = false
        }
    }

    // MARK: Controls

    private var controls: some View {
        ZStack {
            Color.black.opacity(0.38).allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if let close {
                        button("chevron.down", "Vollbild verlassen") { close() }
                    }
                    Spacer()
                    if pip.possible {
                        button("pip.enter", "Bild in Bild") { pip.start() }
                            .accessibilityIdentifier("player.pip")
                    }
                    if model.hasCaptions {
                        Button { model.captionsOn.toggle(); scheduleHide() } label: {
                            Text("CC")
                                .font(.system(size: 13, weight: .heavy))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .foregroundStyle(model.captionsOn ? .black : .white)
                                .background(model.captionsOn ? .white : .clear, in: RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white, lineWidth: 1.5))
                                .frame(width: 44, height: 40)
                        }
                        .accessibilityLabel(model.captionsOn ? "Untertitel aus" : "Untertitel an")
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
                            .font(.system(size: 14, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(minWidth: 44, minHeight: 40)
                    }
                    .accessibilityLabel("Geschwindigkeit \(EpisodePlayer.speedLabel(model.speed))")
                    .accessibilityIdentifier("player.speed")
                    AirPlayButton(tint: .white).frame(width: 40, height: 40)
                }
                .padding(.horizontal, 8)
                .padding(.top, fullScreen ? 16 : 4)

                Spacer(minLength: 0)
                HStack(spacing: fullScreen ? 72 : 48) {
                    button("gobackward.10", "10 Sekunden zurück", size: 26) { model.skip(-10); scheduleHide() }
                        .accessibilityIdentifier("player.back")
                    Button { model.togglePlay(); scheduleHide() } label: {
                        Image(systemName: model.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 66, height: 66)
                            .background(.black.opacity(0.35), in: Circle())
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel(model.playing ? "Pause" : "Abspielen")
                    .accessibilityIdentifier("player.playPause")
                    button("goforward.10", "10 Sekunden vor", size: 26) { model.skip(10); scheduleHide() }
                        .accessibilityIdentifier("player.forward")
                }
                Spacer(minLength: 0)

                HStack {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        Text("\(Episode.duration(model.position)) / \(Episode.duration(model.duration))")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                    Spacer()
                    button(fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                           fullScreen ? "Vollbild verlassen" : "Vollbild") {
                        if let close { close() } else { openFullScreen() }
                    }
                    .accessibilityIdentifier("player.fullscreen")
                }
                .padding(.horizontal, 12)
                VideoScrubber(model: model) { scheduleHide() }
                    .padding(.horizontal, fullScreen ? 16 : 0)
                    .padding(.bottom, fullScreen ? 18 : 0)
            }
        }
        .buttonStyle(.plain)
    }

    private func button(_ icon: String, _ label: String, size: CGFloat = 18, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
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
                let x = proxy.size.width * min(1, position / duration)
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.3)).frame(height: dragging == nil ? 3 : 5)
                    Rectangle().fill(Theme.coral).frame(width: x, height: dragging == nil ? 3 : 5)
                    Circle().fill(Theme.coral).frame(width: dragging == nil ? 12 : 18, height: dragging == nil ? 12 : 18)
                        .offset(x: x - (dragging == nil ? 6 : 9))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { dragging = min(max(0, $0.location.x / proxy.size.width), 1) * duration; touched() }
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

/// Picture in picture for one player layer: started by the button, or by iOS itself when the
/// app goes to the background while the video plays.
@MainActor
final class PictureInPicture: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    @Published private(set) var possible = false
    private var controller: AVPictureInPictureController?
    private var observation: NSKeyValueObservation?

    func attach(_ layer: AVPlayerLayer, automatic: Bool) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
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

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
        completion(true)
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
