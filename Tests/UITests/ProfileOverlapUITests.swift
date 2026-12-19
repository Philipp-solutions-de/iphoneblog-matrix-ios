import XCTest

/// On iPad the profile picture sits at the top right, level with the tab bar (MainView). Nothing
/// else on screen may lie under it: not the Mediathek list's "Sortieren", which sat right under
/// it (ios#487), not "Zum Ende springen", not a button of another page. iPad only, portrait and
/// landscape:
/// `DEVICE=<iPad udid> scripts/build.sh ui UI_ONLY=ProfileOverlapUITests`.
final class ProfileOverlapUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testSortierenClearsTheProfilePicture() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "the profile picture sits at the top right on iPad only")
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            let name = orientation == .portrait ? "portrait" : "landscape"
            // No start tab: the iPad opens on the Mediathek; its Videos shelf's "Alle" opens the list.
            let app = TestApp.launch(["IPHONEBLOG_EPISODES_FIXTURE": "1"],
                                     arguments: TestApp.german + ["-pushPrimerShown", "YES"])
            XCUIDevice.shared.orientation = orientation
            let all = app.buttons["mediathek.videos.all"]
            XCTAssertTrue(all.waitForExistence(timeout: 120), "no Alle on the Videos shelf (\(name))")
            all.tap()
            XCTAssertTrue(app.buttons.matching(identifier: "videos.row").firstMatch.waitForExistence(timeout: 20), "no list (\(name))")
            XCTAssertTrue(waitFor(10) { let f = app.windows.firstMatch.frame; return (f.width > f.height) == (orientation != .portrait) },
                          "the iPad did not turn (\(name))")
            let profile = app.buttons["profile.button"], sort = app.buttons["videos.sort"]
            XCTAssertTrue(profile.waitForExistence(timeout: 20), "no profile picture (\(name))")
            XCTAssertTrue(sort.waitForExistence(timeout: 10), "no Sortieren (\(name))")
            sleep(1)
            attach(app, "profile-corner-videos-\(name)")
            XCTAssertTrue(sort.isHittable, "Sortieren cannot be tapped (\(name))")
            XCTAssertFalse(profile.frame.intersects(sort.frame),
                           "the profile picture \(profile.frame) and Sortieren \(sort.frame) overlap (\(name))")
            assertNothingUnder(profile, in: app, "videos, \(name)")
            // It still sorts.
            sort.tap()
            XCTAssertTrue(app.buttons["Beliebteste zuerst"].waitForExistence(timeout: 5), "no Sortieren menu (\(name))")
            app.buttons["Neueste zuerst"].tap()
            SharedApp.drop()
        }
    }

    func testNothingElseLiesUnderTheProfilePicture() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "the profile picture sits at the top right on iPad only")
        let me = try TestServer.signIn(1), other = try TestServer.signIn(2)
        addTeardownBlock { me.signOut(); other.signOut() }
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            let name = orientation == .portrait ? "portrait" : "landscape"
            // A room of its own for each orientation, read to its 15th message elsewhere: it opens
            // there, as a rule with "Zum Ende springen".
            let room = try unreadRoom(name, me: me, other: other)
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
                                      "IPHONEBLOG_READ_START": "1"])
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open (\(name))")
            XCTAssertTrue(waitFor(10) { let f = app.windows.firstMatch.frame; return (f.width > f.height) == (orientation != .portrait) },
                          "the iPad did not turn (\(name))")
            let profile = app.buttons["profile.button"]
            XCTAssertTrue(profile.waitForExistence(timeout: 20), "no profile picture (\(name))")
            // "Zum Ende springen", when the room shows it, sits at the composer, clear of it.
            let jump = app.buttons["room.jumpToEnd"]
            if jump.waitForExistence(timeout: 10) {
                XCTAssertFalse(profile.frame.intersects(jump.frame),
                               "the profile picture \(profile.frame) and Zum Ende springen \(jump.frame) overlap (\(name))")
            }
            sleep(1)
            attach(app, "profile-corner-room-\(name)")
            assertNothingUnder(profile, in: app, "room, \(name)")

            // Every other page of the top tab bar (the search turns the bar into its field and
            // has no profile picture).
            for tab in ["Mediathek", "Blog", "Threads", "Für dich"] {
                let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", tab)).firstMatch
                guard button.waitForExistence(timeout: 5), button.isHittable else { continue }
                button.tap()
                sleep(3)
                attach(app, "profile-corner-\(tab)-\(name)")
                if profile.exists { assertNothingUnder(profile, in: app, "\(tab), \(name)") }
            }
            SharedApp.drop()
        }
    }

    private func unreadRoom(_ name: String, me: TestServer, other: TestServer) throws -> String {
        let stamp = Int(Date().timeIntervalSince1970)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try me.createRoom("Ecke \(name) \(stamp)")
        try me.addChild(room, toSpace: space, order: "z\(stamp)")
        try me.send("Hallo", in: room)
        try other.join(room)
        var ids: [String] = []
        for n in 1...40 { ids.append(try other.send("Ecke \(n) \(stamp)", in: room)) }
        try me.readReceipt(ids[14], in: room, thread: nil)
        return room
    }

    private func waitFor(_ seconds: Int, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(TimeInterval(seconds))
        while Date() < end {
            if condition() { return true }
            usleep(250_000)
        }
        return condition()
    }

    /// No other button on screen reaches under the profile picture.
    private func assertNothingUnder(_ profile: XCUIElement, in app: XCUIApplication, _ name: String) {
        guard let root = try? app.snapshot() else { return XCTFail("no snapshot (\(name))") }
        let frame = profile.frame
        var under: [String] = []
        func walk(_ element: XCUIElementSnapshot) {
            if element.elementType == .button, element.identifier != "profile.button",
               !element.frame.isEmpty, element.frame.intersects(frame) {
                under.append("\(element.identifier.isEmpty ? element.label : element.identifier) \(element.frame)")
            }
            element.children.forEach(walk)
        }
        walk(root)
        XCTAssertTrue(under.isEmpty, "under the profile picture \(frame) (\(name)): \(under.joined(separator: ", "))")
    }
}
