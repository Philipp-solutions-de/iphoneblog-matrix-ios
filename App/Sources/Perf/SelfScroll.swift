#if DEBUG
import UIKit

/// **The performance tests' flings, done by the app itself** (Debug and Perf builds only).
///
/// A fling from XCUITest measures XCUITest as much as the app: while it synthesizes the drag it
/// snapshots the app five times ("Find the Target Application"), each on the app's main thread,
/// right while the list scrolls. How long such a snapshot takes changes from one simulator start
/// to the next (0.3 s or 0.7 s), so testScrollOneChat's hitch ratio came in two modes on the same
/// build, about 60 and about 180 ms/s (docs/performance.md, "Self-scrolling").
///
/// So the measured flings come from here. The test writes the directions ("older,newer,…") into
/// the trigger file next to `IPHONEBLOG_PERF_STATS` and waits for the done file, without one
/// query to the app. The app plays each fling on the scroll view that moved last: a drag at the
/// speed of XCUITest's, then UIKit's own deceleration curve, frame by frame through
/// `contentOffset`, so the frame totals count it as scrolling exactly as a finger's.
@MainActor
enum SelfScroll {
    /// The trigger file's suffix after the stats path; the done file adds ".done".
    nonisolated static let suffix = ".iphoneblog-perf-self-scroll"

    /// Called from the stats writer's queue every 0.1 s: never file access on the main thread.
    nonisolated static func poll(statsURL: URL) {
        let trigger = URL(fileURLWithPath: statsURL.path + suffix)
        guard let data = try? Data(contentsOf: trigger) else { return }
        try? FileManager.default.removeItem(at: trigger)
        let directions = String(decoding: data, as: UTF8.self)
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let done = URL(fileURLWithPath: trigger.path + ".done")
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                Player(directions: directions) {
                    DispatchQueue.global(qos: .utility).async { try? Data("done".utf8).write(to: done) }
                }.start()
            }
        }
    }

    /// One sequence of flings, frame by frame on a display link.
    @MainActor
    private final class Player {
        private var directions: [String]
        private let finished: () -> Void
        private var link: CADisplayLink?
        private var last: CFTimeInterval = 0
        private weak var view: UIScrollView?
        // The fling under way: the drag left (points), its speed, then the release velocity.
        private var dragLeft: CGFloat = 0
        private var velocity: CGFloat = 0
        private var dragging = false
        private var sign: CGFloat = 1
        private var retain: Player?

        /// XCUITest's `.fast` drag over 60 % of the list (0.2 to 0.8) took 0.616 s
        /// (Scroll_Dragging), and its deceleration 1.97 s (Scroll_Deceleration): the release
        /// velocity below with UIKit's normal rate, down to the speed where UIKit stops, lasts
        /// about as long.
        private static let dragSeconds: CGFloat = 0.616
        private static let releaseVelocity: CGFloat = 2000
        private static let stopVelocity: CGFloat = 30

        init(directions: [String], finished: @escaping () -> Void) {
            self.directions = directions
            self.finished = finished
        }

        func start() {
            view = ScrollWatch.lastView
            guard view != nil else { finish(); return }
            retain = self
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
            next()
        }

        private func next() {
            guard let view, !directions.isEmpty else { finish(); return }
            let direction = directions.removeFirst()
            // The finger moves down the screen for "older" (0.2 to 0.8), up for "newer". Which
            // way that moves contentOffset depends on whether the list is drawn flipped.
            let top = view.convert(CGPoint.zero, to: nil).y
            let below = view.convert(CGPoint(x: 0, y: 1), to: nil).y
            let screen: CGFloat = below >= top ? 1 : -1
            let finger: CGFloat = direction == "older" ? 1 : -1
            sign = -finger / screen
            dragLeft = view.bounds.height * 0.6
            velocity = dragLeft / Self.dragSeconds
            dragging = true
            last = 0
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard let view else { finish(); return }
            let now = link.timestamp
            if last == 0 { last = now; return }
            let dt = CGFloat(now - last)
            last = now
            var step: CGFloat
            if dragging {
                step = min(dragLeft, velocity * dt)
                dragLeft -= step
                if dragLeft <= 0 { dragging = false; velocity = Self.releaseVelocity }
            } else {
                step = velocity * dt
                // UIScrollView.DecelerationRate.normal: 0.998 of the speed left per millisecond.
                velocity *= pow(UIScrollView.DecelerationRate.normal.rawValue, dt * 1000)
            }
            let inset = view.adjustedContentInset
            let lowest = -inset.top
            let highest = max(lowest, view.contentSize.height - view.bounds.height + inset.bottom)
            let wanted = view.contentOffset.y + sign * step
            let clamped = min(max(wanted, lowest), highest)
            view.contentOffset = CGPoint(x: view.contentOffset.x, y: clamped)
            // At an end of the list, or slow enough: the fling is over, as UIKit's would be.
            if (!dragging && velocity < Self.stopVelocity) || clamped != wanted { next() }
        }

        private func finish() {
            link?.invalidate()
            link = nil
            finished()
            retain = nil
        }
    }
}
#endif
