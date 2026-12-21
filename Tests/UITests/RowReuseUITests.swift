import XCTest

/// A timeline cell shows one message after another as the list scrolls, and its row is updated
/// in place, not built again (ios#520). What belongs to one message must stay with it: a link
/// preview does not show under the next message the cell shows, and every thread card shows its
/// own thread's count.
final class RowReuseUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// 30 messages, every second one with a link of its own; the list scrolls to the oldest and
    /// back, so cells show other messages on the way. A link preview stays under the message with
    /// that link: a cell that showed a link and now shows another message shows only its own.
    func testLinkPreviewsStayWithTheirMessage() throws {
        let me = try TestServer.signIn(1)
        let stamp = Int(Date().timeIntervalSince1970)
        let room = try makeRoom("Links \(stamp)", me: me)
        let count = 30
        for n in 1...count {
            if n % 2 == 0 {
                try me.send("Zeile \(n) \(stamp) https://l\(n)-\(stamp).example.org/", in: room)
            } else {
                try me.send("Zeile \(n) \(stamp) ohne Link", in: room)
            }
        }

        let app = launch(room: room)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "room did not open")
        XCTAssertTrue(waitFor(60) { self.cells(app, "Zeile", stamp)[count] != nil }, "the newest message is not shown")
        sleep(3) // previews try to load

        let host = try NSRegularExpression(pattern: "l(\\d+)-\(stamp)\\.example\\.org")
        var seen = Set<Int>()
        func check(_ step: String) {
            for (n, cell) in cells(app, "Zeile", stamp) {
                seen.insert(n)
                let text = cell.text
                let hosts = Set(host.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                    Range(match.range(at: 1), in: text).flatMap { Int(text[$0]) }
                })
                let foreign = hosts.subtracting([n])
                if !foreign.isEmpty { attach(app, "foreign-preview") }
                XCTAssertTrue(foreign.isEmpty, "\(step): the row of Zeile \(n) shows the link of Zeile \(foreign.sorted())")
            }
        }
        check("start")
        for i in 0..<12 {
            app.swipeDown(velocity: .fast)
            sleep(1)
            check("up \(i)")
        }
        for i in 0..<12 {
            app.swipeUp(velocity: .fast)
            sleep(1)
            check("down \(i)")
        }
        attach(app, "link-rows")
        XCTAssertGreaterThan(seen.count, 20, "the list did not scroll far enough to reuse cells: \(seen.sorted())")
    }

    /// Thread roots with 1, 2 or 3 replies between plain messages; after scrolling to the oldest
    /// and back, each card under a root names its own count.
    func testThreadCardsKeepTheirOwnCounts() throws {
        let me = try TestServer.signIn(1)
        let stamp = Int(Date().timeIntervalSince1970)
        let room = try makeRoom("Faeden \(stamp)", me: me)
        var expected: [Int: Int] = [:]
        for n in 1...24 {
            let root = try me.send("Faden \(n) \(stamp)", in: room)
            if n % 2 == 0 {
                let replies = n % 3 + 1
                expected[n] = replies
                for r in 1...replies { try me.send("Antwort \(r) auf \(n) \(stamp)", in: room, thread: root) }
            }
        }

        let app = launch(room: room)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "room did not open")
        XCTAssertTrue(waitFor(60) { self.cells(app, "Faden", stamp)[24] != nil }, "the newest root is not shown")
        sleep(3) // the cards' counts load

        var checked = Set<Int>()
        /// Cards whose count is not their thread's. A count that is still loading settles within
        /// seconds; one a reused cell carried over from another thread stays.
        func wrongCards() -> [String] {
            var wrong: [String] = []
            for (n, cell) in cells(app, "Faden", stamp) {
                guard let replies = expected[n], let card = cell.cards.first else { continue }
                checked.insert(n)
                if cell.cards.count != 1 || !card.contains("\(replies) Antwort") {
                    wrong.append("Faden \(n): \(cell.cards), expected \(replies)")
                }
            }
            return wrong
        }
        func check(_ step: String) {
            guard !wrongCards().isEmpty else { return }
            var wrong: [String] = []
            _ = waitFor(5) { wrong = wrongCards(); return wrong.isEmpty }
            if !wrong.isEmpty { attach(app, "wrong-card") }
            XCTAssertEqual(wrong, [], "\(step): cards with another thread's count")
        }
        for i in 0..<10 {
            app.swipeDown(velocity: .fast)
            sleep(1)
            check("up \(i)")
        }
        for i in 0..<10 {
            app.swipeUp(velocity: .fast)
            sleep(1)
            check("down \(i)")
        }
        attach(app, "thread-cards")
        XCTAssertGreaterThan(checked.count, 5, "too few cards checked: \(checked.sorted())")
    }

    // MARK: - Helpers

    private func makeRoom(_ name: String, me: TestServer) throws -> String {
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom(name)
        try me.addChild(room, toSpace: space, order: "z\(Int(Date().timeIntervalSince1970))")
        return room
    }

    private func launch(room: String) -> XCUIApplication {
        TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
    }

    /// One table cell: everything its elements say (labels and values), and its thread cards.
    private struct Cell {
        var text: String
        var cards: [String]
    }

    /// The cells showing "<word> N <stamp>" between the header and the composer, from one
    /// snapshot of the app, so text and cards come from the same moment of a moving list.
    private func cells(_ app: XCUIApplication, _ word: String, _ stamp: Int) -> [Int: Cell] {
        guard let root = try? app.snapshot() else { return [:] }
        let window = app.windows.firstMatch.frame
        let pattern = try? NSRegularExpression(pattern: "\\b\(word) (\\d+) \(stamp)")
        func collect(_ node: XCUIElementSnapshot, _ cell: inout Cell) {
            cell.text += " " + node.label
            if let value = node.value as? String { cell.text += " " + value }
            if node.identifier == "thread-row" { cell.cards.append(node.label) }
            node.children.forEach { collect($0, &cell) }
        }
        var found: [Int: Cell] = [:]
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType == .cell {
                guard node.frame.minY > window.minY + 120, node.frame.maxY < window.maxY - 120 else { return }
                var cell = Cell(text: "", cards: [])
                collect(node, &cell)
                let text = cell.text
                if let match = pattern?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                   let range = Range(match.range(at: 1), in: text), let number = Int(text[range]) {
                    found[number] = cell
                }
                return
            }
            node.children.forEach(walk)
        }
        walk(root)
        return found
    }

    private func waitFor(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 1)
        }
        return condition()
    }
}
