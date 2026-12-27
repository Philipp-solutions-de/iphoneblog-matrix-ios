import XCTest

/// The timeline's messages on screen, from one snapshot of the app, and how far one has moved between two.
///
/// Where a message stands says its text, compared with the same element of the look before, and nothing
/// else does (ios#566):
/// - A message has a second element that names it, a stand-in for VoiceOver with the sender's name above the
///   text (`TimelineItemAccessibilityModifier`), 28 points higher on the iPhone and 31 on the iPad. A thread
///   card makes it exactly as tall as the text, so "the smallest element" was the one before the card and
///   the other after it.
/// - A row's cell can be reported a card's height off at the first look after the cards came, while its
///   text in the same look, the app's own recording and the picture agree that nothing has moved.
/// - A row that has left the screen can still be named where it stood.
struct RowsOnScreen {
    struct Row: Equatable {
        let number: Int
        /// The upper edge of the text's element: only to be compared with the same of another look.
        let text: CGFloat
        /// The row's upper edge, as its cell says.
        let top: CGFloat
        let bottom: CGFloat
    }

    /// From top to bottom.
    let rows: [Row]
    /// Where messages begin to show: the timeline's top, or the lower edge of the bar over it.
    let line: CGFloat
    /// The numbers of the messages on screen that show a thread card, from the same snapshot.
    let cards: [Int]

    /// - Parameter found: every row with a number, in any order, those that are left over among them.
    /// - Parameter cardCells: the upper edges of the cells that hold a card.
    init(_ found: [Row], line: CGFloat, cardCells: [CGFloat] = []) {
        // The rows on screen are the longest run in which each next text stands a row below the one before:
        // a line at least, a card, a date and the "Neu" line at most.
        var best: [Row] = []
        let sorted = found.sorted { ($0.number, $0.text) < ($1.number, $1.text) }
        for start in sorted {
            var run = [start]
            while let last = run.last, let next = sorted.first(where: { $0.number == last.number + 1 && (15...200).contains($0.text - last.text) }) { run.append(next) }
            if run.count > best.count { best = run }
        }
        rows = best
        self.line = line
        cards = best.filter { cardCells.contains($0.top) }.map(\.number)
    }

    /// - Parameter word: the messages read "<word> N <stamp>", and nothing more.
    init(_ screen: XCUIElementSnapshot, _ word: String, _ stamp: Int) {
        var found: [Row] = [], cardCells: [CGFloat] = [], list: CGFloat = 0, bar: CGFloat = 0
        func walk(_ node: XCUIElementSnapshot, _ table: CGRect?, _ cell: CGRect?) {
            // The iPhone's room bar floats over the timeline and ends 4 points below its back button.
            if node.identifier == "one.roomBar.back" { bar = node.frame.maxY + 4 }
            let table = node.elementType == .table ? node.frame : table, cell = node.elementType == .cell ? node.frame : cell
            if let cell, node.identifier == "thread-row" { cardCells.append(cell.minY) }
            if let cell, node.frame.height > 0 {
                for text in [node.label, node.value as? String ?? ""] {
                    // The whole of it: the stand-in begins with the sender's name.
                    let words = text.split(separator: " ")
                    guard words.count == 3, words[0] == word, words[2] == "\(stamp)", let number = Int(words[1]) else { continue }
                    let row = Row(number: number, text: node.frame.minY, top: cell.minY, bottom: cell.maxY)
                    if !found.contains(row) { found.append(row) }
                    if let table { list = table.minY }
                }
            }
            node.children.forEach { walk($0, table, cell) }
        }
        walk(screen, nil, nil)
        self.init(found, line: max(list, bar), cardCells: cardCells)
    }

    /// The reader's message, the one the app keeps: the first that starts below the line. By the cells, so
    /// only from a look that says the same as the one before (`isSame`).
    var reader: Row? { rows.first { $0.top >= line - 1 } }

    func isSame(as other: RowsOnScreen) -> Bool {
        rows.count > 1 && rows.map(\.number) == other.rows.map(\.number)
            && zip(rows, other.rows).allSatisfy { abs($0.text - $1.text) < 1 && abs($0.top - $1.top) < 1 }
    }

    /// How far a message is from the place it had; nil when it is not on screen any more.
    func shift(of row: Row) -> CGFloat? {
        rows.first { $0.number == row.number }.map { $0.text - row.text }
    }

    /// Where that message is now, in words; nil when it is in its place.
    func move(of row: Row) -> String? {
        guard let shift = shift(of: row) else {
            // The first whose text is no higher than the reader's was.
            return "gone from the screen, in its place stands " + (rows.first { $0.text >= row.text - 20 }.map { "number \($0.number)" } ?? "no message")
        }
        return abs(shift) < 3 ? nil : String(format: "moved by %.0f pt", shift)
    }
}

/// The measure itself, without the app.
final class RowsOnScreenTests: XCTestCase {
    private typealias Row = RowsOnScreen.Row

    /// Messages from `first` on, each 41 points tall and 42 more with a card, the first one's top at `top`.
    /// `cells`: so far off are the cells.
    private func rows(from first: Int, at top: CGFloat, cells: CGFloat = 0, cards: (Int) -> Bool = { _ in false }) -> [Row] {
        var top = top
        return (first..<first + 14).map { number in
            let height: CGFloat = cards(number) ? 83 : 41
            defer { top += height }
            return Row(number: number, text: top + 47, top: top + cells, bottom: top + cells + height)
        }
    }

    func testTheMeasureSeesEveryMove() throws {
        let before = RowsOnScreen(rows(from: 1, at: 62), line: 102)
        let reader = try XCTUnwrap(before.reader)
        XCTAssertEqual(reader.number, 2)
        for own in [true, false] {
            let cards: (Int) -> Bool = { $0.isMultiple(of: 2) == own }
            // Zeile 1 lies above the reader's message: its card pushes it up, not the reader's.
            let first = 62 - (cards(1) ? CGFloat(42) : 0)
            for cells: CGFloat in [0, -42, 42] {
                XCTAssertNil(RowsOnScreen(rows(from: 1, at: first, cells: cells, cards: cards), line: 102).move(of: reader), "in place")
                for moved: CGFloat in [-84, -42, -31, -28, -20, -3.5, 3.5, 20, 28, 31, 42, 84] {
                    let after = RowsOnScreen(rows(from: 1, at: first + moved, cells: cells, cards: cards), line: 102)
                    XCTAssertEqual(try XCTUnwrap(after.shift(of: reader)), moved, accuracy: 0.01, "own card \(own)")
                    XCTAssertNotNil(after.move(of: reader), "moved by \(moved), own card \(own)")
                }
            }
        }
        XCTAssertEqual(RowsOnScreen(rows(from: 1, at: 62), line: 102, cardCells: [103, 900]).cards, [2])
        XCTAssertTrue(before.isSame(as: before))
        XCTAssertFalse(before.isSame(as: RowsOnScreen(rows(from: 1, at: 62, cells: -42), line: 102)))
    }

    /// The iPad without the keeper: Zeile 5 stood where Zeile 2 had been, and the test read "moved by -31 pt",
    /// from a row that was not on screen any more (ios#566).
    func testARowThatIsLeftOverIsNotOnScreen() throws {
        let before = RowsOnScreen(rows(from: 1, at: 62), line: 102)
        let reader = try XCTUnwrap(before.reader)
        let screen = rows(from: 5, at: 100, cards: { $0.isMultiple(of: 2) })
        for off: CGFloat in [0, -31, 31] {
            let left = [Row(number: 2, text: reader.text + off, top: reader.top, bottom: reader.bottom),
                        Row(number: 4, text: reader.text + off + 82, top: reader.top + 82, bottom: reader.bottom + 82)]
            let after = RowsOnScreen(screen + left, line: 102)
            XCTAssertEqual(after.rows.first?.number, 5)
            XCTAssertNil(after.shift(of: reader))
            XCTAssertEqual(after.move(of: reader), "gone from the screen, in its place stands number 5")
        }
    }
}
