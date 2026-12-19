import Foundation
import QuartzCore
import os

/// Times the app's own tab switch: from the moment the selected tab changes (`Router.tab`) to
/// the last frame the main thread held back while it built or updated the new tab's screen.
///
/// The end is found with a display link: frames come one slot apart while the main thread is
/// free, and late while it works. From the first frame after the change, the switch ends at the
/// last frame before the first one on time (the first frame itself, when the next came on time:
/// the switch cost less than a frame). The system's tab-bar animation, which draws on time, does not count; nor does
/// XCUITest's "wait for app to idle" after its tap, which took ~1.7 s per switch in the old
/// clock-time test while the app's own work was a few ms (#171, docs/performance.md).
///
/// Always a signpost interval (subsystem de.iphoneblog.chat, category "tabs") for Instruments.
/// For `testSwitchTabs`, the totals also go to the file `IPHONEBLOG_PERF_TABS` names
/// (`TabSwitchMetric` reads it before and after each iteration). Off a test run, nothing runs
/// but the signpost.
@MainActor
enum TabSwitchTrace {
    private static let signposter = OSSignposter(subsystem: "de.iphoneblog.chat", category: "tabs")
    private static let url = TestSwitches.value("IPHONEBLOG_PERF_TABS").map { URL(fileURLWithPath: $0) }
    private static let writer = DispatchQueue(label: "perf.tabs", qos: .utility)
    private static var watch: FrameWatch?
    private static var switches = 0
    private static var totalMs = 0.0

    /// The selected tab changed to `tab`.
    static func began(_ tab: String) {
        let state = signposter.beginInterval("switch", id: signposter.makeSignpostID(), "\(tab, privacy: .public)")
        guard url != nil else {
            // Without the test file, end the interval at the next turn of the main run loop: still
            // a mark in Instruments, and no display link in a normal launch.
            DispatchQueue.main.async { signposter.endInterval("switch", state) }
            return
        }
        watch?.cancel()
        watch = FrameWatch(start: CACurrentMediaTime()) { ms in
            signposter.endInterval("switch", state)
            record(ms)
        }
    }

    private static func record(_ ms: Double) {
        watch = nil
        switches += 1
        totalMs += ms
        guard let url else { return }
        let line = String(format: "{\"switches\":%d,\"switch_ms\":%.3f}\n", switches, totalMs)
        writer.async { try? Data(line.utf8).write(to: url, options: .atomic) }
    }

    /// One switch's display link, until the main thread lets a frame come on time.
    @MainActor
    private final class FrameWatch: NSObject {
        private let start: CFTimeInterval
        private let done: (Double) -> Void
        private var link: CADisplayLink?
        private var last: CFTimeInterval?

        init(start: CFTimeInterval, done: @escaping (Double) -> Void) {
            self.start = start
            self.done = done
            super.init()
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func cancel() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick(_ link: CADisplayLink) {
            let now = CACurrentMediaTime()
            // The first frame can come before SwiftUI has even begun the new tab (the selection
            // reaches the tab view in a later turn of the run loop): it only starts the count.
            // Measured with it as the end, every switch took 0.6 ms (2026-12-19).
            guard let previous = last else { last = now; return }
            // The slot a frame is due in: 8.3 ms at 120 Hz, 16.7 ms at 60.
            let slot = max(1.0 / 120, link.targetTimestamp - link.timestamp)
            let onTime = now - previous <= slot * 1.5
            // Two seconds at most: a screen that never settles is not a tab switch any more.
            if onTime || now - start > 2 {
                cancel()
                done((previous - start) * 1000)
                return
            }
            last = now
        }
    }
}
