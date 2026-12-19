import SwiftUI

/// How far an episode or video is, drawn one way everywhere (#395): a track and a fill from the
/// left. The poster's line on the hub and in Videos, the mini player's line and the video's thin
/// line under hidden controls are this bar in their own colours; the pages' bars to drag are
/// `Scrubber`, which draws the same way. Each caller works out its own share, as it did before.
struct PlaybackBar: View {
    struct Style {
        var track: Color
        var fill: Color
        var height: CGFloat
        /// Round ends (the mini player), else square.
        var rounded = false
    }

    /// The share played, 0 to 1.
    let fraction: Double
    let style: Style

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                PlaybackBarShape(rounded: style.rounded).fill(style.track)
                PlaybackBarShape(rounded: style.rounded).fill(style.fill)
                    .frame(width: proxy.size.width * CGFloat(fraction))
            }
        }
        .frame(height: style.height)
    }
}

/// The bar's shape: a capsule or a plain rectangle.
private struct PlaybackBarShape: Shape {
    let rounded: Bool

    func path(in rect: CGRect) -> Path {
        rounded ? Capsule().path(in: rect) : Rectangle().path(in: rect)
    }
}

/// A bar to drag to another place (#395): the podcast page's (round, no knob) and the video
/// player's (square, with a knob, #307). It grows while a finger is on it; the place moves only
/// on screen until the finger lifts, then the player seeks once. The caller keeps the place being
/// dragged (`dragging`), for its time labels, and adds the accessibility it needs.
struct Scrubber: View {
    struct Style {
        var track: Color
        var fill: Color
        var height: CGFloat
        var draggingHeight: CGFloat
        /// The knob's diameter, 0 for none; and while dragging.
        var knob: CGFloat = 0
        var draggingKnob: CGFloat = 0
        var rounded = false
        /// The area that takes the finger.
        var touchHeight: CGFloat

        /// The podcast page: a round bar in the app's line colour, no knob.
        static let audio = Style(track: Theme.line, fill: Theme.coral, height: 5, draggingHeight: 8,
                                 rounded: true, touchHeight: 22)
        /// The video player's foot: white over the picture, the #one red, a knob (#307).
        static let video = Style(track: .white.opacity(0.3), fill: Theme.coral, height: 3, draggingHeight: 5,
                                 knob: 12, draggingKnob: 18, touchHeight: 24)
    }

    /// Seconds played, and the length (more than 0).
    let position: Double
    let duration: Double
    @Binding var dragging: Double?
    let style: Style
    /// A finger moved on it (the video keeps its controls up).
    var touched: () -> Void = {}
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let shown = dragging ?? position
            let height = dragging == nil ? style.height : style.draggingHeight
            let knob = dragging == nil ? style.knob : style.draggingKnob
            let x = ScrubberKnob.centre(progress: shown / duration, width: proxy.size.width, diameter: knob)
            ZStack(alignment: .leading) {
                PlaybackBarShape(rounded: style.rounded).fill(style.track).frame(height: height)
                PlaybackBarShape(rounded: style.rounded).fill(style.fill).frame(width: x, height: height)
                if knob > 0 {
                    Circle().fill(style.fill).frame(width: knob, height: knob)
                        .offset(x: x - knob / 2)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged {
                    dragging = ScrubberKnob.progress(at: $0.location.x, width: proxy.size.width, diameter: knob) * duration
                    touched()
                }
                .onEnded { _ in
                    if let dragging { seek(dragging) }
                    dragging = nil
                })
        }
        .frame(height: style.touchHeight)
    }
}

/// Where the scrubber's knob stands (#307): its centre runs from half its width inside the left
/// edge to half its width inside the right one, so the whole dot shows at 0:00 and at the end.
/// The knob had its centre on the bar's ends and was cut in half there. Without a knob (diameter
/// 0) the fill simply ends at the width times the share.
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
