import XCTest

/// The app's own time per tab switch, as the app times it (App/Sources/Perf/TabSwitchTrace.swift):
/// from the selected tab's change to the last frame the main thread held back while it built or
/// updated the new tab. The app, launched with `IPHONEBLOG_PERF_TABS`, writes its totals to that
/// file; this metric reads them before and after each iteration and reports the mean.
///
/// XCTClockMetric around the taps measured XCUITest instead: after each tap it waits ~1.7 s for
/// the app to idle while the system's tab-bar animation settles, and the app's own work per
/// switch is a few ms (#171, docs/performance.md).
final class TabSwitchMetric: NSObject, XCTMetric {
    let path: String
    private var start: [String: Double] = [:]
    private var end: [String: Double] = [:]

    init(path: String) { self.path = path }

    func copy(with zone: NSZone? = nil) -> Any { TabSwitchMetric(path: path) }

    func willBeginMeasuring() { start = read() }

    func didStopMeasuring() { end = read() }

    func reportMeasurements(from startTime: XCTPerformanceMeasurementTimestamp,
                            to endTime: XCTPerformanceMeasurementTimestamp) throws -> [XCTPerformanceMeasurement] {
        // On a device the app cannot write to the runner's files: nothing to report.
        if start.isEmpty && end.isEmpty { return [] }
        let switches = (end["switches"] ?? 0) - (start["switches"] ?? 0)
        let ms = (end["switch_ms"] ?? 0) - (start["switch_ms"] ?? 0)
        guard switches > 0 else { throw TabSwitchMetricError.noSwitches }
        return [XCTPerformanceMeasurement(identifier: "de.iphoneblog.tab-switch", displayName: "Tab switch",
                                          doubleValue: ms / switches, unitSymbol: "ms")]
    }

    /// The number of switches the app has written so far, for a test that waits for its own taps.
    static func switches(at path: String) -> Int {
        Int(read(path)["switches"] ?? 0)
    }

    private func read() -> [String: Double] { Self.read(path) }

    private static func read(_ path: String) -> [String: Double] {
        guard let data = FileManager.default.contents(atPath: path),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Double] else { return [:] }
        return object
    }
}

enum TabSwitchMetricError: Error {
    /// No switch in the block, or the app wrote no totals (not launched with IPHONEBLOG_PERF_TABS).
    case noSwitches
}
