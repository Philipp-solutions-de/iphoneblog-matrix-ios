#if DEBUG
import UIKit

/// Where a list's rows are drawn, for the UI tests: at every frame in which something moved, one line in
/// the file IPHONEBLOG_ROW_TRACE names. XCUITest looks about once a second and misses what stood there
/// between two looks. It takes the places from the drawn layers and knows nothing of `ChatVisitRule`, so
/// a test can hold what counts as read against it.
///
/// A line: milliseconds since 1970 and the list's number, then a tab and "<event ID> <top> <bottom>" for
/// each row, in the window's points. No rows: the list is not on screen.
///
/// The list itself goes to "<file>.list", one line whenever it changes: how tall its content is, where it
/// stands, its insets and its frame. A test whose rows are not in view then says why (`RowTrace.lists`).
@MainActor
final class ChatRowTrace {
    private static var lists = 0
    /// How often a row was built, for the test that a green dot builds none (hub#237, ReaderPlaceTests).
    static var built = 0

    private let file: FileHandle
    private let list: Int
    private let rows: @MainActor () -> [(id: String, cell: UITableViewCell)]?
    private var last: String?
    private let listFile: FileHandle?
    private let table: @MainActor () -> UITableView?
    private var lastList: String?

    /// - Parameter table: the list itself.
    /// - Parameter rows: the rows the table holds; nil once it is gone, which ends the trace.
    static func start(table: @escaping @MainActor () -> UITableView?, rows: @escaping @MainActor () -> [(id: String, cell: UITableViewCell)]?) {
        guard let path = ProcessInfo.processInfo.environment["IPHONEBLOG_ROW_TRACE"] else { return }
        for path in [path, path + ".list"] where !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        let trace = ChatRowTrace(file: file, listFile: FileHandle(forWritingAtPath: path + ".list"), table: table, rows: rows)
        // The run loop holds the link, and the link holds the trace.
        CADisplayLink(target: trace, selector: #selector(tick(_:))).add(to: .main, forMode: .common)
    }

    private init(file: FileHandle, listFile: FileHandle?, table: @escaping @MainActor () -> UITableView?, rows: @escaping @MainActor () -> [(id: String, cell: UITableViewCell)]?) {
        Self.lists += 1
        list = Self.lists
        self.file = file
        self.listFile = listFile
        self.table = table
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
        let numbers = table().map { Self.describe($0) } ?? ""
        if numbers != lastList {
            lastList = numbers
            Self.append("\(list) \(numbers)", to: listFile)
        }
    }

    /// The list in numbers. It is upside down: `inset top` is what is covered at the bottom of the screen, and
    /// at its newest row the offset is minus that inset.
    private static func describe(_ table: UITableView) -> String {
        func points(_ value: CGFloat) -> String { String(Int(value.rounded())) }
        let frame = table.window.map { table.convert(table.bounds, to: $0) } ?? .null
        let rows = (0..<table.numberOfSections).map { String(table.numberOfRows(inSection: $0)) }.joined(separator: "+")
        return [
            "rows \(rows) (\(table.visibleCells.count) built)",
            "content height \(points(table.contentSize.height))",
            "offset \(points(table.contentOffset.y))",
            "inset top \(points(table.contentInset.top)) bottom \(points(table.contentInset.bottom))",
            "adjusted top \(points(table.adjustedContentInset.top)) bottom \(points(table.adjustedContentInset.bottom))",
            frame.isNull ? "not in a window" : "frame y \(points(frame.minY)) to \(points(frame.maxY))",
            "alpha \(table.alpha)\(table.isHidden ? " hidden" : "")",
        ].joined(separator: ", ")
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
        Self.append("\(list)\(places)", to: file)
    }

    /// Several lists can write at once, a room's and its thread's: each line goes to the end as it is then.
    private static func append(_ line: String, to file: FileHandle?) {
        file?.seekToEndOfFile()
        file?.write(Data("\(Int(Date.now.timeIntervalSince1970 * 1000)) \(line)\n".utf8))
    }
}
#endif
