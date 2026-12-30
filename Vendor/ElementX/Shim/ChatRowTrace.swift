#if DEBUG
import UIKit

/// Where a list's rows are drawn, for the UI tests: at every frame in which something moved, one line in
/// the file IPHONEBLOG_ROW_TRACE names. XCUITest looks about once a second and misses what stood there
/// between two looks. It takes the places from the drawn layers and knows nothing of `ChatVisitRule`, so
/// a test can hold what counts as read against it.
///
/// A line: milliseconds since 1970 and the list's number, then a tab and "<event ID> <top> <bottom>" for
/// each row, in the window's points. No rows: the list is not on screen.
@MainActor
final class ChatRowTrace {
    private static var lists = 0
    /// How often a row was built, for the test that a green dot builds none (hub#237, ReaderPlaceTests).
    static var built = 0

    private let file: FileHandle
    private let list: Int
    private let rows: @MainActor () -> [(id: String, cell: UITableViewCell)]?
    private var last: String?

    /// - Parameter rows: the rows the table holds; nil once it is gone, which ends the trace.
    static func start(rows: @escaping @MainActor () -> [(id: String, cell: UITableViewCell)]?) {
        guard let path = ProcessInfo.processInfo.environment["IPHONEBLOG_ROW_TRACE"] else { return }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        let trace = ChatRowTrace(file: file, rows: rows)
        // The run loop holds the link, and the link holds the trace.
        CADisplayLink(target: trace, selector: #selector(tick(_:))).add(to: .main, forMode: .common)
    }

    private init(file: FileHandle, rows: @escaping @MainActor () -> [(id: String, cell: UITableViewCell)]?) {
        Self.lists += 1
        list = Self.lists
        self.file = file
        self.rows = rows
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let rows = rows() else {
            link.invalidate()
            if last?.isEmpty == false { write("") }
            return
        }
        let places = UIApplication.shared.applicationState == .active ? rows.compactMap(place).sorted().joined() : ""
        if places != last { write(places) }
    }

    /// Where the row is drawn now, also in the middle of an animation.
    private func place(_ row: (id: String, cell: UITableViewCell)) -> String? {
        guard let window = row.cell.window, !row.cell.isHidden,
              let drawn = row.cell.layer.presentation(), let screen = window.layer.presentation() else { return nil }
        let frame = drawn.convert(drawn.bounds, to: screen)
        return "\t\(row.id) \(Int(frame.minY.rounded())) \(Int(frame.maxY.rounded()))"
    }

    private func write(_ places: String) {
        last = places
        // Several lists can write at once, a room's and its thread's: each line goes to the end as it is then.
        file.seekToEndOfFile()
        file.write(Data("\(Int(Date.now.timeIntervalSince1970 * 1000)) \(list)\(places)\n".utf8))
    }
}
#endif
