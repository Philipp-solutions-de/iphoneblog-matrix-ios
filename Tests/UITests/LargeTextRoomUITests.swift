import XCTest

/// A room in #one shows its newest message at larger text sizes: opened with news, with nothing new,
/// and a second time from what the device kept. A red test says where the list stood: how tall it is,
/// its offset, its insets and its frame (`ChatRowTrace`).
final class LargeTextRoomUITests: XCTestCase {
    private static let count = 40
    private static let word = "Zeile"
    private let trace = RowTrace()

    override func setUp() {
        continueAfterFailure = false
    }

    func testWithNewsAtXL() throws { try withNews("UICTContentSizeCategoryXL") }
    func testWithNewsAtXXL() throws { try withNews("UICTContentSizeCategoryXXL") }
    func testWithNewsAtAccessibilityXL() throws { try withNews("UICTContentSizeCategoryAccessibilityXL") }

    func testNothingNewAtXL() throws { try nothingNew("UICTContentSizeCategoryXL") }
    func testNothingNewAtXXL() throws { try nothingNew("UICTContentSizeCategoryXXL") }
    func testNothingNewAtAccessibilityXL() throws { try nothingNew("UICTContentSizeCategoryAccessibilityXL") }

    /// The room opens at the first new message, the arrow leads to the newest, and the next start opens there.
    private func withNews(_ size: String) throws {
        let room = try makeRoom(readUpTo: 15)
        var app = try open(room, size)
        try check(app, room, shows: 16, "opened with news")
        let jump = app.buttons["room.jumpToEnd"]
        XCTAssertTrue(jump.waitForExistence(timeout: 10), "no Zum Ende springen at the first new message; \(trace.lists())")
        jump.tap()
        try check(app, room, shows: Self.count, "after Zum Ende springen")
        XCTAssertTrue(waitUntil(timeout: 30) { (try? room.me.receiptsCover(room.newest, in: room.id, thread: nil)) == true },
                      "no receipt for the newest message")
        app.terminate()

        app = try open(room, size)
        try check(app, room, shows: Self.count, "opened again from the device")
        XCTAssertTrue(app.buttons["room.jumpToEnd"].waitForNonExistence(timeout: 10), "opened again: Zum Ende springen with nothing new; \(trace.lists())")
    }

    /// The room opens at its newest message, without the arrow, the first time and the second.
    private func nothingNew(_ size: String) throws {
        let room = try makeRoom(readUpTo: Self.count)
        for start in ["opened with nothing new", "opened again from the device"] {
            let app = try open(room, size)
            try check(app, room, shows: Self.count, start)
            XCTAssertTrue(app.buttons["room.jumpToEnd"].waitForNonExistence(timeout: 10),
                          "\(start): Zum Ende springen with nothing new; \(trace.lists())")
            app.terminate()
        }
    }

    // MARK: The room

    private struct Room {
        let id: String
        let stamp: Int
        let newest: String
        let me: TestServer
    }

    /// Messages of one line and of several, as a real room has them.
    private func makeRoom(readUpTo read: Int) throws -> Room {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom("Schriftgröße \(stamp)")
        try me.addChild(room, toSpace: space, order: "z\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
        try other.join(room)
        var ids: [String] = []
        for n in 1...Self.count {
            let more = n.isMultiple(of: 4) ? " mit einem längeren Text, der auch bei normaler Schrift über mehrere Zeilen läuft und die Zeile höher macht" : ""
            ids.append(try other.send("\(Self.word) \(n) \(stamp)\(more)", in: room))
        }
        try me.readReceipt(ids[read - 1], in: room, thread: nil)
        return Room(id: room, stamp: stamp, newest: ids[Self.count - 1], me: me)
    }

    private func open(_ room: Room, _ size: String) throws -> XCUIApplication {
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room.id,
            "IPHONEBLOG_READ_START": "1", "IPHONEBLOG_ROW_TRACE": trace.path,
        ], arguments: TestApp.german + ["-UIPreferredContentSizeCategoryName", size], fresh: true)
        XCTAssertTrue(app.textViews["room-message_composer"].waitForExistence(timeout: 120), "the room did not open; \(trace.lists())")
        return app
    }

    // MARK: On screen

    /// The message stands between the bars, is drawn there, and stays.
    private func check(_ app: XCUIApplication, _ room: Room, shows number: Int, _ when: String) throws {
        func look() -> Look { Look(app, "\(Self.word) \(number) \(room.stamp)") }
        _ = waitUntil(timeout: 45) { look().isInView }
        sleep(3) // Cards, pictures and the marks come late and can move the list.
        let now = look()
        attach(app, when)
        XCTAssertTrue(now.isInView, "\(when): message \(number) is not in view; \(now); arrow \(app.buttons["room.jumpToEnd"].exists); lists: \(trace.lists())")
        let frame = try XCTUnwrap(now.visible)
        XCTAssertTrue(isDrawn(frame, app), "\(when): message \(number) is said to be at \(frame), but nothing is drawn there; \(now); lists: \(trace.lists())")
    }

    /// One look at the room, from one snapshot of the app.
    private struct Look: CustomStringConvertible {
        /// The part of the message between the room bar and the input field.
        private(set) var visible: CGRect?
        private var message: CGRect?
        private var top: CGFloat = 0
        private var composer: CGRect?
        /// How many elements name a message of this room, in view or not.
        private var named = 0

        init(_ app: XCUIApplication, _ text: String) {
            guard let root = try? app.snapshot() else { return }
            var found: CGRect?, field: CGRect?, bar: CGFloat = 0, names = 0
            func walk(_ node: XCUIElementSnapshot) {
                if node.identifier == "one.roomBar.back" { bar = max(bar, node.frame.maxY) }
                if node.elementType == .textView, node.identifier == "room-message_composer" { field = node.frame }
                if node.elementType == .other, node.label.contains("\(LargeTextRoomUITests.word) "), node.frame.height > 0 {
                    names += 1
                    if node.label.contains(text), found.map({ node.frame.height < $0.height }) ?? true { found = node.frame }
                }
                node.children.forEach(walk)
            }
            walk(root)
            message = found
            composer = field
            top = bar
            named = names
            guard let found, let field, field.minY > bar else { return }
            let room = CGRect(x: root.frame.minX, y: bar, width: root.frame.width, height: field.minY - bar)
            let part = found.intersection(room)
            visible = part.isNull ? nil : part
        }

        /// The message's middle, or for one taller than the room a good part of the screen.
        var isInView: Bool {
            guard let visible, let message, let composer else { return false }
            return visible.height >= min(message.height, composer.minY - top) / 2 && visible.height >= 10
        }

        var description: String {
            "message \(message.map { "\($0)" } ?? "not there"), in view \(visible.map { "\($0)" } ?? "nothing"), "
                + "room from \(top) to \(composer.map { "\($0.minY)" } ?? "no input field"), \(named) messages named"
        }
    }

    /// Text is on the picture there, light on dark or dark on light: a frame alone says what VoiceOver
    /// is told, not what the reader sees.
    private func isDrawn(_ frame: CGRect, _ app: XCUIApplication) -> Bool {
        let window = app.windows.firstMatch.frame
        guard let image = app.screenshot().image.cgImage, window.width > 0 else { return false }
        let scale = CGFloat(image.width) / window.width
        let area = CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale, height: frame.height * scale).integral
        guard let part = image.cropping(to: area) else { return false }
        var grey = [UInt8](repeating: 0, count: part.width * part.height)
        let drawn = grey.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: part.width, height: part.height, bitsPerComponent: 8,
                                          bytesPerRow: part.width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
            return true
        }
        guard drawn, let dark = grey.min(), let light = grey.max() else { return false }
        return Int(light) - Int(dark) > 100
    }
}
