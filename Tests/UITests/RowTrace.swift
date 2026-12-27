import Foundation

/// What stood on screen at every frame, as the app drew it (`ChatRowTrace`, IPHONEBLOG_ROW_TRACE). App and
/// test share the file by its path, which works in the simulator only.
struct RowTrace {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("rows-\(UUID().uuidString).txt").path

    /// Grows whenever a row moves.
    var size: UInt64 { (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64) ?? 0 }

    /// How long each row rested in view, at its longest, in milliseconds: its middle between the bars, and
    /// not moving. A row that never was in view is not there.
    func longestRest(from top: CGFloat, to bottom: CGFloat, now: Date = .now) -> [String: Int] {
        Self.longestRest(in: (try? String(contentsOfFile: path, encoding: .utf8)) ?? "", from: top, to: bottom, until: Int(now.timeIntervalSince1970 * 1000))
    }

    static func longestRest(in text: String, from top: CGFloat, to bottom: CGFloat, until end: Int) -> [String: Int] {
        var longest: [String: Int] = [:], resting: [Substring: [String: (since: Int, place: Double)]] = [:]
        func add(_ id: String, _ rest: Int) { longest[id] = max(longest[id] ?? 0, rest) }
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t"), head = parts[0].split(separator: " ")
            guard head.count == 2, let time = Int(head[0]) else { continue }
            let before = resting[head[1]] ?? [:]
            var now: [String: (since: Int, place: Double)] = [:]
            for part in parts.dropFirst() {
                let row = part.split(separator: " ")
                guard row.count == 3, let minY = Double(row[1]), let maxY = Double(row[2]) else { continue }
                let middle = (minY + maxY) / 2, id = String(row[0])
                guard middle > top, middle < bottom else { continue }
                // A point is rounding, more is movement.
                if let rest = before[id], abs(rest.place - middle) <= 1 { now[id] = rest } else { now[id] = (time, middle) }
            }
            for (id, rest) in before where now[id]?.since != rest.since { add(id, time - rest.since) }
            resting[head[1]] = now
        }
        for rows in resting.values { rows.forEach { add($0.key, end - $0.value.since) } }
        return longest
    }
}
