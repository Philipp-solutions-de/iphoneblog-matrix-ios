import XCTest

/// Throwaway, never to be merged (Refs #694): what a tap on a thread's card in "Threads" does when the room was
/// taken out of #one and its members stayed, and when the room is new. It writes what it sees and judges nothing.
final class ArchivedRoomTraceUITests: XCTestCase {
    private func say(_ text: String) {
        print("mini: \(Date().formatted(.dateTime.hour().minute().second())) \(text)".replacingOccurrences(of: "\n", with: " "))
        fflush(stdout)
    }

    private func thread(_ name: String, in room: String, _ rig: RedDotsRig) throws {
        let root = try rig.anna.send(name, in: room)
        _ = try rig.anna.send("Antwort auf \(name)", in: room, thread: root)
    }

    private func openThreads(_ rig: RedDotsRig, _ app: XCUIApplication) {
        let entry = rig.threadsEntry(app)
        XCTAssertTrue(entry.waitForExistence(timeout: 120), "no way to Threads")
        entry.tap()
    }

    /// Taps the card and writes what stands on screen in the ten seconds after.
    @discardableResult
    private func tap(_ name: String, _ what: String, _ app: XCUIApplication) -> Bool {
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        guard card.waitForExistence(timeout: 90) else { say("RESULT \(what): no card"); return false }
        say("\(what): tap on \(card.label.prefix(90))")
        card.tap()
        let header = app.descendants(matching: .any)["thread.header"].firstMatch
        let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'nicht öffnen' OR label CONTAINS 'Server'")).firstMatch
        var words = "", opened = false
        let end = Date().addingTimeInterval(20)
        while Date() < end, !opened {
            if words.isEmpty, notice.exists { words = notice.label }
            opened = header.exists
        }
        say("RESULT \(what): \(opened ? "the thread is open: \(header.label.prefix(80))" : "no thread"); notice: \(words.isEmpty ? "none seen" : words)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = what
        shot.lifetime = .keepAlways
        add(shot)
        return opened
    }

    func testARoomTakenOutOfOne() throws {
        let rig = try RedDotsRig(self, room: "Archivprobe"), name = "Archivfaden \(rig.stamp)"
        try thread(name, in: rig.room, rig)
        var app = rig.launch()
        openThreads(rig, app)
        tap(name, "1 room in #one", app)
        app.terminate()
        let tester = try TestServer.signIn(1)
        defer { tester.signOut() }
        try tester.removeChild(rig.room, fromSpace: tester.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost"))
        XCTAssertTrue(try rig.member.joinedRooms().contains(rig.room), "the member is out of the room")
        app = rig.launch()
        openThreads(rig, app)
        tap(name, "2 room out of #one, member still in it, after a start", app)
        app.terminate()
        app = rig.launch()
        openThreads(rig, app)
        tap(name, "3 the same after one more start", app)
    }

    func testNewRoomsA() throws { try newRooms(1...3) }
    func testNewRoomsB() throws { try newRooms(4...6) }
    func testNewRoomsC() throws { try newRooms(7...9) }

    /// Rooms made while the app runs, each thread tapped at once and again 15 s later.
    private func newRooms(_ rounds: ClosedRange<Int>) throws {
        let rig = try RedDotsRig(self, room: "Vorraum")
        try thread("Vorfaden \(rig.stamp)", in: rig.room, rig)
        for round in rounds {
            let app = rig.launch()
            openThreads(rig, app)
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Vorfaden'")).firstMatch.waitForExistence(timeout: 90), "no list")
            let new = try rig.anotherRoom(self, "Neuraum\(round)"), name = "Neufaden\(round) \(rig.stamp)"
            try thread(name, in: new.id, rig)
            say("round \(round): the room and its thread are on the server")
            if !tap(name, "round \(round) at once", app) {
                sleep(15)
                tap(name, "round \(round) 15 s later", app)
            }
            say("round \(round) done, app state \(app.state.rawValue)")
            app.terminate()
        }
    }
}
