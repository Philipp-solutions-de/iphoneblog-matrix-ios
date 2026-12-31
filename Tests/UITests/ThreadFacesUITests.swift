import XCTest

/// Up to three faces on a thread's card in a channel (ios#608): newest replier first, each once, who
/// started the thread last,
/// no face and no gap for a person this account blocked, and VoiceOver says the names once. The
/// card is as tall before the pictures come as after, so the list does not move (ios#555,
/// ios#566). A channel of its own, so no other test's threads are in it.
final class ThreadFacesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var wide: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func card(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'thread-row' AND label CONTAINS %@", text)).firstMatch
    }

    /// Each card's label and height, from one look at the screen.
    private func cards(_ app: XCUIApplication) -> [String: CGFloat] {
        var found: [String: CGFloat] = [:]
        func walk(_ node: XCUIElementSnapshot) {
            if node.identifier == "thread-row" { found[node.label] = node.frame.height }
            node.children.forEach(walk)
        }
        if let screen = try? app.snapshot() { walk(screen) }
        return found
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = (wide ? "ipad-" : "iphone-") + name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTheCardShowsUpToThreeFacesAndKeepsItsHeight() throws {
        let me = try TestServer.signIn(1), anna = try TestServer.signIn(2), bert = try TestServer.signIn(3)
        let admin = try TestServer.signIn(0)
        addTeardownBlock {
            try? me.setAccountData("m.ignored_user_list", ["ignored_users": [String: Any]()])
            try? anna.setAvatar(colored: nil)
            me.signOut(); anna.signOut(); bert.signOut(); admin.signOut()
        }
        let annaName = try anna.displayName() ?? anna.userID, bertName = try bert.displayName() ?? bert.userID
        let adminName = try admin.displayName() ?? admin.userID
        try anna.setAvatar(colored: .systemPink)
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let stamp = Int.random(in: 10000...99999)
        let room = try me.createRoom("Gesichter \(stamp)")
        try me.addChild(room, toSpace: space, order: "zz\(stamp)")
        addTeardownBlock { try? me.removeChild(room, fromSpace: space) }
        for other in [anna, bert, admin] { try other.join(room) }

        func thread(_ text: String, _ repliers: [TestServer]) throws {
            let root = try anna.send("\(text) \(stamp)", in: room)
            for (n, who) in repliers.enumerated() { try who.send("Antwort \(n)", in: room, thread: root) }
        }
        // Oldest reply first: the newest replier is the last one sent.
        try thread("Einer", [bert])
        try thread("Drei", [admin, bert, anna])
        try thread("Fünf", [anna, me, bert, admin, anna])
        try thread("Blockiert", [anna, bert])
        try anna.send("Ohne Thread \(stamp)", in: room)

        // Only where the card says who replied: "gerade eben" has a "ben" in it too.
        func isNamed(_ app: XCUIApplication) -> Bool {
            cards(app).keys.contains { $0.components(separatedBy: ", Letzte Antwort")[0].contains(bertName) }
        }

        for appearance in ["light", "dark"] {
            let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room,
                                      "IPHONEBLOG_APPEARANCE": appearance], fresh: true)
            XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the channel did not open")
            XCTAssertTrue(card(app, "5 Antworten").waitForExistence(timeout: 60), "no card: \(cards(app))")
            // The first look, before the pictures and the server's repliers came.
            let first = cards(app)
            // Who replied: the server's answer, the names in VoiceOver's sentence.
            let three = card(app, "mit \(annaName), \(bertName) und \(adminName)")
            XCTAssertTrue(three.waitForExistence(timeout: 30), "three repliers, newest first: \(cards(app).keys)")
            XCTAssertTrue(card(app, "mit \(bertName) und \(annaName)").exists, "one replier, then who started it: \(cards(app).keys)")
            XCTAssertTrue(card(app, "mit \(annaName), \(adminName) und \(bertName)").exists,
                          "four repliers show the three newest, each once: \(cards(app).keys)")
            sleep(3) // the pictures
            let later = cards(app)
            let heights = Set(later.values.map { ($0 * 2).rounded() / 2 })
            XCTAssertEqual(heights.count, 1, "the cards differ in height: \(later)")
            for (label, height) in first {
                // The label grows by the names; the card is found again by its count.
                guard let count = label.components(separatedBy: ", ").first(where: { $0.hasSuffix("Antworten") || $0.hasSuffix("Antwort") }),
                      let after = later.first(where: { $0.key.contains(count) })?.value else { continue }
                XCTAssertEqual(after, height, accuracy: 0.5, "the card \"\(count)\" changed its height when the faces came")
            }
            attach("thread-faces-\(appearance)")

            if appearance == "dark" {
                // Blocked on another device: the open app takes the face away, and so does the next start.
                try me.setAccountData("m.ignored_user_list", ["ignored_users": [bert.userID: [String: Any]()]])
                for _ in 0..<30 where isNamed(app) { sleep(1) }
                XCTAssertFalse(isNamed(app), "the open app keeps a blocked person's face: \(cards(app).keys)")
            }
            app.terminate()
        }

        // Blocked: bert's face leaves every card, without a gap.
        let app = TestApp.launch(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_ROOM": room])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the channel did not open")
        XCTAssertTrue(card(app, "mit \(annaName) und \(adminName)").waitForExistence(timeout: 60), "no card: \(cards(app).keys)")
        for _ in 0..<30 where isNamed(app) { sleep(1) }
        XCTAssertFalse(isNamed(app), "a blocked person's face: \(cards(app).keys)")
        XCTAssertTrue(card(app, "mit \(annaName) und \(adminName)").exists, "three repliers, one blocked: \(cards(app).keys)")
        attach("thread-faces-blocked")
    }
}
