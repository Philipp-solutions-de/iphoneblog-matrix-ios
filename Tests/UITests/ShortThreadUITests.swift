import XCTest

/// A thread a little taller than the screen, and nobody knows where its new replies begin: its end
/// cannot be scrolled away, so a scroll at the end is all a reader can do, and it reads (C23, C31, hub#203).
final class ShortThreadUITests: XCTestCase {
    /// Above this the end goes out of sight, and going up and back would count anyway.
    private let tallest: CGFloat = 50

    override func setUp() {
        continueAfterFailure = false
    }

    func testAThreadThatJustDoesNotFitIsReadByAScroll() throws {
        let rig = try RedDotsRig(self, room: "Knapp")
        // How many replies fit is measured on a thread of its own: the other one is opened only once.
        let first = try thread(rig, "Probe", replies: 6)
        let news = try proxy(to: rig.member.base), list = try proxy(to: news.url)
        let refuse = {
            news.refuse("\"conn_id\":\"news\"")
            list.refuse("/m.thread?limit=100")
        }
        refuse()
        var app = try open(rig, first.root, through: list)
        let bar = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'thread.header', 'thread.room'}")).firstMatch.frame.maxY
        let rows = try XCTUnwrap(places(app, rig), "no replies on screen")
        let height = (rows.newest - rows.oldest) / 5, space = rows.top - bar
        XCTAssertGreaterThan(space, height, "six replies fill the screen")
        let count = 6 + Int(space / height) + 1
        note("a reply is \(height) points tall, \(space) are free over six of them: \(count) replies")

        // The list's way here lies close to the 50 points where any version reads (48 on the iPhone): green
        // says that such a thread is read, not that `staysInSight` did it. ReadingRuleTableTests says that.
        // More than the replies takes room, so the first thread can turn out too long. Then a new one with
        // fewer: a reply is lower than `tallest`, so one length fits.
        var replies = count, newest = "", root = ""
        for attempt in 1...3 {
            let long = try thread(rig, "Faden \(attempt)", replies: replies)
            (newest, root) = (long.newest, long.root)
            app = try open(rig, root, through: list)
            // The thread stops waiting for the answer after five seconds.
            sleep(12)
            XCTAssertTrue(news.refusals > 0 && list.refusals > 0, "the app asked neither, so nothing was refused")
            XCTAssertTrue(rig.isNew(newest, root: root), "read before anyone touched the list")
            let before = try XCTUnwrap(places(app, rig)?.newest, "the newest reply is not on screen")
            app.drag(by: 150)
            sleep(2)
            let up = try XCTUnwrap(places(app, rig)?.newest, "the newest reply left the screen") - before
            note("\(replies) replies: the list moved by \(up) points of \(tallest)")
            attach(app, "\(replies) replies, scrolled up")
            if up > 2, up < tallest { break }
            XCTAssertLessThan(attempt, 3, "no length found that just does not fit")
            replies += up > 2 ? -Int(((up - tallest) / height).rounded(.up)) : 1
        }
        app.drag(by: -150)
        var isRead = false
        for _ in 1...10 where !isRead {
            sleep(1)
            isRead = rig.isRead(newest, root: root)
        }
        note("read after the scroll: \(isRead)")
        XCTAssertTrue(isRead, "the scroll at the end did not read")
    }

    private func thread(_ rig: RedDotsRig, _ title: String, replies: Int) throws -> (root: String, newest: String) {
        let root = try rig.anna.send("\(title) \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        var newest = ""
        for n in 1...replies { newest = try rig.anna.send("Punkt \(n) \(rig.stamp)", in: rig.room, thread: root) }
        return (root, newest)
    }

    private func proxy(to base: String) throws -> CuttableProxy {
        let proxy = try CuttableProxy(to: base)
        addTeardownBlock { proxy.stop() }
        return proxy
    }

    private func open(_ rig: RedDotsRig, _ root: String, through proxy: CuttableProxy) throws -> XCUIApplication {
        let app: XCUIApplication
        if RedDotsRig.isPad {
            // The start switch opens threads on the iPhone only. Here the room comes first; its newest card is this thread's.
            app = rig.launch(inRoom: true, through: proxy)
            let cards = app.buttons.matching(identifier: "thread-row")
            XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 120), "no thread card in the room")
            sleep(3)
            try XCTUnwrap(cards.allElementsBoundByIndex.max { $0.frame.maxY < $1.frame.maxY }).tap()
        } else {
            app = rig.launch(through: proxy, extra: ["IPHONEBLOG_START_THREAD": "\(rig.room)|\(root)"])
        }
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 120), "the thread did not open")
        sleep(5)
        return app
    }

    /// The Foyer's rooms stand left of the thread.
    private static let listMinX: CGFloat = RedDotsRig.isPad ? 265 : 0

    /// Where the replies stand, and the top of the whole list, from one snapshot.
    private func places(_ app: XCUIApplication, _ rig: RedDotsRig) -> (top: CGFloat, oldest: CGFloat, newest: CGFloat)? {
        guard let root = try? app.snapshot() else { return nil }
        var top = CGFloat.infinity, replies: [Int: CGRect] = [:]
        func walk(_ node: XCUIElementSnapshot) {
            if node.frame.minX >= Self.listMinX, node.frame.height > 0 {
                if node.elementType == .cell { top = min(top, node.frame.minY) }
                if node.elementType == .other, let match = node.label.firstMatch(of: #/Punkt (\d+) (\d+)/#), match.2 == "\(rig.stamp)", let number = Int(match.1),
                   node.frame.height < replies[number]?.height ?? 160 { replies[number] = node.frame }
            }
            node.children.forEach(walk)
        }
        walk(root)
        guard let oldest = replies.min(by: { $0.key < $1.key }), let newest = replies.max(by: { $0.key < $1.key }) else { return nil }
        return (top, oldest.value.maxY, newest.value.maxY)
    }

    private func note(_ text: String) {
        XCTContext.runActivity(named: "hub203: short thread: \(text)") { _ in }
    }
}

private extension XCUIApplication {
    /// Moves the list; positive: towards older replies.
    func drag(by points: CGFloat) {
        let start = coordinate(withNormalizedOffset: CGVector(dx: RedDotsRig.isPad ? 0.7 : 0.5, dy: points > 0 ? 0.35 : 0.7))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: points)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }
}
