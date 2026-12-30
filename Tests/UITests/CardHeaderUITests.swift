import XCTest

/// The iPad's cards have no navigation bar: what a page needs at its top stands in the page. On every
/// card its round buttons stand in one place, whole in the card, in one size and with the same glass
/// (hub#254): a conversation, a request, the list with "Neue Nachricht", a thread over its room and
/// beside it. A conversation's header is a thread's: no line under it, the messages fade out there.
final class CardHeaderUITests: DirectMessagesTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
        try XCTSkipUnless(RedDotsRig.isPad, "the iPhone's pages have a navigation bar")
        try XCTSkipUnless(Brand.directMessages, "built without direct messages")
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
    }

    func testUprightInTheDark() throws { try walk(.portrait, "dark") }
    func testSidewaysInTheDark() throws { try walk(.landscapeLeft, "dark") }
    func testUprightInTheLight() throws { try walk(.portrait, "light") }
    func testSidewaysInTheLight() throws { try walk(.landscapeLeft, "light") }
    func testUprightWithTheLargestText() throws { try walk(.portrait, "dark", size: "UICTContentSizeCategoryAccessibilityXXXL") }
    func testSidewaysWithTheLargestText() throws { try walk(.landscapeLeft, "dark", size: "UICTContentSizeCategoryAccessibilityXXXL") }

    /// The glass is another one then; the fade is drawn, not see-through, and stays (hub#251).
    func testWithReduceTransparency() throws {
        addTeardownBlock { @MainActor in try ReduceTransparencyUITests.reduceTransparency(false) }
        try ReduceTransparencyUITests.reduceTransparency(true)
        try walk(.landscapeLeft, "light", more: "-transparenz-reduziert")
        try walk(.portrait, "dark", more: "-transparenz-reduziert")
    }

    // MARK: The way through the cards

    private func walk(_ side: UIDeviceOrientation, _ look: String, size: String? = nil, more: String = "") throws {
        let rig = try RedDotsRig(self, room: "Direkt")
        let root = try rig.anna.send("Wer war schon einmal dort?", in: rig.room)
        // More than fits: at the end the messages run out under the header.
        let lines = (1...30).map { "Zeile \($0), lang genug, dass unter dem Kopf in jedem Fall etwas steht, was dort verlaufen kann" }
        let replies = try lines.map { try rig.anna.send($0, in: rig.room, thread: root) }
        try rig.member.readToNewest(in: rig.room)
        try rig.member.readReceipt(replies[replies.count - 1], in: rig.room, thread: root)
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        let stub = DirectMessagesStub(rig)
        stub.attach(to: proxy)
        MemberSearchStub(rig.member, .on).attach(to: proxy)
        let room = try stub.haveConversation("Magst du mir von deinem Garten erzählen?")
        try stub.ask("Und noch eine Frage?")
        for line in lines { try rig.anna.send(line, in: room) }
        try rig.member.readToNewest(in: room, isPrivate: true)
        try rig.anna.send("Gern, er ist gerade voller Tomaten.", in: room)

        XCUIDevice.shared.orientation = side
        let name = "card-\(side.isLandscape ? "quer" : "hoch")-\(look == "dark" ? "dunkel" : "hell")\(size == nil ? "" : "-groesste-schrift")\(more)"
        let place = ["IPHONEBLOG_EXPOSE_BADGES": "1", "IPHONEBLOG_APPEARANCE": look], isDark = look == "dark"
        let arguments = size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []
        var app = rig.launch(through: proxy, extra: place, arguments: arguments)
        XCTAssertTrue(waitUntil(timeout: 120) { !self.badges(app).isEmpty }, "the app did not start")
        try XCTSkipUnless(isWide(app), "this window has the iPhone's layout, with its bar")

        // "Für dich" has its list beside it: no way back there. First, while the message is new to the member.
        // (Held upright, an iPad mini has no such tab in its bar, nor an 11-inch iPad with large text, ios#559.)
        if (app.windows.firstMatch.frame.width > 800 && size == nil) || tab("Für dich", app).waitForExistence(timeout: 5) {
            openForYou(app)
            let entry = app.buttons.matching(identifier: "foryou.room").firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 30), "the conversation is not in \"Für dich\"")
            entry.tap()
            XCTAssertTrue(waitUntil(timeout: 30) { self.find(app, "conversation.title").isHittable }, "the conversation does not open in \"Für dich\"")
            check(app, "\(name)-fuer-dich", right: [app.buttons["conversation.menu"]], isDark, fades: true)
        }

        backToDirekt(app)
        openConversations(app)
        XCTAssertTrue(find(app, "conversations.row").waitForExistence(timeout: 60), "no conversation")
        check(app, "\(name)-liste", right: [app.buttons["directs.new"]], isDark, under: app.staticTexts["directs.title"])

        find(app, "conversations.requests").tap()
        XCTAssertTrue(app.staticTexts["request.text"].waitForExistence(timeout: 30), "the request does not open")
        check(app, "\(name)-anfrage", left: app.buttons["direct.back"], isDark)
        app.buttons["direct.back"].tap()

        XCTAssertTrue(waitUntil(timeout: 20) { self.find(app, "conversations.row").isHittable }, "the way back does not lead to the list")
        find(app, "conversations.row").tap()
        XCTAssertTrue(find(app, "conversation.title").waitForExistence(timeout: 30), "the conversation does not open")
        check(app, "\(name)-gespraech", left: app.buttons["direct.back"], right: [app.buttons["conversation.menu"]], isDark, fades: true)

        // Its profile and "Neue Nachricht" are sheets with the system's bar; the conversation stays as it was.
        find(app, "conversation.title").tap()
        sleep(3)
        attach(app, "\(name)-profil")
        app.terminate()

        // The thread over its room; where the window is wide enough, beside it, with its ✕.
        app = rig.launch(inRoom: true, through: proxy, extra: place, arguments: arguments)
        let way = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Antwort'")).firstMatch
        XCTAssertTrue(way.waitForExistence(timeout: 120), "the room has no way to the thread")
        way.tap()
        let menu = app.buttons["thread.menu"].firstMatch, close = app.buttons["Thread schließen"], back = app.buttons["thread.back"]
        XCTAssertTrue(waitUntil(timeout: 60) { menu.exists && (close.exists || back.exists) }, "the thread does not open")
        if close.exists {
            check(app, "\(name)-thread-daneben", right: [menu, close], isDark, fades: true)
        } else {
            check(app, "\(name)-thread", left: back, right: [menu], isDark, fades: true)
        }
    }

    // MARK: The place and the glass

    /// The list's title is the one of the card beside it, in one line with it (hub#255), and its button stands
    /// in the middle beside the title. Everywhere else, each button: 44 by 44 points, its line in the middle 12 + 22 points below the card's top edge (the
    /// list's card beside it has the same), the outer ones 16 points clear of the sides. At the largest
    /// text a thread's two lines are higher than the buttons, which then stand in the middle beside them.
    private func check(_ app: XCUIApplication, _ name: String, left: XCUIElement? = nil, right: [XCUIElement] = [], _ isDark: Bool,
                       fades: Bool = false, under title: XCUIElement? = nil) {
        let buttons = [left].compactMap(\.self) + right
        for button in buttons { XCTAssertTrue(button.waitForExistence(timeout: 20), "\(name): \(button) is missing") }
        sleep(2) // the page has slid in
        let shot = XCUIScreen.main.screenshot(), picture = XCTAttachment(screenshot: shot)
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        let list = find(app, "wide.list").frame, window = app.frame
        let card = CGRect(x: list.maxX + 16, y: list.minY, width: window.maxX - 16 - list.maxX - 16, height: list.height)
        let frames = buttons.map(\.frame), seen = "\(name): card \(card), buttons \(frames)"
        XCTContext.runActivity(named: "hub254 \(seen)") { _ in }
        for frame in frames {
            XCTAssertTrue(card.contains(frame), "a button is cut off at the card's edge; \(seen)")
            XCTAssertEqual(frame.width, 44, accuracy: 1, seen)
            XCTAssertEqual(frame.height, 44, accuracy: 1, seen)
            if title != nil {
                XCTAssertGreaterThanOrEqual(frame.minY - card.minY, 12, seen)
            } else if name.contains("groesste-schrift"), name.contains("thread") {
                XCTAssertGreaterThanOrEqual(frame.minY - card.minY, 11, seen)
                XCTAssertEqual(frame.midY, frames[0].midY, accuracy: 1, seen)
            } else {
                XCTAssertEqual(frame.minY - card.minY, 12, accuracy: 1, seen)
            }
        }
        if left != nil { XCTAssertEqual(frames[0].minX - card.minX, 16, accuracy: 1, seen) }
        if !right.isEmpty, let last = frames.last { XCTAssertEqual(card.maxX - last.maxX, 16, accuracy: 1, seen) }

        if let title {
            guard title.waitForExistence(timeout: 5) else { return XCTFail("\(name): no title") }
            let mine = title.frame, beside = app.staticTexts["Foyer"].firstMatch.frame
            XCTAssertEqual(title.label, "Direkt")
            XCTAssertEqual(mine.minX - card.minX, 20, accuracy: 1, "\(name): \(mine) in \(card)")
            XCTAssertEqual(mine.minY, beside.minY, accuracy: 1, "\(name): not in one line with \"Foyer\"")
            XCTAssertEqual(mine.height, beside.height, accuracy: 1, "\(name): not as large as \"Foyer\"")
            for frame in frames {
                XCTAssertEqual(frame.midY, mine.midY, accuracy: 1, "\(name): the button is not at the title's height; \(seen)")
                XCTAssertGreaterThanOrEqual(frame.minX - mine.maxX, 8, "\(name): the button lies on the title; \(seen)")
            }
            XCTAssertGreaterThanOrEqual(find(app, "conversations.requests").frame.minY, mine.maxY, "\(name): the list begins under the title")
        }
        guard let pixels = Pixels(shot.image, width: window.width) else { return XCTFail("\(name): no picture") }
        // (At the largest text the thread's title reaches further down than its buttons.)
        if fades, !(name.contains("groesste-schrift") && name.contains("thread")), let bottom = frames.map(\.maxY).max() { checkFade(pixels, card, below: bottom, name) }
        // In the dark the glass is lighter than the card, with Reduce Transparency darker. Looked at between
        // the sign and the rim, above and below, and on the card beside it.
        guard isDark else { return }
        for (button, frame) in zip(buttons, frames) {
            let ground = pixels.light(CGPoint(x: frame.midX, y: frame.maxY + 3))
            for y in [frame.midY - 15, frame.midY + 15] {
                let glass = pixels.light(CGPoint(x: frame.midX, y: y))
                XCTAssertGreaterThan(abs(glass - ground), 0.02, "\(name): \(button.identifier) has no round glass (\(glass) on \(ground)); \(seen)")
            }
        }
    }

    /// Below the header, which ends 4 points under its buttons: no line from side to side, the messages
    /// all but gone in the first points and whole after the 40 points of the fade.
    private func checkFade(_ pixels: Pixels, _ card: CGRect, below bottom: CGFloat, _ name: String) {
        let ground = pixels.light(CGPoint(x: card.minX + 6, y: bottom + 2))
        func strongest(_ from: CGFloat, _ to: CGFloat, _ columns: StrideTo<CGFloat>) -> Double {
            stride(from: from, to: to, by: 0.5).flatMap { y in columns.map { abs(pixels.light(CGPoint(x: $0, y: y)) - ground) } }.max() ?? 0
        }
        let margin = strongest(bottom + 1, bottom + 24, stride(from: card.minX + 4, to: card.minX + 10, by: 1))
        XCTAssertLessThan(margin, 0.02, "\(name): a line under the header")
        let text = stride(from: card.minX + 70, to: card.maxX - 40, by: 0.5)
        let top = strongest(bottom + 4, bottom + 12, text), whole = strongest(bottom + 48, bottom + 170, text)
        XCTContext.runActivity(named: "hub254 \(name): fade \(top) of \(whole), margin \(margin)") { _ in }
        XCTAssertGreaterThan(whole, 0.5, "\(name): the messages below the fade cannot be read")
        XCTAssertLessThan(top, whole * 0.4, "\(name): the messages do not fade out under the header")
    }

    /// A screenshot's pixels by the window's points. The picture of an iPad on its side is drawn upright first.
    private struct Pixels {
        private let bytes: [UInt8], columns: Int, rows: Int, scale: CGFloat

        init?(_ image: UIImage, width: CGFloat) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
            let upright = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let picture = upright.cgImage else { return nil }
            columns = picture.width
            rows = picture.height
            scale = CGFloat(columns) / width
            var bytes = [UInt8](repeating: 0, count: columns * rows * 4)
            guard let context = CGContext(data: &bytes, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            self.bytes = bytes
        }

        /// From black, 0, to white, 1.
        func light(_ point: CGPoint) -> Double {
            let x = min(max(Int(point.x * scale), 0), columns - 1), y = min(max(Int(point.y * scale), 0), rows - 1), at = (y * columns + x) * 4
            return (Double(bytes[at]) + Double(bytes[at + 1]) + Double(bytes[at + 2])) / 765
        }
    }
}
