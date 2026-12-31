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
        let second = tap(name, "2 room out of #one, member still in it, after a start", app)
        app.terminate()
        app = rig.launch()
        openThreads(rig, app)
        let third = tap(name, "3 the same after one more start", app)
        XCTAssertTrue(second && third, "the thread of a room out of #one does not open")
    }

    /// A room the account is not in: a link and a push say so, as before. And a thread whose room it is thrown
    /// out of while the list is open: only written down.
    func testARoomTheAccountIsNotIn() throws {
        let rig = try RedDotsRig(self, room: "Eigenraum"), name = "Eigenfaden \(rig.stamp)"
        try thread(name, in: rig.room, rig)
        let tester = try TestServer.signIn(1)
        defer { tester.signOut() }
        let strange = try tester.createRoom("Fremdraum \(rig.stamp)")
        let root = try tester.send("Fremdfaden", in: strange)
        let reply = try tester.send("Fremdantwort", in: strange, thread: root)
        XCTAssertFalse(try rig.member.joinedRooms().contains(strange))
        let places = ["4 link": ["IPHONEBLOG_OPEN_URL": "https://matrix.to/#/\(strange)/\(reply)"],
                      "5 push": ["IPHONEBLOG_OPEN_PUSH": "\(strange)|\(reply)|\(root)"]]
        for (what, place) in places.sorted(by: { $0.key < $1.key }) {
            let app = rig.launch(extra: place)
            let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'nicht öffnen'")).firstMatch
            let isSaid = notice.waitForExistence(timeout: 120)
            let isOpen = app.descendants(matching: .any)["thread.header"].firstMatch.exists
            say("RESULT \(what) to a room the account is not in: \(isSaid ? "notice" : "no notice"), \(isOpen ? "a thread is open" : "no thread")")
            XCTAssertTrue(isSaid && !isOpen, what)
            app.terminate()
        }
        let app = rig.launch()
        openThreads(rig, app)
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 90), "no list")
        try tester.removeChild(rig.room, fromSpace: tester.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost"))
        try tester.kick(rig.member.userID, from: rig.room)
        XCTAssertFalse(try rig.member.joinedRooms().contains(rig.room))
        say("6 thrown out: the card \(card.exists ? "stands" : "is gone") at once")
        if card.exists { tap(name, "6 thrown out while the list is open", app) }
        say("6 on screen: " + app.staticTexts.allElementsBoundByIndex.prefix(14).map { String($0.label.prefix(60)) }.joined(separator: " | "))
        app.terminate()
        let again = rig.launch()
        openThreads(rig, again)
        sleep(10)
        say("7 after a start: the card \(again.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.exists ? "stands" : "is gone")")
    }
}
