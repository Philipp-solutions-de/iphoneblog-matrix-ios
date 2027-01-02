import XCTest

/// Launch to the first #one messages, timed by the app itself: from the moment the kernel
/// started the process to the first timeline with five items (StartTrace.firstMessages). The
/// app writes the seconds to the file `IPHONEBLOG_PERF_START` names; this metric clears it
/// before each iteration and reads it after. XCTClockMetric around a launch adds XCTest's own
/// launch and polling, which hid a second of start-up waits (2026-11-20, docs/performance.md).
final class FirstMessagesMetric: NSObject, XCTMetric {
    let path: String
    /// The app's frame totals (HitchMetric).
    let statsPath: String
    private var seconds: Double?
    private var fresh: Double?
    private var held: Double?

    init(path: String, statsPath: String) {
        self.path = path
        self.statsPath = statsPath
    }

    func copy(with zone: NSZone? = nil) -> Any { FirstMessagesMetric(path: path, statsPath: statsPath) }

    func willBeginMeasuring() {
        try? FileManager.default.removeItem(atPath: path)
        try? FileManager.default.removeItem(atPath: statsPath)
        seconds = nil
        fresh = nil
        held = nil
    }

    func didStopMeasuring() {
        guard let data = FileManager.default.contents(atPath: path),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Double] else { return }
        seconds = object["first_messages_s"]
        fresh = object["fresh_s"]
        if let data = FileManager.default.contents(atPath: statsPath),
           let stats = try? JSONSerialization.jsonObject(with: data) as? [String: Double],
           let counted = stats["seconds"], let frames = stats["frames"] { held = max(0, counted - frames / 60) }
    }

    func reportMeasurements(from startTime: XCTPerformanceMeasurementTimestamp,
                            to endTime: XCTPerformanceMeasurementTimestamp) throws -> [XCTPerformanceMeasurement] {
        guard let seconds else { throw FirstMessagesMetricError.notWritten }
        var measured = [XCTPerformanceMeasurement(identifier: "de.iphoneblog.first-messages", displayName: "First messages",
                                                  doubleValue: seconds, unitSymbol: "s")]
        // A warm launch shows the cached messages first; "fresh" is when the server's rooms,
        // membership and #one list have replaced them (StartTrace.fresh).
        if let fresh {
            measured.append(XCTPerformanceMeasurement(identifier: "de.iphoneblog.first-fresh", displayName: "First fresh",
                                                      doubleValue: fresh, unitSymbol: "s"))
        }
        // How busy the app is as it starts: the time without frames, of 60 a second, from its first
        // frame on. Shown, not judged.
        if let held {
            measured.append(XCTPerformanceMeasurement(identifier: "de.iphoneblog.first-held", displayName: "Main thread held",
                                                      doubleValue: held, unitSymbol: "s"))
        }
        return measured
    }
}

enum FirstMessagesMetricError: Error {
    /// The app wrote no time: not launched with IPHONEBLOG_PERF_START, or no timeline filled.
    case notWritten
}
