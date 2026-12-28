import XCTest

/// The green dot (hub#237) on iPhone and iPad: at messages, on a person's card, in "Direkt", the switch,
/// and nothing at all where the server says no. The server's part is played by the proxy.
final class ActivePeopleUITests: DirectMessagesTestCase {
    /// Asked every two seconds instead of once a minute.
    private static let every = ["IPHONEBLOG_ACTIVE_EVERY": "2"]

    private struct Stage {
        let rig: RedDotsRig
        let proxy: CuttableProxy
        let server: Server
        let name: String
    }

    /// Who is active, as the server would say it, and what the app told it.
    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private let isOn: Bool
        private var active: Set<String> = [], told: Set<String> = [], asked: [String] = []

        init(isOn: Bool) { self.isOn = isOn }

        func attach(to proxy: CuttableProxy) {
            proxy.answer("/_matrix/client/v3/presence/") { [self] request in
                note("\(request.method) status" + ((request.body["presence"] as? String).map { " \($0)" } ?? ""))
                return .init(json: request.method == "GET" ? ["presence": "offline"].merging(isOn ? ["status_msg": "de.iphoneblog.presence"] : [:]) { $1 } : [:])
            }
            proxy.answer("/_matrix/client/v3/sync?timeout=0&set_presence=online") { [self] in look($0.path) }
        }

        func show(_ people: Set<String>) { locked { active = people } }
        func count(_ what: String) -> Int { locked { asked.filter { $0 == what }.count } }

        private func note(_ what: String) { locked { asked.append(what) } }

        private func look(_ path: String) -> CuttableProxy.Answer {
            note("look")
            return locked {
                if !path.contains("since=") { told = [] }
                let events = active.symmetricDifference(told).map {
                    ["type": "m.presence", "sender": $0, "content": ["presence": active.contains($0) ? "online" : "offline"]] as [String: Any]
                }
                told = active
                return .init(json: ["next_batch": "s\(asked.count)", "presence": ["events": events]])
            }
        }

        private func locked<T>(_ work: () -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return work()
        }
    }

    override func setUpWithError() throws { continueAfterFailure = false }

    private func stage(isOn: Bool = true) throws -> Stage {
        let rig = try RedDotsRig(self, room: "Punkt")
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        let server = Server(isOn: isOn)
        server.attach(to: proxy)
        return Stage(rig: rig, proxy: proxy, server: server, name: try XCTUnwrap(rig.anna.displayName()))
    }

    private func launch(_ stage: Stage, inRoom: Bool = false, _ extra: [String: String] = [:]) -> XCUIApplication {
        var place = Self.every.merging(["IPHONEBLOG_EXPOSE_BADGES": "1"]) { $1 }
        place["IPHONEBLOG_APPEARANCE"] = env["IPHONEBLOG_SHOTS_STYLE"] // pictures only: "dark" or "light"
        return stage.rig.launch(inRoom: inRoom, through: stage.proxy, extra: place.merging(extra) { $1 })
    }

    private func active(_ app: XCUIApplication) -> XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "row.active") }

    // MARK: At messages

    /// It comes and goes at every message that shows a picture, and no row moves for it.
    func testTheDotComesAndGoesAndNothingMoves() throws {
        let stage = try stage(), rig = stage.rig
        for n in 1...3 { try rig.anna.send("Nummer \(n) von Anna", in: rig.room) }
        try rig.member.send("Nummer 4 von mir", in: rig.room)
        try rig.anna.send("Nummer 5 von Anna", in: rig.room)
        let trace = RowTrace()
        let app = launch(stage, inRoom: true, ["IPHONEBLOG_ROW_TRACE": trace.path])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen("Nummer 5 von Anna", app) }, "no messages")
        XCTAssertTrue(waitUntil(timeout: 30) { stage.server.count("look") > 2 }, "the app does not ask")
        sleep(5) // everything stands
        XCTAssertEqual(active(app).count, 0, "a dot at somebody who is not active")
        attach(app, "active-room-nobody")

        let still = trace.size
        XCTAssertGreaterThan(still, 0, "no trace: nothing is proven")
        stage.server.show([rig.anna.userID])
        XCTAssertTrue(active(app).firstMatch.waitForExistence(timeout: 20), "no dot")
        XCTAssertTrue(waitUntil(timeout: 10) { self.active(app).count == 2 }, "at \(active(app).count) of Anna's two pictures")
        XCTAssertEqual(active(app).firstMatch.label, "\(stage.name), gerade aktiv")
        attach(app, "active-room")
        stage.server.show([])
        XCTAssertTrue(waitUntil(timeout: 20) { self.active(app).count == 0 }, "the dot stays")
        XCTAssertEqual(trace.size, still, "a row moved")
    }

    // MARK: On the card and in "Direkt"

    func testOnThePersonsCard() throws {
        let stage = try stage()
        let app = launch(stage, ["IPHONEBLOG_START_PROFILE": stage.rig.anna.userID])
        let block = app.buttons["profile.block"]
        XCTAssertTrue(block.waitForExistence(timeout: 120), "the profile did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { stage.server.count("look") > 2 }, "the app does not ask")
        sleep(2)
        let line = find(app, "profile.active"), place = block.frame
        attach(app, "active-card-nobody")
        XCTAssertFalse(line.exists, "active without being it")
        stage.server.show([stage.rig.anna.userID])
        XCTAssertTrue(line.waitForExistence(timeout: 20), "the card does not say it")
        XCTAssertEqual(line.label, "Gerade aktiv")
        XCTAssertEqual(block.frame, place, "the card moved")
        attach(app, "active-card")
        stage.server.show([])
        XCTAssertTrue(waitUntil(timeout: 20) { !line.exists }, "the card still says it")
        XCTAssertFalse(app.staticTexts["Gerade aktiv"].exists, "VoiceOver would still read it")
    }

    func testInDirekt() throws {
        try XCTSkipUnless(Brand.directMessages, "built without direct messages")
        let stage = try stage()
        let direct = DirectMessagesStub(stage.rig)
        direct.attach(to: stage.proxy)
        _ = try direct.haveConversation("Hast du kurz Zeit?")
        stage.server.show([stage.rig.anna.userID])
        let app = launch(stage)
        openConversations(app)
        let row = find(app, "conversations.row")
        XCTAssertTrue(row.waitForExistence(timeout: 30), "no conversation")
        XCTAssertTrue(waitUntil(timeout: 20) { row.value as? String == "gerade aktiv" }, "the row says \(String(describing: row.value))")
        attach(app, "active-direkt")
        row.tap()
        let title = find(app, "conversation.title")
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the conversation does not open")
        XCTAssertEqual(title.value as? String, "gerade aktiv")
        attach(app, "active-conversation")
        stage.server.show([])
        XCTAssertTrue(waitUntil(timeout: 20) { title.value as? String != "gerade aktiv" }, "the title still says it")
    }

    // MARK: In use

    /// With the phone in the pocket nobody is active, and nothing asks.
    func testBehindTheAppSaysSoAndIsSilent() throws {
        let stage = try stage()
        let app = launch(stage)
        XCTAssertTrue(waitUntil(timeout: 120) { stage.server.count("look") > 2 }, "the app does not ask")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(waitUntil(timeout: 20) { stage.server.count("PUT status offline") == 1 }, "the app does not say that it is gone")
        let looks = stage.server.count("look")
        sleep(8)
        XCTAssertEqual(stage.server.count("look"), looks, "it asks from behind")
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 20) { stage.server.count("look") > looks }, "it does not ask again")
    }

    // MARK: The switch

    private func openPrivacy(_ stage: Stage) -> XCUIApplication {
        let app = launch(stage, ["IPHONEBLOG_START_TAB": "me"])
        let page = app.buttons["me.page.privacy"]
        XCTAssertTrue(page.waitForExistence(timeout: 120), "no Privatsphäre row on Ich")
        page.tap()
        return app
    }

    func testTheSwitch() throws {
        let stage = try stage()
        var app = openPrivacy(stage)
        var toggle = app.switches["me.showActive"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 60), "no \"Zeigen, wenn ich aktiv bin\"")
        XCTAssertEqual(toggle.value as? String, "1", "on until somebody turns it off")
        attach(app, "active-switch")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil(timeout: 20) { (try? stage.rig.member.accountData("de.iphoneblog.presence"))?["show"] as? Bool == false }, "the server did not get the choice")
        XCTAssertTrue(waitUntil(timeout: 10) { toggle.isEnabled && toggle.value as? String == "0" }, "the switch did not stay off")
        sleep(3)
        let looks = stage.server.count("look")
        sleep(8)
        XCTAssertEqual(stage.server.count("look"), looks, "off, and the app still says that it is active")

        app = openPrivacy(stage)
        toggle = app.switches["me.showActive"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 60), "no switch after a new start")
        XCTAssertEqual(toggle.value as? String, "0", "it forgot the choice")
    }

    // MARK: The server says no

    /// No dot, no switch, and no request but the one question, with somebody the server would call active.
    func testWhereTheServerSaysNoThereIsNothing() throws {
        let stage = try stage(isOn: false), rig = stage.rig
        stage.server.show([rig.anna.userID])
        try rig.anna.send("Hallo von Anna", in: rig.room)
        var app = launch(stage, inRoom: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { stage.server.count("GET status") == 1 }, "the app never asked: the test proves nothing")
        sleep(10)
        XCTAssertEqual(active(app).count, 0)
        attach(app, "active-off-room")
        XCUIDevice.shared.press(.home)
        sleep(4)
        XCTAssertEqual(stage.server.count("PUT status offline"), 0, "it says goodbye where it never was")

        app = launch(stage, ["IPHONEBLOG_START_PROFILE": rig.anna.userID])
        XCTAssertTrue(app.buttons["profile.block"].waitForExistence(timeout: 120), "the profile did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { stage.server.count("GET status") == 2 }, "the app never asked")
        sleep(5)
        XCTAssertFalse(find(app, "profile.active").exists)

        app = openPrivacy(stage)
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 20), "the page did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { stage.server.count("GET status") == 3 }, "the app never asked")
        sleep(3)
        XCTAssertFalse(app.switches["me.showActive"].exists, "a switch for nothing")
        attach(app, "active-off-switch")
        XCTAssertEqual(stage.server.count("look"), 0, "it asks who is active all the same")
        XCTAssertEqual(stage.server.count("GET status"), 3, "one question a start")
    }
}
