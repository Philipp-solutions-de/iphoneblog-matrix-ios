import XCTest

/// The app starts cold, with the sign-in it kept, straight into an article's comments: they open at the
/// first new one, and no comment counts as read before the reader has seen it.
@MainActor
final class CommentsColdStartUITests: XCTestCase {
    private static let count = 45

    override func setUp() { continueAfterFailure = false }

    /// The rows as drawn, frame by frame: the test looks about once a second and misses what stood there between.
    private let trace = RowTrace()

    func testKeptSignIn() throws { try start("kept") }
    func testKeptSignInWithSlowAnswers() throws { try start("kept-slow", slow: 6) }
    func testKeptSignInNeverOpenedBefore() throws { try start("kept-never-opened", readBefore: false) }
    func testKeptSignInThroughALink() throws { try start("kept-link", link: true) }
    // Repeats, for the comparison only: how often a start does not find its place.
    func testKeptSignInAgain2() throws { try start("kept-2") }
    func testKeptSignInThroughALinkAgain2() throws { try start("kept-link-2", link: true) }
    func testKeptSignInAgain3() throws { try start("kept-3") }
    func testKeptSignInThroughALinkAgain3() throws { try start("kept-link-3", link: true) }
    func testKeptSignInAgain4() throws { try start("kept-4") }
    func testKeptSignInThroughALinkAgain4() throws { try start("kept-link-4", link: true) }
    func testKeptSignInAgain5() throws { try start("kept-5") }
    func testKeptSignInThroughALinkAgain5() throws { try start("kept-link-5", link: true) }
    func testKeptSignInAgain6() throws { try start("kept-6") }
    func testKeptSignInThroughALinkAgain6() throws { try start("kept-link-6", link: true) }
    func testKeptSignInAgain7() throws { try start("kept-7") }
    func testKeptSignInThroughALinkAgain7() throws { try start("kept-link-7", link: true) }
    func testFreshSignIn() throws { try start("fresh", kept: false) }

    private func start(_ name: String, kept: Bool = true, readBefore: Bool = true, slow: Double = 0, link: Bool = false) throws {
        let rig = try RedDotsRig(self, room: "Kaltstart")
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_BLOG_ROOM"])
        try rig.member.setAccountData("de.iphoneblog.posting_notice", ["acknowledged": true])
        // In the blog's room before anything is written: what is older than the join counts as read.
        try rig.member.join(room)
        try rig.anna.join(room)
        let proxy = try CuttableProxy(to: rig.member.base)
        defer { proxy.stop() }
        let root = try rig.anna.send("Anfang \(rig.stamp)", in: room)
        let before = try (1...3).map { try rig.anna.send("Vorher \($0) \(rig.stamp)", in: room, thread: root) }
        let place = ["IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_START_DISCUSSION": root]
        if kept {
            let app = rig.launch(through: proxy, extra: readBefore ? place : ["IPHONEBLOG_START_TAB": "blog"])
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Für dich'")).firstMatch.waitForExistence(timeout: 120), "not signed in")
            if readBefore {
                toTheBlog(app)
                XCTAssertTrue(waitUntil(timeout: 60) { (try? rig.member.receiptsCover(before[2], in: room, thread: root)) == true }, "the first comments are not read")
            }
            sleep(5)
            app.terminate()
        }
        let new = try (1...Self.count).map { try rig.anna.send("Zeile \($0) \(rig.stamp)", in: room, thread: root) }
        if slow > 0 { proxy.delay("/m.thread?", by: slow) }
        var extra = place
        if link {
            extra = ["IPHONEBLOG_START_TAB": "blog", "IPHONEBLOG_OPEN_URL": self.link(room, new[Self.count - 1])]
        }
        extra["IPHONEBLOG_ROW_TRACE"] = trace.path
        let app = rig.launch(through: proxy, extra: extra)
        // A run that names its start tab keeps none, so this start goes to the Mediathek too; a member's does not.
        if !link { toTheBlog(app) }
        XCTAssertTrue(app.textViews["room-message_composer"].firstMatch.waitForExistence(timeout: 120), "the comments did not open")
        // What the reader has in sight in the first 20 seconds, and what the server has as read. Nobody touches anything.
        var log: [String] = [], seen: Set<Int> = []
        let opened = Date()
        while Date().timeIntervalSince(opened) < 20 {
            let lines = visible(rig.stamp, app)
            seen.formUnion(lines)
            let buttons = ["room.jumpToEnd", "room.firstNew"].filter { app.buttons[$0].firstMatch.exists }
            let now = "\(lines.first.map(String.init) ?? "-")…\(lines.last.map(String.init) ?? "-") \(buttons)"
            if log.last?.hasSuffix(now) != true { log.append("\(Int(Date().timeIntervalSince(opened))) s: \(now)") }
        }
        attach(app, "cold-\(name)")
        // On screen at rest for a moment, whatever came after.
        let rest = trace.longestRest(from: 60, to: app.textViews["room-message_composer"].firstMatch.frame.minY)
        let rested = Set(new.enumerated().filter { (rest[$0.element] ?? 0) >= 400 }.map { $0.offset + 1 })
        if slow > 0 { proxy.restore() }
        let read = new.indices.last { (try? rig.member.receiptsCover(new[$0], in: room, thread: root)) == true }.map { $0 + 1 } ?? 0
        let result = "COLD \(name) \(RedDotsRig.isPad ? "iPad" : "iPhone"): in sight \(log.joined(separator: " | ")); read up to \(read) of \(Self.count), seen \(seen.min() ?? 0)…\(seen.max() ?? 0), at rest \(rested.min() ?? 0)…\(rested.max() ?? 0)"
        print(result)
        let note = XCTAttachment(string: result)
        note.lifetime = .keepAlways
        add(note)
        // Without an answer they stand at the end, nothing is read, and "Zum ersten Neuen" shows the way (C23).
        if slow > 0, read == 0, app.buttons["room.firstNew"].firstMatch.exists { return }
        XCTAssertTrue(read == 0 || Set(1...read).isSubset(of: seen.union(rested)), "comments nobody saw count as read. \(result)")
        XCTAssertTrue(seen.contains(1), "the first new comment is not on screen, nobody has touched the list. \(result)")
    }

    /// Signed in after its start, the iPad goes to the Mediathek once (Router.wide); the comments stay open in the Blog tab.
    private func toTheBlog(_ app: XCUIApplication) {
        guard RedDotsRig.isPad else { return }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mediathek'")).firstMatch.waitForExistence(timeout: 120), "no wide window")
        sleep(2)
        app.buttons["Blog"].firstMatch.tap()
    }

    /// The numbers of the comments whose rows lie whole between the header and the field.
    private func visible(_ stamp: Int, _ app: XCUIApplication) -> [Int] {
        guard let root = try? app.snapshot() else { return [] }
        let field = app.textViews["room-message_composer"].firstMatch.frame
        var found: [Int] = []
        func text(_ node: XCUIElementSnapshot) -> String? {
            node.label.contains("Zeile ") && node.label.contains("\(stamp)") ? node.label : node.children.lazy.compactMap(text).first
        }
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType != .cell { return node.children.forEach(walk) }
            guard node.frame.minY >= 60, node.frame.maxY <= field.minY + 1, let label = text(node),
                  let number = label.components(separatedBy: "Zeile ").last?.prefix(while: \.isNumber) else { return }
            if let number = Int(number) { found.append(number) }
        }
        walk(root)
        return found.sorted()
    }

    private func link(_ room: String, _ event: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~$")
        return Brand.homeserverURL.trimmingCharacters(in: ["/"]) + "/#/" + [room, event].map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }
            .joined(separator: "/")
    }
}
