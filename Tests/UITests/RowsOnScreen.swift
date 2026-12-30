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

