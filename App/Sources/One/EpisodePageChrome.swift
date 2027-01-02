import SwiftUI

/// What the video page and the podcast page share around their content (ios#394): the swipe
/// from the left edge that closes them, and playing as they open once the server has confirmed
/// access (docs/players.md).
extension View {
    /// A strip 20 pt wide at the left edge. The page follows the finger (`edge`, which the page
    /// applies as its offset), and leaves past 90 pt or when flung past 220 pt; else it springs
    /// back. VoiceOver does not see the strip.
    func edgeSwipeToClose(_ edge: Binding<CGFloat>, close: @escaping () -> Void) -> some View {
        overlay(alignment: .leading) {
            Color.clear
                .frame(width: 20)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { edge.wrappedValue = max(0, $0.translation.width) }
                    .onEnded { drag in
                        if drag.translation.width > 90 || drag.predictedEndTranslation.width > 220 {
                            close()
                        } else {
                            withAnimation(.spring(duration: 0.3)) { edge.wrappedValue = 0 }
                        }
                    })
                .accessibilityHidden(true)
        }
    }

    /// A page's top row on an iPad in window mode: it starts beside the window's controls at the
    /// top left, which lay over the chevron (hub#172). The system says how much room they take;
    /// in full screen and on the iPhone the row stays where it is.
    @ViewBuilder
    func clearOfWindowControls() -> some View {
        if #available(iOS 26.0, *), LayoutMode.onPad {
            containerCornerOffset(.leading, sizeToFit: true)
        } else {
            self
        }
    }

    /// Opening an episode plays it, podcast or video alike, once `EpisodePlayGate` says the
    /// server has confirmed access; a player that already started is left alone.
    func playsOnceConfirmed(_ player: EpisodePlayer, id: String) -> some View {
        task(id: id) {
            // An article's video needs no confirmation (EpisodePlayer.mayStart).
            if !player.mayStart {
                guard await EpisodePlayGate.shared.confirmation() else { return }
            }
            if !player.started { player.play() }
        }
    }
}

extension EpisodePlayGate {
    /// Waits until access is confirmed, looking every 200 ms; false when the task waiting was
    /// cancelled first (the page closed or shows another episode).
    func confirmation() async -> Bool {
        while !confirmed {
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return false }
        }
        return true
    }
}
