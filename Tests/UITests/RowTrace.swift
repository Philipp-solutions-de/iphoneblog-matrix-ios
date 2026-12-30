import Foundation

/// What stood on screen at every frame, as the app drew it (`ChatRowTrace`, IPHONEBLOG_ROW_TRACE). App and
/// test share the file by its path, which works in the simulator only.
struct RowTrace {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("rows-\(UUID().uuidString).txt").path

    /// Grows whenever a row moves.
    var size: UInt64 { (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64) ?? 0 }

    /// The last places of the chat lists themselves (height, offset, insets, frame), for a failure message.
    func lists(_ count: Int = 3) -> String {
        let lines = ((try? String(contentsOfFile: path + ".list", encoding: .utf8)) ?? "").split(separator: "\n")
        return lines.isEmpty ? "the app wrote none" : lines.suffix(count).joined(separator: " | ")
    }

    /// Before another launch: its lists are counted from 1 again, and those of the last one would still stand there.
    func clear() {
        for path in [path, path + ".list"] { try? FileManager.default.removeItem(atPath: path) }
    }

    /// Where a row is drawn now, top and bottom in the window's points; nil: in no list on screen.
    func place(of id: String) -> ClosedRange<CGFloat>? {
        Self.place(of: id, in: (try? String(contentsOfFile: path, encoding: .utf8)) ?? "")
    }

    static func place(of id: String, in text: String) -> ClosedRange<CGFloat>? {
        var last: [Substring: [Substring]] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t"), head = parts[0].split(separator: " ")
            if head.count == 2 { last[head[1]] = Array(parts.dropFirst()) }
        }
        for part in last.values.joined() {
            let row = part.split(separator: " ")
            guard row.count == 3, row[0] == id, let top = Double(row[1]), let bottom = Double(row[2]), bottom > top else { continue }
            return top...bottom
        }
        return nil
    }

    /// How long each row rested in view, at its longest, in milliseconds: its middle between the bars, and
    /// not moving. A row that never was in view is not there.
    func longestRest(from top: CGFloat, to bottom: CGFloat, now: Date = .now) -> [String: Int] {
        Self.longestRest(in: (try? String(contentsOfFile: path, encoding: .utf8)) ?? "", from: top, to: bottom, until: Int(now.timeIntervalSince1970 * 1000))
    }

    static func longestRest(in text: String, from top: CGFloat, to bottom: CGFloat, until end: Int) -> [String: Int] {
        var longest: [String: Int] = [:]
        rests(in: text, from: top, to: bottom, until: end) { rows, time in
            for (id, since) in rows { longest[id] = max(longest[id] ?? 0, time - since) }
        }
        return longest
    }

    /// How far down the reader could read: the last of these rows that rested in view for `rest` milliseconds
    /// together with the first of them, counted from 1. 0: the first one never rested in view.
    func furthestRest(of rows: [String], from top: CGFloat, to bottom: CGFloat, now: Date = .now) -> Int {
        Self.furthestRest(of: rows, in: (try? String(contentsOfFile: path, encoding: .utf8)) ?? "", from: top, to: bottom, until: Int(now.timeIntervalSince1970 * 1000))
    }

    /// - Parameter rest: the app reads where the list has rested for 200 ms (`ChatOpeningWait.pause`); the trace can miss one frame of it.
    static func furthestRest(of rows: [String], in text: String, from top: CGFloat, to bottom: CGFloat, until end: Int, rest: Int = 200 - 17) -> Int {
        guard let first = rows.first else { return 0 }
        var furthest = 0
        rests(in: text, from: top, to: bottom, until: end) { resting, time in
            guard let start = resting[first] else { return }
            let last = rows.lastIndex { id in resting[id].map { time - max($0, start) >= rest } == true }
            furthest = max(furthest, last.map { $0 + 1 } ?? 0)
        }
        return furthest
    }

    /// Whether these rows of one list stayed once they had rested in their places together: each picture after
    /// that in which one of them is gone or stands elsewhere, in words. Nil: they never rested together.
    /// - Parameters:
    ///   - since: from this time on, in milliseconds since 1970.
    ///   - rest: how long they have to rest first.
    ///   - within: so far a row may move.
    func unrest(of rows: [String], since: Int = 0, until end: Int = .max, rest: Int = 300, within: Double = 2) -> [String]? {
        Self.unrest(of: rows, in: (try? String(contentsOfFile: path, encoding: .utf8)) ?? "", since: since, until: end, rest: rest, within: within)
    }

    static func unrest(of rows: [String], in text: String, since: Int = 0, until end: Int = .max, rest: Int = 300, within: Double = 2) -> [String]? {
        /// Where they have rested in each list, or since when they stand where they do now.
        var rested: [Substring: [Double]] = [:], standing: [Substring: (since: Int, tops: [Double])] = [:], found: [String] = []
        var list: Substring?
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t"), head = parts[0].split(separator: " ")
            guard head.count == 2, let time = Int(head[0]) else { continue }
            if let at = standing[head[1]], rested[head[1]] == nil, min(time, end) - max(at.since, since) >= rest {
                (rested[head[1]], list) = (at.tops, head[1])
            }
            guard time <= end else { break }
            var tops: [String: Double] = [:]
            for part in parts.dropFirst() {
                let row = part.split(separator: " ")
                if row.count == 3, let top = Double(row[1]) { tops[String(row[0])] = top }
            }
            if let places = rested[head[1]] {
                let moved = zip(rows, places).compactMap { row, place in
                    tops[row].map { abs($0 - place) > within ? "\(row) by \(Int($0 - place))" : nil } ?? "\(row) is gone"
                }
                if !moved.isEmpty { found.append("\(time): \(moved.joined(separator: ", "))") }
                continue
            }
            let now = rows.compactMap { tops[$0] }
            guard now.count == rows.count else { standing[head[1]] = nil; continue }
            if let at = standing[head[1]], zip(at.tops, now).allSatisfy({ abs($0 - $1) <= 1 }) { continue }
            standing[head[1]] = (time, now)
        }
        // The trace ends while they stand still.
        if list == nil, standing.values.contains(where: { $0.since < end }) { return [] }
        return list == nil ? nil : found
    }

    /// Every picture of a list until the next one: the rows in view, and since when each has not moved.
    private static func rests(in text: String, from top: CGFloat, to bottom: CGFloat, until end: Int, _ body: (_ rows: [String: Int], _ time: Int) -> Void) {
        var resting: [Substring: [String: (since: Int, place: Double)]] = [:]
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
            body(before.mapValues(\.since), time)
            resting[head[1]] = now
        }
        for rows in resting.values { body(rows.mapValues(\.since), end) }
    }
}
