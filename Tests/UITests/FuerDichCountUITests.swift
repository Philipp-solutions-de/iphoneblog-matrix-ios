import XCTest

/// Für dich is the notification centre (ios#413): the number its list says, its tab badge and the
/// number the app writes on its icon are one, in messages (a thread with three mentions counts
/// 3). The #one tab carries no badge: its tiles show what is new. "Alle gelesen" reads every
/// notification: the tick in the bar on iPhone, the button in the list's header on iPad. Runs on
/// both: `DEVICE=<iPad udid> scripts/build.sh ui UI_ONLY=FuerDichCountUITests` for the iPad.
final class FuerDichCountUITests: XCTestCase {
    private var room: String { env["IPHONEBLOG_TEST_CHANNEL_ROOM"] ?? "" }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
    }

    func testListBadgeAndIconShowOneNumber() throws {
        let (me, other) = try (TestServer.signIn(1), TestServer.signIn(2))
        defer { me.signOut(); other.signOut() }
        let app = launch()
        tapForYou(app)

        // A clean start: whatever earlier tests left unread, read through "Alle gelesen". The
        // button is there only while something is unread (ForYouView, `count > 0`); since #488
        // a new account, or a second run, often starts with nothing unread, and then there is
        // nothing to tap.
        if let start = steadyNumbers(app), start.list > 0 { markAllRead(app) }
        XCTAssertNotNil(waitForNumbers(app) { $0.list == 0 && $0.badge == 0 && $0.icon == 0 },
                        "after Alle gelesen: \(numbersText(app))")

        // One mention in the room, a thread with three mentions, and plain messages, which are
        // Neu (the room's tile), not notifications.
        let stamp = Int(Date().timeIntervalSince1970)
        try other.send("Zählen Raum \(stamp) @\(me.userID)", in: room, mention: me.userID)
        let root = try other.send("Zählen Faden \(stamp)", in: room)
        for n in 1...3 { try other.send("Zählen Antwort \(n) \(stamp)", in: room, mention: me.userID, thread: root) }
        try other.send("Zählen nur neu \(stamp)", in: room)

        let thread = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@",
                                                      "Zählen Antwort 3 \(stamp)")).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 90), "the thread with three mentions is not in Für dich")
        XCTAssertTrue(waitFor { thread.label.contains("3 ungelesen") }, "the thread does not count 3: \(thread.label)")

        let numbers = try XCTUnwrap(waitForNumbers(app) { $0.list >= 4 && $0.list == $0.badge && $0.badge == $0.icon },
                                    "list, badge and icon differ: \(numbersText(app))")
        XCTAssertEqual(rowSum(app), numbers.list, "the rows do not add up to the list's number")
        save(app, isPad ? "fuer-dich-count-ipad" : "fuer-dich-count")

        // The #one tab has no badge though #Allgemein has new messages (iPhone: the iPad has no
        // #one tab, and its Foyer none either).
        if !isPad {
            let pixels = tabPixels(app, "one")
            XCTAssertLessThan(pixels.red, 20, "the one tab carries a badge")
            XCTAssertLessThan(pixels.teal, 20, "the one tab carries a badge")
        }

        // The long press on the Für dich tab, on both sizes: asked, then everything read.
        let tab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Für dich'")).firstMatch
        tab.press(forDuration: 1.0)
        let confirm = app.buttons.matching(identifier: "foryou.confirmReadAll").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "the long press on Für dich asks nothing")
        confirm.tap()
        XCTAssertNotNil(waitForNumbers(app) { $0.list == 0 && $0.badge == 0 && $0.icon == 0 },
                        "after the long press: \(numbersText(app))")

        // "Alle gelesen" (iPhone: the tick in the bar; iPad: the list's header): every
        // notification, so all three numbers go to 0.
        try other.send("Zählen noch eine \(stamp)", in: room, mention: me.userID)
        XCTAssertNotNil(waitForNumbers(app, timeout: 60) { $0.list == 1 && $0.badge == 1 && $0.icon == 1 },
                        "one more mention: \(numbersText(app))")
        save(app, isPad ? "fuer-dich-one-ipad" : "fuer-dich-one")
        markAllRead(app)
        XCTAssertNotNil(waitForNumbers(app) { $0.list == 0 && $0.badge == 0 && $0.icon == 0 },
                        "after Alle gelesen: \(numbersText(app))")
        save(app, isPad ? "fuer-dich-alle-gelesen-ipad" : "fuer-dich-alle-gelesen")
        SharedApp.drop()
    }

    // MARK: - Helpers

    private struct Numbers { let list: Int; let badge: Int; let icon: Int }

    private func launch() -> XCUIApplication {
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "mentions", "IPHONEBLOG_EXPOSE_BADGES": "1",
        ])
        return app
    }

    /// The Für dich tab; the iPad's title carries a space for its badge (MainView.roomForBadge).
    private func tapForYou(_ app: XCUIApplication) {
        let tab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Für dich'")).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 120), "not signed in")
        tab.tap()
        XCTAssertTrue(app.staticTexts["foryou.count"].waitForExistence(timeout: 60), "no count over the list")
    }

    private func markAllRead(_ app: XCUIApplication) {
        let button = app.buttons["foryou.markAllRead"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no Alle gelesen")
        button.tap()
    }

    /// The list's number ("N ungelesen" over it), the tab badge and the icon's number
    /// (MainView's debug.badges, "foryou=N icon=N").
    private func numbers(_ app: XCUIApplication) -> Numbers? {
        let count = app.staticTexts["foryou.count"]
        guard count.exists else { return nil }
        let list = count.label == "Alles gelesen" ? 0 : Int(count.label.split(separator: " ").first ?? "")
        let badges = app.descendants(matching: .any)["debug.badges"].label
        let values = badges.split(separator: " ").compactMap { $0.split(separator: "=").last.flatMap { Int($0) } }
        guard let list, values.count == 2 else { return nil }
        return Numbers(list: list, badge: values[0], icon: values[1])
    }

    private func numbersText(_ app: XCUIApplication) -> String {
        numbers(app).map { "list \($0.list), badge \($0.badge), icon \($0.icon)" } ?? "unreadable"
    }

    /// The numbers once Für dich has loaded and they hold still for five seconds: right after
    /// the launch the list may still say "Alles gelesen" before the server's list arrives.
    private func steadyNumbers(_ app: XCUIApplication, timeout: TimeInterval = 30) -> Numbers? {
        let end = Date().addingTimeInterval(timeout)
        var last: Numbers?
        var same = 0
        while Date() < end {
            let now = numbers(app)
            if let now, let last, now.list == last.list, now.badge == last.badge, now.icon == last.icon {
                same += 1
                if same >= 5 { return now }
            } else {
                same = 0
            }
            last = now
            sleep(1)
        }
        return last
    }

    private func waitForNumbers(_ app: XCUIApplication, timeout: TimeInterval = 45, _ ok: (Numbers) -> Bool) -> Numbers? {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if let found = numbers(app), ok(found) { return found }
            sleep(1)
        }
        return nil
    }

    private func waitFor(timeout: TimeInterval = 30, _ ok: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if ok() { return true }
            sleep(1)
        }
        return false
    }

    /// The rows' own counts ("…, 3 ungelesen"), added up.
    private func rowSum(_ app: XCUIApplication) -> Int {
        app.buttons.matching(NSPredicate(format: "identifier IN {'foryou.thread', 'foryou.room'} AND label CONTAINS ' ungelesen'"))
            .allElementsBoundByIndex
            .compactMap { row in
                row.label.components(separatedBy: ", ").last { $0.hasSuffix(" ungelesen") }
                    .flatMap { Int($0.split(separator: " ").first ?? "") }
            }
            .reduce(0, +)
    }

    /// Clearly coloured pixels on a tab: a badge is red on the one tab, teal elsewhere.
    private func tabPixels(_ app: XCUIApplication, _ label: String) -> (red: Int, teal: Int) {
        guard let image = app.tabBars.buttons[label].firstMatch.screenshot().image.cgImage else { return (0, 0) }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (0, 0) }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var red = 0, teal = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            let maxC = max(r, g, b), delta = maxC - min(r, g, b)
            guard maxC > 0.25, delta / maxC > 0.35 else { continue }
            if maxC == r { red += 1 } else if g > r && b > r { teal += 1 }
        }
        return (red, teal)
    }

    private func save(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
