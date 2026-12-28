import XCTest

/// #one's start screen, draft B (Thorsten, 2026-11-20): the cover flow's episode states, the room
/// and Threads rows, Videos, the episode page and its player, and progress kept after a
/// relaunch; screenshots in light and dark. Episodes come from the bundled fixture; with
/// IPHONEBLOG_EPISODES_LOCAL_VIDEO=1 they play the bundled sample.
final class OneHubUITests: XCTestCase {
    private let newest = "iphoneblog_one_527_kalenderwochen"

    override func setUp() {
        continueAfterFailure = false
    }

    /// The cover flow's first card: unwatched with "Neu", started with "Weiter ab" and the bar,
    /// watched with "Gesehen".
    func testCoverFlowShowsEachEpisodesState() throws {
        var app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1"])
        var first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120), "no episodes in the cover flow")
        XCTAssertTrue(app.buttons["one.videos.all"].exists && app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "one.room.")).firstMatch.exists, "Alle Videos und Folgen or the rooms missing")
        XCTAssertFalse(app.staticTexts["Videos"].exists, "a Videos heading (Thorsten, 2026-12-04: removed)")
        // The cover flow's last card names the list (#469; the app's VideosNames.heading).
        let heading = "Alle Videos und Wochenrückblicke"
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", heading + ", ")).firstMatch
        XCTAssertTrue(card.exists, "the cover flow's last card does not say \(heading)")
        XCTAssertFalse(app.staticTexts["Alle Videos"].exists, "the cover flow's last card still says Alle Videos")
        XCTAssertTrue(first.label.contains("Fokus-Modi, die wirklich helfen"), first.label)
        XCTAssertFalse(app.descendants(matching: .any)["episode.new"].exists, "a Neu badge in the cover flow (Thorsten, 2026-12-02: removed)")
        for gone in ["Neu für dich", "Bereiche", "Gerade aktiv"] {
            XCTAssertFalse(app.staticTexts[gone].exists, "the old hub's \(gone) is still there")
        }
        save(app, "one-light")
        app.terminate()

        app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1", "IPHONEBLOG_PLAYBACK_SEED": "\(newest)=372/1532"])
        first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120))
        XCTAssertTrue(first.label.contains("Weiter ab 6:12"), first.label)
        XCTAssertTrue(app.descendants(matching: .any)["episode.progress"].exists, "no progress bar on a started episode")
        app.terminate()

        // Watched to 95 %: "Gesehen", as the Videos list says.
        app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1", "IPHONEBLOG_PLAYBACK_SEED": "\(newest)=1500/1532"])
        first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120))
        XCTAssertTrue(first.label.contains("Gesehen"), "a watched episode does not say Gesehen: \(first.label)")
    }

    /// No Weiterschauen on the iPhone's hub (#503, Thorsten 2026-12-20: "Das muss weg"), not even
    /// with a started episode: its place shows in the cover flow. The iPad's Mediathek keeps it.
    func testHubHasNoWeiterschauenWithAStartedEpisode() throws {
        let app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1", "IPHONEBLOG_PLAYBACK_SEED": "\(newest)=372/1532"])
        let first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120), "no episodes in the cover flow")
        XCTAssertTrue(first.label.contains("Weiter ab 6:12"), first.label)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "one.room.")).firstMatch.waitForExistence(timeout: 30))
        save(app, "one-started-no-weiterschauen")
        app.swipeUp()
        XCTAssertFalse(app.descendants(matching: .any)["one.continue"].exists, "a Weiterschauen shelf on the hub")
        XCTAssertFalse(app.buttons["one.continue.episode"].exists, "a Weiterschauen card on the hub")
        XCTAssertFalse(app.staticTexts["Weiterschauen"].exists, "a Weiterschauen heading on the hub")
    }

    /// Every #one screen in light and dark, for the PR: the start screen at rest and swiped, a
    /// room, a thread, the Threads list, Videos and the episode page. #one is teal like the rest
    /// of the app; its red is only the title "#one" and its tab (Thorsten, 2026-12-04: "zu viel
    /// rot"; until then the rule was the other way round, red and never teal), and since #306 and
    /// #302 (2026-12-09) the hub's tiles with their counts, the one tab's badge and the Videos
    /// rows' top lines. So outside those, the navigation bar, the tab bar, posters and pictures,
    /// no screen may show a red pixel.
    func testOneScreensInLightAndDarkWithoutRed() throws {
        // The room's end holds what earlier tests on the shard sent; a GIF with a cyan bar slipped
        // past the picture mask (2026-12-02, shard 2 after GIFPickerUITests). Text fills the
        // screen first, and a thread with a reply last, so the room and thread shots show the
        // app's colours and the thread summary is still there to tap. Sent as the app's own user, so
        // only the one line below is unread.
        let other = try TestServer.signIn(1)
        addTeardownBlock { other.signOut() }
        let allgemein = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        for line in 1...6 { try other.send("Text ohne Bild \(line)", in: allgemein) }
        let root = try other.send("Faden ohne Bild", in: allgemein)
        try other.send("Antwort ohne Bild", in: allgemein, thread: root)
        // The app's own switch: XCUIDevice.appearance left the simulator light (2026-11-20).
        // An unread message in #Allgemein each round, so its tile carries a count (the one tab no
        // badge since ios#413).
        let member = try TestServer.signIn(2)
        addTeardownBlock { member.signOut() }
        for name in ["light", "dark"] {
            try member.send("Ungelesen \(name) \(Int(Date().timeIntervalSince1970))", in: allgemein)
            let app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1", "IPHONEBLOG_PLAYBACK_SEED": "\(newest)=372/1532",
                                  "IPHONEBLOG_APPEARANCE": name, "IPHONEBLOG_EXPOSE_BADGES": "1"])
            let flow = app.descendants(matching: .any)["one.coverflow"]
            XCTAssertTrue(flow.waitForExistence(timeout: 120), "no cover flow")
            // The seeded episode with its progress bar, in the cover flow (no Weiterschauen since #503).
            XCTAssertTrue(app.descendants(matching: .any)["episode.progress"].waitForExistence(timeout: 30), "no progress bar (\(name))")
            sleep(2)
            check(app, "one-\(name)-top")
            // The one tab has no badge (ios#413): the room's tile carries its mark. A tile
            // with a mention says "N Erwähnung(en)" in place of "neu" (ios#551, C52),
            // and the test server's seed mentions the tester in Allgemein (homeserver.sh): the
            // mention is still there when this test runs first or alone, and gone once an earlier
            // test has opened the room. So either label.
            let tile = app.buttons.matching(NSPredicate(format: "identifier == 'one.room.Allgemein' AND label MATCHES '#Allgemein, (neu|[1-9][0-9]* (Erwähnung|Erwähnungen))'")).firstMatch
            XCTAssertTrue(reveal(tile, in: app, timeout: 60), "the Allgemein tile shows no new messages (\(name))")
            sleep(2)
            check(app, "one-\(name)")
            // The one tab's icon red, its badge red too (#306, 2026-12-09: no teal on the #one tab).
            let pixels = tabPixels(app, "one")
            XCTAssertGreaterThan(pixels.red, 20, "the selected one tab is not red (\(name))")
            XCTAssertLessThan(pixels.teal, 20, "the one tab's badge is teal (\(name))")
            for _ in 0..<3 where !flow.isHittable { app.swipeDown() }
            flow.swipeLeft(velocity: .slow)
            sleep(1)
            check(app, "one-\(name)-swiped")

            // The marks for something new are red in a room and in Threads too (ios#551), and other
            // tests leave threads with news: all read first, so only the app's own colours are left.
            let room = app.buttons["one.room.Allgemein"]
            XCTAssertTrue(reveal(room, in: app, timeout: 30))
            room.press(forDuration: 1.2)
            let all = app.buttons["Alles gelesen"].firstMatch
            XCTAssertTrue(all.waitForExistence(timeout: 10), "no Alles gelesen in the tile's menu (\(name))")
            all.tap()
            XCTAssertTrue(waitUntil(timeout: 30) { room.exists && room.label == "#Allgemein" }, "Alles gelesen left a mark: \(room.label)")
            room.tap()
            XCTAssertTrue(app.textViews["Nachricht an #Allgemein"].waitForExistence(timeout: 60), "no room")
            sleep(2)
            check(app, "one-\(name)-room")
            // The thread with a reply this test sent last: its summary is in the room (ios#405: the
            // thread's check no longer skips itself when it is missing).
            let summary = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Antwort'")).firstMatch
            XCTAssertTrue(summary.waitForExistence(timeout: 30), "no thread summary in the room (\(name))")
            summary.tap()
            XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 20), "the thread did not open (\(name))")
            sleep(2)
            check(app, "one-\(name)-thread")
            app.tapBack()
            // A room has no navigation bar (2026-12-07): back to the hub by the "one" tab.
            app.tabBars.buttons["one"].tap()

            // The tester's thread above puts the Threads tile on the hub.
            let threads = app.buttons["one.threads"]
            XCTAssertTrue(threads.waitForExistence(timeout: 30), "no Threads tile on the hub (\(name))")
            threads.tap()
            XCTAssertTrue(app.navigationBars["Threads"].waitForExistence(timeout: 10), "the Threads tile opened no list (\(name))")
            // A room's "Alles gelesen" reads the #one rooms; an article's discussion with a mention
            // from an earlier test kept its red "1 neu" (2026-12-25). This list's button reads it too.
            let allThreads = app.buttons["Alles gelesen"].firstMatch
            if allThreads.waitForExistence(timeout: 5), allThreads.isEnabled { allThreads.tap() }
            sleep(2)
            check(app, "one-\(name)-threads")
            app.tapBack()

            app.buttons["one.videos.all"].tap()
            XCTAssertTrue(app.buttons.matching(identifier: "videos.row").firstMatch.waitForExistence(timeout: 10))
            check(app, "one-\(name)-videos")
            app.buttons.matching(identifier: "videos.row").firstMatch.tap()
            XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10))
            check(app, "one-\(name)-episode")
            // The video page covers the tab bar: down to the list first.
            app.swipeDownTheVideo()
            // Outside #one the selected tab is teal again.
            app.tabBars.buttons["Blog"].tap()
            sleep(1)
            XCTAssertTrue(tabColour(app, "Blog") == .teal, "the selected Blog tab is not teal (\(name))")
            app.terminate()
        }
    }

    /// A room tile's menu marks the room "ungelesen" (#415): a dot on the tile, "neu"
    /// for VoiceOver (C40, C52). Opening the room takes the mark away again.
    func testRoomTileMarksUnreadAndOpeningClearsIt() throws {
        // A room of its own, with nothing new in it: a tile with news offers no mark, and opening
        // Allgemein does not take its mark away while threads of other tests have news (C12).
        let me = try TestServer.signIn(1)
        addTeardownBlock { me.signOut() }
        let stamp = Int(Date().timeIntervalSince1970), name = "Merken \(stamp)"
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let id = try me.createRoom(name)
        try me.addChild(id, toSpace: space, order: "c\(stamp)")
        addTeardownBlock { try? me.removeChild(id, fromSpace: space) }
        try me.send("Hallo", in: id)
        let app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1"])
        let tile = app.buttons["one.room.\(name)"]
        XCTAssertTrue(reveal(tile, in: app, timeout: 120), "no tile for the room")
        let marked = NSPredicate(format: "label == %@", "#\(name), neu")
        expectation(for: NSPredicate(format: "label == %@", "#\(name)"), evaluatedWith: tile)
        waitForExpectations(timeout: 30)

        tile.press(forDuration: 1.2)
        let mark = app.buttons["Als ungelesen markieren"]
        XCTAssertTrue(mark.waitForExistence(timeout: 10), "the tile's menu has no Als ungelesen markieren")
        mark.tap()
        expectation(for: marked, evaluatedWith: tile)
        waitForExpectations(timeout: 30)
        save(app, "one-room-marked")

        tile.tap()
        XCTAssertTrue(app.textViews["Nachricht an #\(name)"].waitForExistence(timeout: 60), "no room")
        sleep(2)
        app.tabBars.buttons["one"].tap()
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "label == %@", "#\(name)"), evaluatedWith: tile)
        waitForExpectations(timeout: 30)
    }

    private enum Hue { case red, teal, neither }

    /// The colour of a tab item's coloured pixels: the selected item carries the tint.
    private func tabColour(_ app: XCUIApplication, _ label: String) -> Hue {
        let (red, teal) = tabPixels(app, label)
        if red > 20 && red > teal * 3 { return .red }
        if teal > 20 && teal > red * 3 { return .teal }
        return .neither
    }

    /// A tab item's clearly red and clearly teal pixels: its symbol, label and badge.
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

    /// Saves the screen and counts teal above the tab bar: hue 165–195°, clearly coloured.
    /// Pictures in messages are left out: their colours are the sender's, not the app's, and
    /// the room holds what earlier tests sent (a GIF with a cyan frame; 2026-11-25, shard 4).
    /// The room tiles sit under the cover flow, Weiterschauen (#398) and the push notice: below
    /// the screen, and out of the tree until scrolled to.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.waitForExistence(timeout: 5) { return true }
            app.swipeUp()
        }
        return element.exists
    }

    private func check(_ app: XCUIApplication, _ name: String) {
        // Pictures carry LoadableImage's test marker; a video's poster hides it under its
        // label "Video" (Element X's VideoRoomTimelineView), a sticker is "Sticker, …".
        func pictureFrames() -> [CGRect] {
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'timeline-image.' OR label IN {'Bild', 'Video'} OR label BEGINSWITH 'Sticker, '"))
                .allElementsBoundByIndex.map(\.frame)
        }
        // The timeline may still move a little: only a shot with the pictures in the same place
        // before and after it counts, or a strip of a picture shows beside its mask (41 x 26 pt of
        // red above one, 2026-12-25). After 20 s the last shot counts, moving or not.
        let deadline = Date().addingTimeInterval(20)
        var before = pictureFrames(), shot = app.screenshot(), frames = pictureFrames()
        while frames != before, Date() < deadline {
            before = frames
            shot = app.screenshot()
            frames = pictureFrames()
        }
        save(app, name)
        // 4 pt wider: a picture scrolled under the room bar left its last two pixel rows (2026-11-26).
        var pictures = frames.map { $0.insetBy(dx: -4, dy: -4) }
        // A picture that reaches under the room's glass bar goes on behind it, past its frame
        // (which ends at the bar), and the glass spreads its colours sideways: a test picture's red
        // stripe showed between the back button and the pill (62, 94 pt; 45, 78 pt) whenever
        // earlier messages left a picture at the top of the room (2026-12-21). So the bar's band
        // over such a picture, 16 pt to each side, is masked; the rest of the bar is still checked.
        let bar = app.descendants(matching: .any)["one.roomBar"]
        if bar.exists {
            let band = bar.frame
            pictures += pictures.filter { $0.minY < band.maxY && $0.maxY > band.minY }
                .map { CGRect(x: $0.minX - 16, y: 0, width: $0.width + 32, height: band.maxY) }
        }
        // Not the app's colours: the red title "#one", a navigation bar, the cover flow's
        // posters (their turned neighbours reach 30 pt past it), the episode's poster, and each
        // video row's picture (132 pt from the row's leading edge, with its margin).
        pictures += app.navigationBars.allElementsBoundByIndex.map { $0.frame.insetBy(dx: 0, dy: -8) }
        pictures += app.descendants(matching: .any).matching(identifier: "tab.title.one").allElementsBoundByIndex
            .map { $0.frame.insetBy(dx: -4, dy: -8) }
        pictures += app.descendants(matching: .any).matching(identifier: "one.coverflow").allElementsBoundByIndex
            .map { $0.frame.insetBy(dx: -4, dy: -34) }
        pictures += app.descendants(matching: .any).matching(identifier: "episode.play").allElementsBoundByIndex.map(\.frame)
        // Weiterschauen's posters (#398), each with its progress bar along the foot: the bar is
        // the iPhoneBlog red by decision (Thorsten, 2026-12-06), as on every poster.
        pictures += app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.continue.episode'")).allElementsBoundByIndex
            .map { CGRect(x: $0.frame.minX - 4, y: $0.frame.minY - 4, width: $0.frame.width + 8, height: $0.frame.width * 9 / 16 + 8) }
        // The video page plays as it opens (2026-12-09): its 16:9 picture above the title.
        let episodeTitle = app.staticTexts["episode.title"]
        if episodeTitle.exists {
            let width = app.windows.firstMatch.frame.width
            pictures.append(CGRect(x: 0, y: 0, width: width, height: episodeTitle.frame.minY - 4))
        }
        // The hub tiles' icons are in the #one red (Thorsten, 2026-12-06, design round): the
        // icon's corner of each tile, 48 pt from its leading edge, the top of a room tile.
        pictures += app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'one.room.' OR identifier IN {'one.videos.all', 'one.threads'}"))
            .allElementsBoundByIndex.map { CGRect(x: $0.frame.minX, y: $0.frame.minY, width: 52, height: min($0.frame.height, 52)) }
        // "Als Nächstes" on the video page: the same rows, on the first screen since the page has
        // no navigation bar (2026-12-09).
        pictures += app.buttons.matching(NSPredicate(format: "identifier IN {'videos.row', 'episode.upnext'}")).allElementsBoundByIndex
            .map { CGRect(x: $0.frame.minX, y: $0.frame.minY - 4, width: 170, height: $0.frame.height + 8) }
        // Red by #306 and #302 (2026-12-09): the hub tiles' counts, "Nochmal versuchen", the
        // push card's "Später", and the Videos rows' top lines, whole rows wide.
        // (The card is one container: its frame covers "Später".)
        pictures += app.descendants(matching: .any).matching(identifier: "pushPrimer").allElementsBoundByIndex.map { $0.frame.insetBy(dx: -4, dy: -4) }
        pictures += app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'one.room.' OR identifier IN {'one.videos.all', 'one.threads'}"))
            .allElementsBoundByIndex.map(\.frame)
        pictures += app.descendants(matching: .any).matching(identifier: "one.videos.notice").allElementsBoundByIndex.map(\.frame)
        // "episode.upnext.list" too: the list's identifier covers its rows' (UpNextList).
        pictures += app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'videos.row', 'episode.upnext', 'episode.upnext.list'}"))
            .allElementsBoundByIndex.map { $0.frame.insetBy(dx: 0, dy: -4) }
        guard let image = shot.image.cgImage else { return }
        let width = image.width, height = image.height
        let scale = CGFloat(width) / app.frame.width
        let masked = pictures.map { CGRect(x: $0.minX * scale, y: $0.minY * scale, width: $0.width * scale, height: $0.height * scale) }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // The tab bar floats over the bottom eighth; its "one" is the app's, not #one's.
        let bottom = height * 7 / 8
        var red = 0
        // Where the red sits, in points, for the failure message.
        var box = CGRect.null
        for y in stride(from: 0, to: bottom, by: 2) {
            for x in stride(from: 0, to: width, by: 2) {
                if masked.contains(where: { $0.contains(CGPoint(x: x, y: y)) }) { continue }
                let i = (y * width + x) * 4
                let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
                let maxC = max(r, g, b), minC = min(r, g, b), delta = maxC - minC
                guard maxC > 0.25, delta / maxC > 0.35 else { continue }
                var hue: Double
                if maxC == r { hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
                else if maxC == g { hue = 60 * ((b - r) / delta + 2) }
                else { hue = 60 * ((r - g) / delta + 4) }
                if hue < 0 { hue += 360 }
                if hue <= 12 || hue >= 345 {
                    red += 1
                    box = box.union(CGRect(x: CGFloat(x) / scale, y: CGFloat(y) / scale, width: 1, height: 1))
                }
            }
        }
        XCTAssertLessThan(red, 40, "\(name): \(red) red pixels inside #one, within \(box.integral) pt; masked: \(pictures.map(\.integral))")
    }

    /// A room tile marks a new message and opens Chat on that room; the Threads tile
    /// opens the Threads list. The tiles show no message line (Thorsten, 2026-12-02).
    func testRoomsAndThreadsRows() throws {
        let other = try TestServer.signIn(2)
        addTeardownBlock { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let text = "Raumliste \(Int(Date().timeIntervalSince1970))"
        try other.send(text, in: room)

        let app = try launch([:])
        let row = app.buttons["one.room.Allgemein"]
        XCTAssertTrue(reveal(row, in: app, timeout: 120), "no Allgemein tile")
        let deadline = Date().addingTimeInterval(30)
        while row.label == "#Allgemein", Date() < deadline { sleep(1) }
        XCTAssertTrue(row.label.contains("neu") || row.label.contains("Erwähnung"), "the tile does not mark the new message: \(row.label)")
        row.tap()
        XCTAssertTrue(app.textViews["Nachricht an #Allgemein"].waitForExistence(timeout: 60), "the row does not open Allgemein")
        app.tabBars.buttons["one"].tap() // a room has no navigation bar (2026-12-07)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "back does not return to #one")

        // The Threads tile, which the shard's thread tests put on the hub. Its check skipped itself
        // when the tile was missing, and looked for the list's filter, which design A2 removed
        // (ios#405): now the list's title.
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 30), "no Threads tile on the hub")
        threads.tap()
        XCTAssertTrue(app.navigationBars["Threads"].waitForExistence(timeout: 10), "the Threads tile does not open the list")
    }

    func testVideosListsEveryEpisodeWithItsState() throws {
        let app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1", "IPHONEBLOG_PLAYBACK_SEED": "\(newest)=372/1532;gw-213-kurzbefehle=1000/1000"])
        let all = app.buttons["one.videos.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 120))
        all.tap()
        // No subtitle under the title (2026-12-06); the list opens on Video and says so (2026-12-08).
        XCTAssertTrue(app.staticTexts["videos.title"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["videos.title"].label, "#one")
        XCTAssertFalse(app.staticTexts["videos.subtitle"].exists, "a subtitle under the title")
        let rows = app.buttons.matching(identifier: "videos.row")
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 10), "fewer than three rows")
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Folge 527") && rows.element(boundBy: 0).label.contains("Weiter ab 6:12"),
                      rows.element(boundBy: 0).label)
        XCTAssertTrue(rows.element(boundBy: 1).label.contains("Gesehen"), rows.element(boundBy: 1).label)
        XCTAssertTrue(rows.element(boundBy: 2).label.contains("Folge 525"), rows.element(boundBy: 2).label)
        save(app, "videos")
        rows.element(boundBy: 2).tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["episode.title"].label, "Live vom Apple-Event")
    }

    /// An episode whose poster is not 16:9 opens at the screen's width (Thorsten, 2026-11-30:
    /// Folge 525 from the cover flow was wider than the screen, title and controls cut off).
    func testEpisodeWithTallPosterFitsTheScreen() throws {
        let app = try launch(["IPHONEBLOG_EPISODES_TALL_POSTER": "1"])
        let first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120))
        first.tap()
        let title = app.staticTexts["episode.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no episode page")
        let screen = app.windows.firstMatch.frame
        let play = app.buttons["episode.play"]
        // The poster loads after the page: give it time to widen the page, as it did.
        _ = play.waitForExistence(timeout: 5)
        sleep(2)
        // ±10 s and speed are the system player's own now (2026-12-06), not buttons of the page.
        // The page plays as it opens: the poster may be gone already.
        for (name, element) in [("title", title)] + (play.exists ? [("poster", play)] : []) {
            XCTAssertGreaterThanOrEqual(element.frame.minX, screen.minX - 1, "\(name) starts left of the screen")
            XCTAssertLessThanOrEqual(element.frame.maxX, screen.maxX + 1, "\(name) ends right of the screen")
        }
        save(app, "episode-tall-poster")
    }

    /// The video page's comments open in a sheet right under the video, which plays on above it
    /// (2026-12-09). Its top edge covered the video's bottom edge with the controls (ios#454):
    /// the sheet's height was worked out from the screen, not from where the video is.
    func testCommentsSheetLeavesTheVideoClear() throws {
        let app = try launch(["IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1"])
        let first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120))
        first.tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10), "no episode page")
        app.checkCommentsSheetClearsTheVideo(shot: "episode-comments-sheet")
        app.swipeDownTheVideo()
    }

    /// Alle Videos und Folgen has a segmented control on top, Video or Audio, one always chosen
    /// and Video at the start (no "Alle", 2026-12-08).
    func testTheListFiltersVideosAndPodcasts() throws {
        let app = try launch(["IPHONEBLOG_EPISODES_PODCAST": "1"])
        let all = app.buttons["one.videos.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 120))
        all.tap()
        let rows = app.buttons.matching(identifier: "videos.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        let filter = app.segmentedControls["videos.filter"]
        XCTAssertTrue(filter.exists, "no filter on top")
        // hub#87: "Video" and "Wochenrückblick", the page called "#one" either way; hub#153: "Gespeichert".
        XCTAssertEqual(filter.buttons.allElementsBoundByIndex.map(\.label), ["Video", "Wochenrückblick", "Gespeichert"])
        XCTAssertTrue(filter.buttons["Video"].isSelected, "Video is not the start")
        XCTAssertEqual(app.staticTexts["videos.title"].label, "#one")
        XCTAssertFalse(rows.allElementsBoundByIndex.contains { $0.label.contains("Podcast") }, "a podcast under Video")
        filter.buttons["Wochenrückblick"].tap()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(rows.allElementsBoundByIndex.allSatisfy { $0.label.contains("Podcast") }, "a video under Wochenrückblick")
        XCTAssertEqual(app.staticTexts["videos.title"].label, "#one", "the title changed with the filter")
        save(app, "videos-podcast")
        filter.buttons["Video"].tap()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(rows.allElementsBoundByIndex.contains { $0.label.contains("Podcast") }, "a podcast under Video")
    }

    /// "Gespeichert" (hub#153): empty with one line; a long press on a row and the player's bookmark
    /// save, last saved first; the account keeps it, another device's save shows, one that no longer
    /// exists is left out and stays stored, and the bookmark removes again. Light and dark, iPhone and
    /// iPad (there from the Mediathek).
    func testAVideoSavedForLater() throws {
        let type = "de.iphoneblog.saved_videos"
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        try me.setAccountData(type, ["version": 1, "videos": [String: Any]()])
        XCUIDevice.shared.orientation = .portrait
        let app = try launchVideos("light")
        let rows = app.buttons.matching(identifier: "videos.row")
        let filter = app.segmentedControls["videos.filter"]
        filter.buttons["Gespeichert"].tap()
        XCTAssertTrue(app.staticTexts["videos.empty"].waitForExistence(timeout: 5), "no empty state")
        XCTAssertEqual(app.staticTexts["videos.empty"].label, "Speichere Videos mit dem Lesezeichen.")
        save(app, "saved-empty")

        // A long press on Folge 525.
        filter.buttons["Video"].tap()
        let row = rows.matching(NSPredicate(format: "label CONTAINS 'Folge 525'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1.2)
        let keep = app.buttons["Für später speichern"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5), "no save in the row's menu")
        save(app, "saved-menu")
        keep.tap()
        XCTAssertTrue(waitForLabel(row, "Gespeichert"), "the row does not say it is saved: \(row.label)")

        // The bookmark in the podcast's player.
        filter.buttons["Wochenrückblick"].tap()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        rows.firstMatch.tap()
        let bookmark = app.buttons["episode.save"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 10), "no bookmark in the player")
        XCTAssertEqual(bookmark.label, "Für später speichern")
        XCTAssertGreaterThanOrEqual(min(bookmark.frame.width, bookmark.frame.height), 44)
        bookmark.tap()
        XCTAssertTrue(waitForLabel(bookmark, "Aus Gespeichert entfernen"), bookmark.label)
        save(app, "saved-podcast-player")
        app.buttons["episode.close"].tap()

        // Last saved first, and on the server.
        filter.buttons["Gespeichert"].tap()
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10), "not both saved ones")
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Podcast") && rows.element(boundBy: 1).label.contains("Folge 525"),
                      "\(rows.allElementsBoundByIndex.map(\.label))")
        var videos = try XCTUnwrap(stored(me, type) { $0.count == 2 }, "the account does not have both")
        XCTAssertEqual(videos["90876"]?["published"] as? String, "2026-11-03T18:30:00Z")

        // Another device saves Folge 527 and a post that no longer exists.
        let now = Int(Date().timeIntervalSince1970 * 1000)
        videos["91234"] = ["saved": true, "ts": now + 1000, "published": "2026-11-17T06:00:00Z"]
        videos["12345"] = ["saved": true, "ts": now + 2000, "published": "2026-11-01T06:00:00Z"]
        try me.setAccountData(type, ["version": 1, "videos": videos])
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 30), "the other device's save does not show")
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Folge 527"), rows.element(boundBy: 0).label)
        XCTAssertEqual(rows.count, 3)
        save(app, "saved-list")

        // Removed with the video player's bookmark.
        rows.element(boundBy: 0).tap()
        XCTAssertTrue(waitForLabel(bookmark, "Aus Gespeichert entfernen"), "the video's page does not say it is saved")
        save(app, "saved-video-player")
        bookmark.tap()
        XCTAssertTrue(waitForLabel(bookmark, "Für später speichern"), bookmark.label)
        app.swipeDownTheVideo()
        let gone = rows.matching(NSPredicate(format: "label CONTAINS 'Folge 527'")).firstMatch
        XCTAssertTrue(gone.waitForNonExistence(timeout: 10), "the removed one is still listed")
        videos = try XCTUnwrap(stored(me, type) { $0["91234"]?["saved"] as? Bool == false }, "the account does not know of the removal")
        XCTAssertEqual(videos["12345"]?["saved"] as? Bool, true, "the entry without an episode was dropped")
        app.terminate()

        // Kept over a new start, in dark.
        let dark = try launchVideos("dark")
        dark.segmentedControls["videos.filter"].buttons["Gespeichert"].tap()
        let kept = dark.buttons.matching(identifier: "videos.row")
        XCTAssertTrue(kept.element(boundBy: 1).waitForExistence(timeout: 20), "the list is gone after a new start")
        save(dark, "saved-list-dark")
        kept.element(boundBy: 1).tap()
        XCTAssertTrue(waitForLabel(dark.buttons["episode.save"], "Aus Gespeichert entfernen"), "the video's page does not say it is saved")
        save(dark, "saved-video-player-dark")
    }

    /// The app on Videos, from the hub or, on the iPad, from the Mediathek's shelf.
    private func launchVideos(_ appearance: String) throws -> XCUIApplication {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let app = try launch(["IPHONEBLOG_EPISODES_PODCAST": "1", "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1", "IPHONEBLOG_PLAYBACK_RESET": "1",
                              "IPHONEBLOG_START_TAB": pad ? "mediathek" : "chat", "IPHONEBLOG_APPEARANCE": appearance],
                             arguments: TestApp.german + ["-pushPrimerShown", "YES"])
        let all = app.buttons[pad ? "mediathek.videos.all" : "one.videos.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 120))
        // The Mediathek still moves while its shelves load: a tap on the button's old place opened
        // the video that had moved there (iPad, 2026-12-22).
        var frame = CGRect.null
        for _ in 0..<20 where frame != all.frame { frame = all.frame; sleep(1) }
        all.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "videos.row").firstMatch.waitForExistence(timeout: 20), "no list")
        return app
    }

    private func waitForLabel(_ element: XCUIElement, _ text: String) -> Bool {
        let holds = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        return XCTWaiter.wait(for: [holds], timeout: 10) == .completed
    }

    /// The account's saved videos once they are as asked for, or nil after 20 seconds.
    private func stored(_ user: TestServer, _ type: String, _ done: ([String: [String: Any]]) -> Bool) throws -> [String: [String: Any]]? {
        for _ in 0..<20 {
            if let videos = try user.accountData(type)?["videos"] as? [String: [String: Any]], done(videos) { return videos }
            sleep(1)
        }
        return nil
    }

    /// "Sortieren" offers "Beliebteste zuerst" (Thorsten, 2026-12-06: "nach Popularität"): the
    /// fixture's most played, Folge 525, comes first, and "Neueste zuerst" puts 527 back on top.
    func testTheListSortsByPopularity() throws {
        let app = try launch([:])
        let all = app.buttons["one.videos.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 120))
        all.tap()
        let rows = app.buttons.matching(identifier: "videos.row")
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 10), "fewer than three rows")
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Folge 527"), rows.element(boundBy: 0).label)
        let sort = app.buttons["videos.sort"]
        XCTAssertTrue(sort.exists, "no Sortieren menu")
        sort.tap()
        let popular = app.buttons["Beliebteste zuerst"]
        XCTAssertTrue(popular.waitForExistence(timeout: 5), "no Beliebteste zuerst in the menu")
        XCTAssertTrue(app.buttons["Neueste zuerst"].exists && app.buttons["Älteste zuerst"].exists, "the date orders are gone")
        popular.tap()
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 10), "the list by plays lost rows")
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Folge 525"), "not most played first: \(rows.element(boundBy: 0).label)")
        XCTAssertTrue(rows.element(boundBy: 1).label.contains("Folge 527"), rows.element(boundBy: 1).label)
        XCTAssertFalse(app.staticTexts["videos.empty"].exists, "an empty state by plays")
        save(app, "videos-popular")
        sort.tap()
        app.buttons["Neueste zuerst"].tap()
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Folge 527"), rows.element(boundBy: 0).label)
    }

    /// A "Kalenderwochen" podcast in the cover flow (Thorsten, 2026-12-04: "Yes" to audio): its
    /// card says "Podcast" (to VoiceOver), its page its week, and while it plays its poster stands
    /// in the player.
    func testAPodcastCardPlaysWithItsPoster() throws {
        let app = try launch(["IPHONEBLOG_EPISODES_PODCAST": "1", "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1"])
        let first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120))
        XCTAssertTrue(first.label.contains("Podcast · KW 49") && first.label.contains("von Vision Pro bis Weihnachtsbaum"), "the front card: \(first.label)")
        save(app, "podcast-card")
        first.tap()
        let title = app.staticTexts["episode.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no episode page")
        XCTAssertEqual(title.label, "von Vision Pro bis Weihnachtsbaum")
        // The podcast page (AudioEpisodePage, 2026-12-06) names its week in small capitals over
        // the title: "KW 49", without "Podcast" since #265.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "KW 49")).firstMatch.exists,
                      "the page does not say KW 49")
        // Its cover stands on the page itself; the play button turns to pause while it plays.
        let play = app.buttons["episode.play"]
        // The page plays as it opens (docs/players.md): no tap.
        XCTAssertTrue(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "label == 'Pause'"), evaluatedWith: play)], timeout: 15) == .completed,
                      "the podcast does not play: \(play.label)")
        save(app, "podcast-playing")
    }

    /// The page: title, notes, the poster with play; playing shows the drawn captions; leaving
    /// and coming back after a relaunch reads "Weiter ab".
    func testEpisodePagePlaysWithCaptionsAndKeepsProgress() throws {
        // The long sample (3:20): on a slow CI Mac the 40 s one ended before the test paused it, so
        // the row read "Gesehen" and the player offered the next episode (#505).
        // The controls stay once shown (BrandVideoPlayer.scheduleHide). They hide after 3 s else, and
        // on CI 3.7 to 3.9 s passed between the tap that brings them back and the tap on CC, which
        // then only brought them back again: "no caption over the picture" (2026-12-23, #505).
        var app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1", "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "long",
                              "IPHONEBLOG_KEEP_VIDEO_CONTROLS": "1"])
        let first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120))
        first.tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10), "no episode page")
        XCTAssertEqual(app.staticTexts["episode.title"].label, "Fokus-Modi, die wirklich helfen")
        save(app, "episode-poster")
        // The notes sit in the description box; "…mehr" opens them whole in a sheet (2026-12-09).
        let box = app.buttons["episode.description"]
        XCTAssertTrue(box.exists, "no description box")
        box.tap()
        let notes = app.staticTexts["episode.notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 5), "the description sheet did not open")
        XCTAssertTrue(notes.label.contains("Fokus-Modi") && notes.label.contains("• Schlafen"), "notes: \(notes.label)")
        XCTAssertFalse(notes.label.contains("<p>"), "HTML tags in the notes")
        save(app, "episode-notes-sheet")
        app.buttons["Schließen"].firstMatch.tap()
        XCTAssertTrue(notes.waitForNonExistence(timeout: 5), "the sheet stayed")

        // The page plays as it opens (2026-12-09): no play button to tap. The picture is the
        // 16:9 box above the title.
        let width = app.windows.firstMatch.frame.width
        let titleTop = app.staticTexts["episode.title"].frame.minY
        let picture = CGRect(x: 0, y: titleTop - 12 - width * 9 / 16, width: width, height: width * 9 / 16)
        let caption = app.staticTexts["player.caption"]
        // The player hides its controls 3 s into playback (BrandVideoPlayer.scheduleHide); a tap
        // on the picture brings them back, as a user does. Without it, CC was gone by the time
        // the 4 s check below ended, and the test failed whenever playback started quickly.
        // The tap goes to the picture's left edge, not its middle: play/pause sits in the middle,
        // and when the controls were still there (fading out as the check ran) a tap there paused
        // the video, which then stayed in the first cue (nightly full runs, 2026-12-07).
        // The small CC switch top right (2026-12-09).
        let cc = app.buttons["player.captions"]
        let pictureEdge = CGVector(dx: picture.minX + picture.width * 0.08, dy: picture.midY)
        func tapCC() {
            // A tap on the picture toggles the controls (BrandVideoPlayer.toggleControls), so it
            // goes only to a picture whose controls are hidden. While the CC switch exists the
            // tap goes to its place, hittable or not: a hittable check that failed during the
            // controls' fade sent the next tap to the picture, which hid them, and three such
            // rounds failed v1.0.0-rc12. If they hid between the check and the tap, that tap
            // lands on the picture and shows them; setCaptions checks and taps again.
            // Each round's outcome goes into the failure message (#505).
            var rounds: [String] = []
            for round in 1...4 {
                if cc.waitForExistence(timeout: 0.5) {
                    let frame = cc.frame
                    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
                    return
                }
                app.coordinate(withNormalizedOffset: .zero).withOffset(pictureEdge).tap()
                rounds.append("\(round): \(cc.waitForExistence(timeout: 2) ? "controls" : "no controls")")
            }
            // **What lay on the picture, in the failure message itself** (#505). On the CI Macs no
            // player control came back after these taps while every local run passed, and in the
            // nightly of 2026-12-20 neither `episode.play` nor any `player.*` button was in the
            // tree: the video had started and its controls were hidden. A 0.6 s press on the
            // picture brings them back as a tap does (checked locally, 2026-12-21), so a slow tap
            // under load is not the cause. The message names every element under the tap point
            // and every button; `scripts/build.sh` shows only error lines in the job log, so a
            // `print` there never reached it. The screenshot and the hierarchy stay attached.
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "no-cc-switch"
            shot.lifetime = .keepAlways
            add(shot)
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "no-cc-switch-hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            let point = app.coordinate(withNormalizedOffset: .zero).withOffset(pictureEdge).screenPoint
            let seen = elements(in: app, at: point)
            XCTFail("no CC switch after 4 rounds of taps on the picture: rounds=\(rounds) tap=\(point) picture=\(picture.integral) "
                    + "under the tap=\(seen.under) buttons=\(seen.buttons)")
        }
        // The controls hide 3 s after the last touch. When CC still existed as the check ran but
        // was gone when the tap arrived, the tap went to the picture and only toggled the
        // controls; the captions stayed (v1.0.0-rc7, mac-studio, both tries: "UT does not hide
        // the captions"). So each CC tap checks its result and taps again if it missed.
        func setCaptions(_ on: Bool, timeout: TimeInterval = 5) -> Bool {
            for _ in 0..<3 {
                tapCC()
                if (on ? caption.waitForExistence(timeout: timeout) : caption.waitForNonExistence(timeout: timeout)) { return true }
            }
            return false
        }
        // Captions are off until CC turns them on (Thorsten, 2026-12-06); while it plays, CC
        // sits in the player's controls.
        XCTAssertFalse(caption.waitForExistence(timeout: 4), "captions over the picture although off")
        XCTAssertTrue(setCaptions(true, timeout: 10), "no caption over the picture")
        // No ±10 s buttons beside play (Thorsten, 2026-12-07, #219): a double tap on either half
        // jumps 10 s, and VoiceOver's swipe on the bar does the same.
        XCTAssertFalse(app.buttons["player.back"].exists || app.buttons["player.forward"].exists, "±10 s buttons in the video player")
        // Any cue of the fixture (App/Resources/Fixtures/sample-captions.de.vtt: 0–4 s, 4–9 s,
        // 9 s to the end): after the 4 s check above and the tap that brings CC back, playback can be in
        // the third cue already (v1.0.0-rc3, both tries). The check is that the file's captions
        // show, not which one.
        let cues = ["Gewusst wie", "Fokus-Modi", "Untertitel aus der Datei"]
        XCTAssertTrue(cues.contains { caption.label.contains($0) }, "not a cue of the caption file: \(caption.label)")
        XCTAssertTrue(setCaptions(false), "UT does not hide the captions")
        XCTAssertTrue(setCaptions(true), "UT does not show the captions again")
        // "Weiter ab" needs 5 s played (PlaybackProgress.startSeconds). A fixed sleep was not
        // enough on a slow runner (v1.0.0-rc4, mbp-2: still in the first cue when the test went
        // back). The third cue starts at 9 s, so once it shows, playback is past 5 s.
        // Paused, the player always shows its controls; play/pause then reads "Abspielen".
        let playPause = app.buttons["player.playPause"]
        XCTAssertFalse(playPause.exists && playPause.label == "Abspielen", "the video stopped playing")
        let third = NSPredicate(format: "label CONTAINS %@", "Untertitel aus der Datei")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: third, object: caption)], timeout: 40), .completed,
                       "playback did not reach 9 s: \(caption.label)")
        save(app, "episode-playing")
        // Paused before it goes down, so the row's place is the one it stopped at. Paused, the
        // player keeps its controls; play/pause reads "Abspielen". The controls hide 3 s after a
        // tap: the button's label and place come from one snapshot, as it could go away between
        // two questions, and a tap that comes too late only brings the controls back (#505).
        for _ in 0..<5 {
            if !playPause.exists {
                app.coordinate(withNormalizedOffset: .zero).withOffset(pictureEdge).tap()
                _ = playPause.waitForExistence(timeout: 2)
            }
            guard playPause.exists, let button = try? playPause.snapshot() else { continue }
            if button.label == "Abspielen" { break }
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: button.frame.midX, dy: button.frame.midY)).tap()
            if playPause.wait(for: \.label, toEqual: "Abspielen", timeout: 2) { break }
        }
        XCTAssertTrue(playPause.exists && playPause.label == "Abspielen", "the video did not pause")
        app.swipeDownTheVideo()
        // On in the mini player under the hub, as YouTube does.
        XCTAssertTrue(app.descendants(matching: .any)["miniplayer"].waitForExistence(timeout: 10), "no mini player after the swipe down")
        app.buttons["miniplayer.close"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        // At 0:… or, on a slow Mac, past the first minute: what counts is that the place is kept.
        let place = try XCTUnwrap(first.label.firstMatch(of: /Weiter ab \d:\d\d/)?.output, "no place kept: \(first.label)")
        app.terminate()

        // A relaunch keeps where it stopped.
        app = try launch(["IPHONEBLOG_EPISODES_LOCAL_VIDEO": "long"])
        let again = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 120))
        XCTAssertTrue(again.label.contains(place), "progress lost after relaunch: \(again.label)")
        again.tap()
        // The page plays on from there at once.
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10), "no episode page after relaunch")
    }

    // MARK: - Helpers

    /// The room has no navigation bar since the pills (#225): a strip at the left edge goes back
    /// once the finger has moved 60 pt (BackSwipeEdge), not interactively. A short drag stays in
    /// the room; a full swipe reaches #one.
    func testBackSwipeLetGoStaysInChat() throws {
        let app = try launch([:])
        let tile = app.buttons["one.room.Allgemein"]
        XCTAssertTrue(tile.waitForExistence(timeout: 120), "no Allgemein row")
        sleep(1)
        save(app, "root-hub")
        // The Blog tab's root: its logo bar must look as it did (Brain, 2026-11-20).
        let blogTab = app.buttons["Blog"].firstMatch
        XCTAssertTrue(blogTab.exists, "no Blog tab")
        blogTab.tap()
        sleep(5) // the page draws; a screenshot for the eye, nothing to wait on
        save(app, "root-blog")
        app.tabBars.buttons["one"].firstMatch.tap()
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "back on #one, no Allgemein row")
        tile.tap()
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 60), "no room in Chat")
        sleep(1)
        save(app, "backswipe-rest")
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        // About 35 pt: past the drag's 12 pt start, short of BackSwipeEdge's 60 pt.
        edge.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        for index in 0..<4 { save(app, "backswipe-letgo-\(index)") }
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 5), "a short drag left Chat")
        sleep(1)
        edge.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)),
                   withVelocity: .default, thenHoldForDuration: 0.1)
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "a full back swipe does not return to #one")
        save(app, "backswipe-hub")
    }

    /// While the finger holds the back swipe halfway, the room keeps its whole page: its back button and
    /// pills still stand at the top, beside #one's title. #one's title once was in the navigation bar, which
    /// belongs to neither page: it came over the whole width, over the room, as the swipe began (hub#239).
    func testAHeldBackSwipeLeavesTheRoomItsTop() throws {
        // The iPad has the hub in a compact window only.
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let app = try launch(isPad ? ["IPHONEBLOG_FORCE_COMPACT_WIDTH": "1"] : [:])
        let tile = app.buttons["one.room.Allgemein"]
        XCTAssertTrue(tile.waitForExistence(timeout: 120), "no Allgemein row")
        XCTAssertTrue(app.descendants(matching: .any)["tab.title.one"].exists, "no title on #one")
        tile.tap()
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 60), "no room in Chat")
        let back = app.buttons["one.roomBar.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 10), "no back button over the room")
        sleep(2)
        // The button's upper part: a navigation bar covers that, and ends above the button's foot.
        let button = CGRect(origin: back.frame.origin, size: CGSize(width: back.frame.width, height: 30)), width = app.frame.width
        let rest = Self.drawn(XCUIScreen.main.screenshot(), in: button, width: width)
        XCTAssertGreaterThan(rest, 0.02, "the back button is not seen at rest: nothing to compare with")
        // The room's left edge follows the finger; pictures are taken while it holds.
        let held = pictures(during: {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)),
                       withVelocity: .slow, thenHoldForDuration: 3)
        })
        for (n, shot) in held.enumerated() { attach(shot, "held-swipe-\(n)") }
        // Only the pictures in the middle of the hold: the first ones still show the room at rest.
        let middle = held[(held.count / 2)..<max(held.count / 2, held.count * 4 / 5)]
        XCTAssertGreaterThan(middle.count, 1, "too few pictures while the finger held: \(held.count)")
        // Where the button stands then. The page starts a few points after the finger.
        let place = button.offsetBy(dx: width * 0.37, dy: 0).insetBy(dx: -20, dy: 0)
        let seen = middle.map { Self.drawn($0, in: place, width: width) }
        XCTAssertGreaterThan(seen.min() ?? 0, rest / 4, "the room's top is covered while the swipe is held: \(seen), at rest \(rest)")
    }

    /// Pictures of the screen, one after the other, while `action` keeps this thread.
    private func pictures(during action: () -> Void) -> [XCUIScreenshot] {
        let lock = NSLock(), done = DispatchSemaphore(value: 0)
        var shots: [XCUIScreenshot] = [], goesOn = true
        DispatchQueue.global().async {
            while lock.withLock({ goesOn }) {
                let shot = XCUIScreen.main.screenshot()
                lock.withLock { shots.append(shot) }
                usleep(250_000)
            }
            done.signal()
        }
        action()
        lock.withLock { goesOn = false }
        _ = done.wait(timeout: .now() + 10)
        return lock.withLock { shots }
    }

    /// The share of pixels in `area` (in points) that differ from the area's most frequent brightness.
    private static func drawn(_ shot: XCUIScreenshot, in area: CGRect, width points: CGFloat) -> Double {
        guard let whole = shot.image.cgImage else { return 0 }
        let scale = CGFloat(whole.width) / points
        guard let image = whole.cropping(to: CGRect(x: area.minX * scale, y: area.minY * scale,
                                                    width: area.width * scale, height: area.height * scale)) else { return 0 }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let counts = Dictionary(grouping: pixels, by: { $0 }).mapValues(\.count)
        guard let ground = counts.max(by: { $0.value < $1.value })?.key else { return 0 }
        return Double(pixels.filter { abs(Int($0) - Int(ground)) > 40 }.count) / Double(pixels.count)
    }

    private func attach(_ shot: XCUIScreenshot, _ name: String) {
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The episode route is missing (beta's WordPress answered 404 `rest_no_route`, #316): the
    /// Videos section says so in German with "Nochmal versuchen", never the server's English.
    func testMissingRouteShowsAGermanNotice() throws {
        let english = "No route was found matching the URL and request method."
        let app = try launch(["IPHONEBLOG_EPISODES_FIXTURE": "0", "IPHONEBLOG_EPISODES_FAIL": "404",
                              "IPHONEBLOG_EPISODES_FAIL_MESSAGE": english])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "one.room.")).firstMatch.waitForExistence(timeout: 120), "the hub did not open")
        let notice = app.descendants(matching: .any)["one.videos.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "no notice where the cover flow would be")
        XCTAssertTrue(app.staticTexts["#one ist gerade nicht erreichbar."].exists, "the German notice is missing")
        XCTAssertTrue(app.buttons["Nochmal versuchen"].exists, "no Nochmal versuchen")
        XCTAssertFalse(app.staticTexts[english].exists, "the server's text is on screen")
        XCTAssertFalse(app.buttons.matching(identifier: "one.episode").firstMatch.exists)
        save(app, "one-videos-unreachable")
    }

    /// No network (phlp, #bugs 2026-12-05): a banner above the tab bar says so, and the videos'
    /// notice names the network instead of "ließen sich nicht laden".
    func testNoNetworkIsSaidPlainly() throws {
        let app = try launch(["IPHONEBLOG_EPISODES_FIXTURE": "0", "IPHONEBLOG_EPISODES_FAIL": "offline",
                              "IPHONEBLOG_CONNECTION": "offline"])
        let banner = app.descendants(matching: .any)["connection.banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 120), "no connection banner")
        XCTAssertTrue(app.staticTexts["Keine Verbindung"].exists, "the banner does not say Keine Verbindung")
        let notice = app.descendants(matching: .any)["one.videos.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "no notice where the cover flow would be")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Keine Verbindung.")).firstMatch.exists,
                      "the videos' notice does not name the network")
        save(app, "one-offline")
    }

    /// A weak connection: the banner offers "Nochmal".
    func testAWeakConnectionOffersNochmal() throws {
        let app = try launch(["IPHONEBLOG_CONNECTION": "weak"])
        let banner = app.descendants(matching: .any)["connection.banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 120), "no connection banner")
        XCTAssertTrue(app.staticTexts["Schwache Verbindung"].exists)
        XCTAssertTrue(app.buttons["connection.retry"].exists, "no Nochmal")
        save(app, "one-weak")
    }

    private func launch(_ extra: [String: String], arguments: [String] = TestApp.german) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], !server.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1",
            "IPHONEBLOG_EPISODES_FIXTURE": "1",
            // The click's sound in the simulator, for a local run that tests its engine
            // (TEST_RUNNER_IPHONEBLOG_CLICK_SOUND=1); off in CI.
            "IPHONEBLOG_CLICK_SOUND": env["IPHONEBLOG_CLICK_SOUND"] ?? "",
        ].merging(extra) { _, new in new }, arguments: arguments)
        return app
    }

    /// From one snapshot of the tree, so a page that changes meanwhile cannot fail the query
    /// (resolving buttons one by one did: "No matches found for Element at index 19"):
    /// every element whose frame holds `point`, outermost first, as "type id 'label' frame",
    /// which is what a tap there could have landed on; and every button's identifier, or its
    /// label when it has none (#505).
    private func elements(in app: XCUIApplication, at point: CGPoint) -> (under: [String], buttons: [String]) {
        guard let root = try? app.snapshot() else { return (["no snapshot"], []) }
        let names: [XCUIElement.ElementType: String] = [.application: "app", .window: "window", .other: "other",
                                                      .button: "button", .staticText: "text", .image: "image",
                                                      .scrollView: "scroll", .cell: "cell", .switch: "switch"]
        var under: [String] = [], buttons: [String] = []
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType == .button { buttons.append(node.identifier.isEmpty ? "'\(node.label.prefix(20))'" : node.identifier) }
            if node.frame.contains(point) {
                under.append("\(names[node.elementType] ?? "type\(node.elementType.rawValue)") "
                             + "\(node.identifier.isEmpty ? "-" : node.identifier) '\(node.label.prefix(30))' \(node.frame.integral)")
            }
            node.children.forEach(walk)
        }
        walk(root)
        return (Array(under.suffix(25)), Array(buttons.prefix(40)))
    }

    private func save(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
