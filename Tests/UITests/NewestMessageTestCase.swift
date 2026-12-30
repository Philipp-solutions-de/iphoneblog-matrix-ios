import XCTest

/// For tests of one question: does a room in #one show the message it should? A red test says where the
/// list stood: how tall it is, its offset, its insets and its frame (`ChatRowTrace`).
class NewestMessageTestCase: XCTestCase {
    static let count = 40
    static let word = "Zeile"
    let trace = RowTrace()

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: The room

    struct Room {
        let id: String
        let stamp: Int
        var ids: [String]
        let me: TestServer
        let other: TestServer

        var newest: String { ids[ids.count - 1] }

        /// The next messages of the room, one line or several, as a real room has them.
        mutating func write(_ count: Int) throws {
            for _ in 0..<count {
                let n = ids.count + 1
                let more = n % 4 == 2 ? " mit einem längeren Text, der auch bei normaler Schrift über mehrere Zeilen läuft und die Zeile höher macht" : ""
                ids.append(try other.send("\(NewestMessageTestCase.word) \(n) \(stamp)\(more)", in: id))
            }
        }
    }

    /// A room in #one with 40 messages, read up to one of them.
    func makeRoom(readUpTo read: Int) throws -> Room {
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        let stamp = Int(Date().timeIntervalSince1970)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom("Schriftgröße \(stamp)")
        try me.addChild(room, toSpace: space, order: "z\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
        try other.join(room)
        var made = Room(id: room, stamp: stamp, ids: [], me: me, other: other)
        try made.write(Self.count)
        try me.readReceipt(made.ids[read - 1], in: room, thread: nil)
        return made
    }

    /// A fresh start in the room, at the size and with the reading position a member has.
    func open(_ room: Room, _ size: String, thread root: String? = nil, through proxy: CuttableProxy? = nil, _ extra: [String: String] = [:]) throws -> XCUIApplication {
        var place = [
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room.id,
            "IPHONEBLOG_READ_START": "1", "IPHONEBLOG_ROW_TRACE": trace.path,
        ]
        if let root { place["IPHONEBLOG_START_THREAD"] = "\(room.id)|\(root)" }
        if let proxy { place["IPHONEBLOG_HOMESERVER"] = proxy.url }
        trace.clear()
        let app = TestApp.launch(place.merging(extra) { $1 }, arguments: TestApp.german + ["-UIPreferredContentSizeCategoryName", size], fresh: true)
        XCTAssertTrue(app.textViews["room-message_composer"].waitForExistence(timeout: 120), "the room did not open; \(trace.lists())")
        if root != nil, RedDotsRig.isPad {
            // The wide window starts in the thread's room; its card there opens the thread.
            let card = app.buttons.matching(identifier: "thread-row").firstMatch
            XCTAssertTrue(card.waitUntilHittable(timeout: 60), "no card of the thread in the room")
            card.tap()
            XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        }
        return app
    }

    /// A proxy in front of the server. The app keeps the address it signed in at: it signs out before the
    /// proxy goes, or the next test has a session that reaches nothing.
    func makeProxy(to server: TestServer) throws -> CuttableProxy {
        let proxy = try CuttableProxy(to: server.base)
        addTeardownBlock { @MainActor in
            proxy.restore()
            let out = TestApp.launch(["IPHONEBLOG_SIGNED_OUT": "1"], member: false, fresh: true)
            _ = out.wait(for: .runningForeground, timeout: 30)
            sleep(2)
            out.terminate()
            SharedApp.drop()
            proxy.stop()
        }
        return proxy
    }

    // MARK: On screen

    /// The message stands between the bars, is drawn there, and stays.
    /// - Parameter besideThread: the room, while a thread stands at its right.
    /// - Returns: how tall its row is.
    @discardableResult
    func check(_ app: XCUIApplication, _ room: Room, shows number: Int, besideThread: Bool = false, _ when: String) throws -> CGFloat {
        func look() -> Look { Look(app, trace.place(of: room.ids[number - 1]), leftField: besideThread) }
        _ = waitUntil(timeout: 45) { look().isInView }
        sleep(3) // Cards, pictures and the marks come late and can move the list.
        // The picture and the place are of one moment: the list can move in between.
        var now = look(), picture = Self.screen()
        for _ in 0..<5 {
            let after = look()
            if after.visible == now.visible { break }
            now = after
            picture = Self.screen()
        }
        keep(picture, when)
        XCTAssertTrue(now.isInView, "\(when): message \(number) is not in view; \(now); arrow \(app.buttons["room.jumpToEnd"].exists); lists: \(trace.lists())")
        let frame = try XCTUnwrap(now.visible)
        XCTAssertTrue(isDrawn(frame, picture), "\(when): message \(number) is said to be at \(frame), but nothing is drawn there; \(now); lists: \(trace.lists())")
        return now.height
    }

    /// One look at the room. Where the message stands says the app itself, from its drawn layers: of the two
    /// elements that name it, XCUITest gives one 28 points off (`RowsOnScreen`).
    /// Across, it looks above the input field only: on an iPad other lists stand beside the room. Of two
    /// fields the right one counts, the thread's beside its room, or the room's with `leftField`.
    private struct Look: CustomStringConvertible {
        /// The part of the message between the room bar and the input field.
        private(set) var visible: CGRect?
        private let message: ClosedRange<CGFloat>?
        private var top: CGFloat = 0
        private var composer: CGRect?

        init(_ app: XCUIApplication, _ message: ClosedRange<CGFloat>?, leftField: Bool = false) {
            self.message = message
            guard let root = try? app.snapshot() else { return }
            var field: CGRect?, bar: CGFloat = 0
            func walk(_ node: XCUIElementSnapshot) {
                if node.identifier == "one.roomBar.back" { bar = max(bar, node.frame.maxY) }
                if node.elementType == .textView, node.identifier == "room-message_composer",
                   field.map({ (node.frame.minX < $0.minX) == leftField }) ?? true { field = node.frame }
                node.children.forEach(walk)
            }
            walk(root)
            composer = field
            top = bar
            guard let message, let field, field.minY > bar else { return }
            let room = CGRect(x: field.minX, y: bar, width: field.width, height: field.minY - bar)
            let part = CGRect(x: field.minX, y: message.lowerBound, width: field.width, height: message.upperBound - message.lowerBound).intersection(room)
            visible = part.isNull ? nil : part
        }

        var height: CGFloat { message.map { $0.upperBound - $0.lowerBound } ?? 0 }

        /// The message's middle, or for one taller than the room a good part of the screen.
        var isInView: Bool {
            guard let visible, let composer else { return false }
            return visible.height >= min(height, composer.minY - top) / 2 && visible.height >= 10
        }

        var description: String {
            "message \(message.map { "\($0)" } ?? "not drawn"), in view \(visible.map { "\($0)" } ?? "nothing"), "
                + "room from \(top) to \(composer.map { "\($0.minY)" } ?? "no input field")"
        }
    }

    /// Text is on the picture there, light on dark or dark on light: a frame alone says what VoiceOver
    /// is told, not what the reader sees.
    func isDrawn(_ frame: CGRect, _ picture: UIImage) -> Bool {
        guard let image = picture.cgImage else { return false }
        let screen = UIScreen.main.bounds.size
        let scale = CGFloat(max(image.width, image.height)) / max(screen.width, screen.height)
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

    /// The screen, not the app: `app.screenshot()` of an iPad on its side is cut off. Upright, so that its
    /// pixels stand where the elements' frames say.
    static func screen() -> UIImage {
        let picture = XCUIScreen.main.screenshot().image
        guard picture.imageOrientation != .up else { return picture }
        let format = UIGraphicsImageRendererFormat()
        format.scale = picture.scale
        return UIGraphicsImageRenderer(size: picture.size, format: format).image { _ in picture.draw(at: .zero) }
    }

    func keep(_ picture: UIImage, _ name: String) {
        let shot = XCTAttachment(image: picture)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
