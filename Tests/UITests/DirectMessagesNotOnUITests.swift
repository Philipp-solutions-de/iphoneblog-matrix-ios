import XCTest

/// The app with direct messages built in, on a server that does not have them on (hub#234): one that
/// does not know them, as the test homeserver, or one with nobody on its list. No stub in between: the
/// server's own log says that the app asked, and that no room came of it.
final class DirectMessagesNotOnUITests: DirectMessagesTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(Brand.directMessages, "built without direct messages")
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    func testNothingShowsAndNoRoomIsMade() throws {
        let log = try XCTUnwrap(env["IPHONEBLOG_TEST_SYNAPSE_LOG"], "no IPHONEBLOG_TEST_SYNAPSE_LOG")
        let rig = try RedDotsRig(self, room: "Ohne Direkt")
        try rig.member.readToNewest(in: rig.room)
        try XCTSkipIf(try rig.member.hasDirectMessages(), "this server has them on")
        let place = ["IPHONEBLOG_EXPOSE_BADGES": "1"]

        // Two starts: each asks, and each is refused.
        for start in 1...2 {
            let offset = (try? FileManager.default.attributesOfItem(atPath: log)[.size] as? Int) ?? 0
            let app = rig.launch(extra: place)
            XCTAssertTrue(waitUntil(timeout: 120) { self.badges(app) == "foryou=0 icon=0" }, "start \(start): \(badges(app))")
            XCTAssertTrue(waitUntil(timeout: 60) { ((try? self.roomsAsked(log, from: offset, by: rig.member.userID)) ?? []).count > 0 },
                          "start \(start): the app never asked, so the test proves nothing")
            sleep(5)
            let asked = try roomsAsked(log, from: offset, by: rig.member.userID)
            XCTAssertEqual(asked.count, 1, "start \(start): asked more than once:\n" + asked.joined(separator: "\n"))
            XCTAssertTrue(asked.allSatisfy { $0.contains(" 400 \"POST") || $0.contains(" 403 \"POST") }, "a room was made:\n" + asked.joined(separator: "\n"))
            XCTAssertFalse(find(app, "foyer.direct").exists || find(app, "one.direct").exists, "a way in to \"Direkt\"")
            attach(app, "dm-not-on-\(start)")
            if RedDotsRig.isPad { try expectTheWholeBar(app) }
        }

        let app = rig.launch(extra: place.merging(["IPHONEBLOG_START_PROFILE": rig.anna.userID]) { $1 })
        XCTAssertTrue(app.buttons["profile.block"].waitForExistence(timeout: 120), "the profile did not open")
        sleep(5)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'profile.dm'")).count, 0)
        attach(app, "dm-not-on-profile")
    }

    /// Sideways every entry stands in the iPad's bar, as before there was "Direkt". What the titles look
    /// like is in the pictures: a short one can have the full name for VoiceOver.
    private func expectTheWholeBar(_ app: XCUIApplication) throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitUntil(timeout: 20) { app.frame.width > app.frame.height }, "the iPad did not turn")
        for name in ["Mediathek", "Blog", "Foyer", "Threads", "Für dich", "Suche"] {
            let entry = tab(name, app)
            XCTAssertTrue(waitUntil(timeout: 10) { entry.exists && entry.isHittable && entry.frame.maxY < 100 }, "\(name) is not in the bar")
        }
        attach(app, "dm-not-on-bar")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitUntil(timeout: 20) { app.frame.width < app.frame.height }, "the iPad did not turn back")
        attach(app, "dm-not-on-bar-upright")
    }

    /// The app's own `createRoom` calls in the server's log, each with its status.
    private func roomsAsked(_ path: String, from offset: Int, by userID: String) throws -> [String] {
        let handle = try XCTUnwrap(FileHandle(forReadingAtPath: path), "cannot read \(path)")
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        return String(decoding: handle.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
            .filter { $0.contains("Processed request") && $0.contains("/createRoom") && $0.contains("{\(userID)}") && !$0.contains("UITests") }
    }
}
