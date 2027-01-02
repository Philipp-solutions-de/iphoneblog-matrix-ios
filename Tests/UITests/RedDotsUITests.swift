import XCTest

/// New and read on screen (ios#551): only what the pure rule's tests (ChatNewsTests) cannot show,
/// which is that the surfaces ask the rule, and that the timelines read what was on screen and
/// nothing else. The numbers are the shared case table's.
final class RedDotsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Upward and back

    /// A reply in a thread the member never wrote in marks the room and "Threads"; read in the
    /// thread, both marks go. On the iPad: the Foyer's row and the Threads tab.
    func testC02AndC11AReplyMarksRoomAndThreadsUntilItIsRead() throws {
        let rig = try RedDotsRig(self, room: "Punkte")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)

        let app = rig.launch()
        let room = rig.roomEntry(app), threads = rig.threadsEntry(app)
        XCTAssertTrue(room.waitForExistence(timeout: 120), "the room is not listed")
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isMarked(room) }, "the thread's reply does not mark its room: \(room.label)")
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isMarked(threads) }, "nor \"Threads\"")
        attach(app, "dots-thread-news")

        room.tap()
        try openThread(app)
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(reply, root: root) }, "the reply was on screen and is not read")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "read, and the room keeps its mark: \(room.label)")
        XCTAssertTrue(RedDotsRig.isClear(threads), "read, and \"Threads\" keeps its mark")
    }

    /// A thread with more new replies than fit on the screen (iphoneblog#220), read from "Threads" to its
    /// end by hand: the marks stay until the newest reply was on screen; then the thread, its room and
    /// "Threads" lose theirs.
    func testC14ALongThreadReadToItsEndFromThreadsLeavesNoMark() throws { try longThread() }

    // Never merge: three times in one run, and the counter-check, in which the end reads nothing and the marks must stay.
    func testC14ASecondTime() throws { try longThread() }
    func testC14AThirdTime() throws { try longThread() }
    func testC14WithoutTheEndBeingReadTheMarksStay() throws { try longThread(endReads: false) }

    private func longThread(endReads: Bool = true) throws {
        let rig = try RedDotsRig(self, room: "Lang")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        var newest = ""
        for n in 1...30 { newest = try rig.anna.send(text(n, rig), in: rig.room, thread: root) }
        let app = endReads ? rig.launch() : rig.launch(extra: ["IPHONEBLOG_END_READS_NOTHING": "1"])
        if !endReads { rig.showRooms(app) }
        let room = rig.roomEntry(app), threads = rig.threadsEntry(app)
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isMarked(room) && RedDotsRig.isMarked(threads) }, "no marks to start with")
        threads.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fadenstart \(rig.stamp)")).firstMatch
        // The row says "30 neu" or "neu".
        func isRowMarked() -> Bool { row.exists && row.label.range(of: #"\bneu(e|er)?\b"#, options: .regularExpression) != nil }
        XCTAssertTrue(waitUntil(timeout: 30) { isRowMarked() }, "the thread has no mark in \"Threads\" to start with")

        row.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        // The iPad's list stands beside the thread and shows the newest reply too.
        func isOnScreen(_ n: Int) -> Bool { RedDotsRig.frame(text(n, rig), app, from: XCUIApplication.threadMinX) != nil }
        XCTAssertTrue(waitUntil(timeout: 30) { isOnScreen(1) }, "it does not open at the first new reply")
        XCTAssertFalse(isOnScreen(30), "the thread is not longer than the screen")
        XCTAssertTrue(rig.isNew(newest, root: root), "the end is read before anyone went there")
        for _ in 0..<15 where !isOnScreen(30) { app.threadScope.swipeUp() }
        XCTAssertTrue(isOnScreen(30), "the way to the newest reply")
        guard endReads else {
            XCTAssertFalse(waitUntil(timeout: 30) { rig.isRead(newest, root: root) }, "counter-check: the end was read all the same")
            attach(app, "dots-long-thread-counter-check")
            if !RedDotsRig.isPad { app.tapBack() }
            XCTAssertFalse(waitUntil(timeout: 20) { row.exists && !isRowMarked() }, "counter-check: the thread lost its mark")
            return
        }
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(newest, root: root) }, "the newest reply was on screen and is not read")
        attach(app, "dots-long-thread-end")

        if !RedDotsRig.isPad { app.tapBack() }
        XCTAssertTrue(waitUntil(timeout: 20) { row.exists && !isRowMarked() }, "read to its end, and the thread keeps its mark: \(row.label)")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "read in \"Threads\", and the room keeps its mark: \(room.label)")
        XCTAssertTrue(RedDotsRig.isClear(threads), "\"Threads\" keeps its mark")
    }

    /// The tab's number and the icon's (MainView's debug.badges).
    private func badges(_ app: XCUIApplication) -> [Int] {
        let numbers = app.descendants(matching: .any)["debug.badges"]
        return numbers.exists ? numbers.label.split(separator: " ").compactMap { $0.split(separator: "=").last.flatMap { Int($0) } } : []
    }

    /// The lists read nothing: neither the rooms nor "Threads" with its previews.
    func testC33LookingAtTheListsReadsNothing() throws {
        let rig = try RedDotsRig(self, room: "Liste")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        let app = rig.launch()
        let room = rig.roomEntry(app)
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isMarked(room) }, "the room shows no news")
        rig.threadsEntry(app).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fadenstart \(rig.stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not in \"Threads\"")
        assertStays(for: 5, "the list read the thread") { rig.isNew(reply, root: root) && rig.isNew(root) }
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 10) { RedDotsRig.isMarked(room) }, "looking at the lists took the mark away")
    }

    /// A room read to its end: the reply nobody saw stays new, the room keeps its mark, and the
    /// button at the end leads to the thread.
    func testC12ARoomReadToItsEndLeadsToItsThreadWithNews() throws {
        let rig = try RedDotsRig(self, room: "Ende")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        let last = try rig.anna.send("Letzte \(rig.stamp)", in: rig.room)

        let app = rig.launch(inRoom: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(last) }, "the room's end is not read")
        assertStays(for: 5, "reading the room read a reply nobody saw") { rig.isNew(reply, root: root) }
        let button = app.buttons.matching(NSPredicate(format: "label CONTAINS '1 Thread mit Neuem'")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no way from the room's end to the thread with news")
        attach(app, "dots-room-end")
        button.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the button opened no thread")
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(reply, root: root) }, "the thread's reply is not read")
        XCTAssertTrue(waitUntil(timeout: 10) { !button.exists }, "the button stays after the thread is read")
    }

    // MARK: Opening

    /// Each new post lights up once, when it comes into view: not one that was read before, not one
    /// nobody has reached yet, and none again when the reader scrolls back to it.
    func testC21EachNewPostLightsUpOnceOnScreen() throws {
        let rig = try RedDotsRig(self, room: "Licht")
        var ids: [String] = []
        for n in 1...40 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")

        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_EXPOSE_LIGHTS": "1", "IPHONEBLOG_READ_START_WAIT": "40"])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { self.lights(app)[ids[5]] == 1 }, "the first new post did not light up: \(lights(app))")
        XCTAssertNil(lights(app)[ids[39]], "a post below the screen lit up")

        app.buttons["room.jumpToEnd"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { self.lights(app)[ids[39]] != nil }, "the newest post did not light up")
        for _ in 0..<12 where !RedDotsRig.isOnScreen(text(5, rig), app) { app.swipeDown() }
        XCTAssertTrue(RedDotsRig.isOnScreen(text(5, rig), app), "the way back to the first new post")
        sleep(3) // the list rests and is looked at again
        let lit = lights(app)
        XCTAssertEqual(lit[ids[5]], 1, "seen again, and lit up again")
        XCTAssertTrue(lit.values.allSatisfy { $0 == 1 }, "a post lit up more than once: \(lit)")
        XCTAssertTrue(ids[...4].allSatisfy { lit[$0] == nil }, "a post read before lit up: \(lit)")
    }

    /// More news than the first pages hold: it still opens at the first, and reads none of the rest.
    func testC22FarBackNewsOpensAtTheFirstAndReadsNothingElse() throws {
        let rig = try RedDotsRig(self, room: "Weit")
        var ids: [String] = []
        for n in 1...160 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")

        let app = rig.launch(inRoom: true, extra: ["IPHONEBLOG_READ_START_WAIT": "40"])
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isOnScreen(self.text(6, rig), app) }, "it does not open at the first new post")
        attach(app, "dots-far-back")
        // Loaded with the first pages, a screen or two below what shows.
        XCTAssertFalse(RedDotsRig.isOnScreen(text(36, rig), app))
        assertStays(for: 5, "posts nobody saw are read") { rig.isNew(ids[35]) }
        // An open room asks for all of its new posts: the button to the end counts them.
        let button = app.buttons["room.jumpToEnd"]
        XCTAssertTrue(waitUntil(timeout: 30) { Int((button.value as? String ?? "").prefix { $0.isNumber }) ?? 0 > 100 },
                      "the button does not count all that is new: \(button.value ?? "")")
    }

    /// From a link (a search hit opens the same way): the post in the middle, and nothing read,
    /// since a receipt on it would read everything before it. The end reads all.
    func testC26ALinkToAPostReadsNothingUntilTheEnd() throws {
        let rig = try RedDotsRig(self, room: "Link")
        var ids: [String] = []
        for n in 1...40 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")

        let app = rig.launch(extra: ["IPHONEBLOG_OPEN_URL": link(to: ids[19], rig)])
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isOnScreen(self.text(20, rig), app) }, "the link does not show its post")
        sleep(2) // the jump comes to rest
        let post = try XCTUnwrap(RedDotsRig.frame(text(20, rig), app)), window = app.windows.firstMatch.frame
        XCTAssertEqual(post.midY, window.midY, accuracy: window.height / 5, "the post is not in the middle")
        attach(app, "dots-link")
        assertStays(for: 6, "a jump to one post read the posts before it") { rig.isNew(ids[5]) }
        app.buttons["room.jumpToEnd"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(ids[39]) }, "the end does not read everything")
    }

    /// Read on by hand from a link to the end: that reads everything, and the room goes on live, with
    /// no "Zum Ende springen" (ios#569).
    func testC26ReadOnFromALinkTheRoomGoesOnLive() throws {
        let rig = try RedDotsRig(self, room: "Weiter")
        var ids: [String] = []
        for n in 1...80 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")
        let app = rig.launch(extra: ["IPHONEBLOG_OPEN_URL": link(to: ids[19], rig)])
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isOnScreen(self.text(20, rig), app) }, "the link does not show its post")
        sleep(3) // the jump comes to rest
        let place = try XCTUnwrap(RedDotsRig.frame(text(20, rig), app))
        // The end may be loaded already: who has not read on that far stays where they are.
        sleep(5)
        XCTAssertEqual(try XCTUnwrap(RedDotsRig.frame(text(20, rig), app)).minY, place.minY, accuracy: 2, "the list left its place")
        XCTAssertTrue(rig.isNew(ids[5]), "a jump to one post read the posts before it")
        try readsToTheEndAndGoesOnLive(rig, app, ids)
    }

    /// Scrolls to the last post; from then on nobody touches the list.
    private func readsToTheEndAndGoesOnLive(_ rig: RedDotsRig, _ app: XCUIApplication, _ ids: [String]) throws {
        let last = text(ids.count, rig)
        for _ in 0..<60 where !RedDotsRig.isOnScreen(last, app) { app.swipeUp() }
        let end = try XCTUnwrap(RedDotsRig.frame(last, app), "the end of the room does not come")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(ids[ids.count - 1]) }, "the end is on screen and stays new")
        XCTAssertTrue(waitUntil(timeout: 10) { !app.buttons["room.jumpToEnd"].isHittable }, "at the end, and a button leads there")
        // Within the last step to the end (80 points).
        XCTAssertEqual(try XCTUnwrap(RedDotsRig.frame(last, app)).minY, end.minY, accuracy: 80, "the list jumped")
        attach(app, "dots-went-live")

        let arrived = try rig.anna.send(text(ids.count + 1, rig), in: rig.room)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isOnScreen(self.text(ids.count + 1, rig), app) }, "a new post does not show")
        XCTAssertTrue(RedDotsRig.isOnScreen(last, app), "the list jumped past the post before it")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(arrived) }, "seen as it arrived, and not read")
    }

    private func link(to event: String, _ rig: RedDotsRig) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~$")
        return Brand.homeserverURL.trimmingCharacters(in: ["/"]) + "/#/"
            + [rig.room, event].map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }.joined(separator: "/")
    }

    /// From Für dich: the post it lists in the middle, read up to there; what comes after stays new.
    func testC27FuerDichOpensItsPostAndReadsUpToIt() throws {
        let rig = try RedDotsRig(self, room: "Fuer dich")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        var ids: [String] = []
        for n in 1...40 {
            ids.append(try rig.anna.send(text(n, rig), in: rig.room, mention: n == 20 ? rig.member.userID : nil, thread: root))
        }
        let app = rig.launch(extra: ["IPHONEBLOG_START_TAB": "foryou"])
        let entry = app.buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS %@", String(rig.stamp))).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 120), "the mention is not in Für dich")
        entry.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(20, rig), app) }, "the thread does not open at the post Für dich lists")
        attach(app, "dots-fuer-dich")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(ids[19], root: root) }, "not read up to the post")
        assertStays(for: 5, "the replies after it are read") { rig.isNew(ids[39], root: root) }
    }

    // MARK: Reading

    /// Left half way: what was below the screen stays new, and the next visit goes on from there.
    func testC29LeftHalfWayTheRestStaysNew() throws {
        let rig = try RedDotsRig(self, room: "Halb")
        var ids: [String] = []
        for n in 1...60 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[4], in: rig.room, thread: "main")

        let app = rig.launch()
        let room = rig.roomEntry(app)
        XCTAssertTrue(room.waitForExistence(timeout: 120), "the room is not listed")
        room.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(6, rig), app) }, "it does not open at the first new post")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(ids[5]) }, "what was on screen is not read")
        leaveToRooms(rig, app)
        XCTAssertTrue(rig.isNew(ids[59]), "the posts below the screen are read")
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isMarked(room) }, "the room lost its mark with news left: \(room.label)")

        room.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { app.buttons["room.jumpToEnd"].exists }, "the second visit opens at the end")
        XCTAssertFalse(RedDotsRig.isOnScreen(text(60, rig), app), "the second visit opens at the end")
        app.buttons["room.jumpToEnd"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(ids[59]) }, "C30: the end does not read everything")
    }

    // MARK: Something arrives while I am there

    func testC34AtTheEndANewPostIsReadAtOnce() throws {
        let rig = try RedDotsRig(self, room: "Dabei")
        try rig.anna.send(text(1, rig), in: rig.room)
        let app = rig.launch(inRoom: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(1, rig), app) }, "the first post does not show")
        let arrived = try rig.anna.send(text(2, rig), in: rig.room)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isOnScreen(self.text(2, rig), app) }, "the new post does not show")
        XCTAssertTrue(waitUntil(timeout: 20) { rig.isRead(arrived) }, "seen as it arrived, and not read")
    }

    /// Scrolled up: nothing moves, and the button to the end says how many are new.
    func testC35ScrolledUpTheButtonCountsTheNews() throws {
        let rig = try RedDotsRig(self, room: "Oben")
        var last = ""
        for n in 1...40 { last = try rig.anna.send(text(n, rig), in: rig.room) }
        try rig.member.readReceipt(last, in: rig.room, thread: "main")
        let app = rig.launch(inRoom: true)
        XCTAssertTrue(app.buttons["room-send_button"].waitForExistence(timeout: 120), "the room did not open")
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(40, rig), app) }, "it does not open at the end")
        let button = app.buttons["room.jumpToEnd"]
        for _ in 0..<4 where !button.exists { app.swipeDown() }
        XCTAssertTrue(button.waitForExistence(timeout: 10), "scrolled up, no button to the end")
        sleep(2) // the scroll comes to rest
        let shown = try XCTUnwrap((1...39).first { RedDotsRig.isOnScreen(text($0, rig), app) }, "no post on screen")
        let before = try XCTUnwrap(RedDotsRig.frame(text(shown, rig), app))

        try rig.anna.send(text(41, rig), in: rig.room)
        let newest = try rig.anna.send(text(42, rig), in: rig.room)
        XCTAssertTrue(waitUntil(timeout: 20) { "\(button.label) \(button.value as? String ?? "")".contains("2 neue") },
                      "the button does not say how many are new: \(button.label)")
        attach(app, "dots-button-count")
        let after = try XCTUnwrap(RedDotsRig.frame(text(shown, rig), app), "the list moved away")
        XCTAssertEqual(after.minY, before.minY, accuracy: 2, "the list moved")
        XCTAssertTrue(rig.isNew(newest), "posts below the screen are read")
    }

    /// Written while the app is in the background: it stays new until the app is in front again.
    func testC36InTheBackgroundNothingIsRead() throws {
        let rig = try RedDotsRig(self, room: "Weg")
        try rig.anna.send(text(1, rig), in: rig.room)
        let app = rig.launch(inRoom: true)
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isOnScreen(self.text(1, rig), app) }, "the room does not show its post")
        XCUIDevice.shared.press(.home)
        // At once, while iOS still lets the app run: a suspended app reads nothing anyway.
        let away = try rig.anna.send(text(2, rig), in: rig.room)
        assertStays(for: 10, "read in the background") { rig.isNew(away) }
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(away) }, "back in front, on screen, and not read")
    }

    /// The room stood at its end, and more came meanwhile than fits: back in front it goes to the
    /// first new post, and what nobody saw stays new.
    func testC36MoreThanFitsWhileAwayIsNotReadAtOnce() throws {
        let rig = try RedDotsRig(self, room: "Stapel")
        try rig.anna.send(text(1, rig), in: rig.room)
        let app = rig.launch(inRoom: true)
        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isOnScreen(self.text(1, rig), app) }, "the room does not show its post")
        sleep(3) // it stands at its end, read
        XCUIDevice.shared.press(.home)
        var ids: [String] = []
        for n in 2...41 { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 40) { RedDotsRig.isOnScreen(self.text(2, rig), app) }, "it does not go to the first new post")
        XCTAssertTrue(app.descendants(matching: .any)["timeline.readMarker"].exists, "no \"Neu\" line above it")
        assertStays(for: 5, "posts nobody saw are read") { rig.isNew(ids[39]) }
        // The posts come in parts, so the first new one also shows before the last of them is here.
        attach(app, "dots-back-to-many")
        XCTAssertTrue(RedDotsRig.isOnScreen(text(2, rig), app), "it does not stay at the first new post")
        XCTAssertTrue(rig.isNew(ids[30]), "posts nobody saw are read")
        app.buttons["room.jumpToEnd"].tap()
        XCTAssertTrue(waitUntil(timeout: 30) { rig.isRead(ids[39]) }, "at the end, and not read")
    }

    /// Read without a network: gone here at once, and on the server once the network is back,
    /// after a restart too.
    func testC45ReadOfflineArrivesAfterARestart() throws {
        let rig = try RedDotsRig(self, room: "Funkloch")
        let (app, proxy, last) = try readOffline(rig)
        app.terminate()
        proxy.restore()
        _ = rig.launch(through: proxy)
        XCTAssertTrue(waitUntil(timeout: 60) { rig.isRead(last) }, "the receipt is lost with the restart")
    }

    /// A room's news read to the end with the server cut off, and back where the rooms are listed.
    /// `last`: the newest post read.
    private func readOffline(_ rig: RedDotsRig) throws -> (app: XCUIApplication, proxy: CuttableProxy, last: String) {
        // More than an iPad shows at once: 27 new ones fit on its screen, and are read as the room opens (C31).
        // And no more than the room loads as it opens, 50 after the first new one: then its next question gets
        // nothing newer, and it knows its end. Otherwise it asks at the end, without a network, and the
        // loading row pushes the last post under the notice, where it rightly stays new.
        let count = 38
        var ids: [String] = []
        for n in 1...count { ids.append(try rig.anna.send(text(n, rig), in: rig.room)) }
        try rig.member.readReceipt(ids[2], in: rig.room, thread: "main")
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }
        let newer = "&dir=f" // the room's question for newer posts
        proxy.count(newer)

        let app = rig.launch(through: proxy)
        let room = rig.roomEntry(app)
        XCTAssertTrue(room.waitForExistence(timeout: 60), "the room is not listed")
        room.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isOnScreen(self.text(4, rig), app) }, "it does not open at the first new post")
        XCTAssertTrue(waitUntil(timeout: 10) { proxy.counts(of: newer) > 0 }, "the room does not know its end before the network is cut")
        // The page after it loads; opening the room must not read it.
        assertStays(for: 3, "opening the room read its newest post") { rig.isNew(ids[count - 1]) }
        proxy.cut()
        for _ in 0..<20 where !RedDotsRig.isOnScreen(text(count, rig), app) { app.swipeUp() }
        XCTAssertTrue(RedDotsRig.isOnScreen(text(count, rig), app), "the last post does not show")
        sleep(3)
        XCTAssertTrue(rig.isNew(ids[count - 1]), "the network was not cut")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "read without a network, still marked here: \(room.label)")
        return (app, proxy, ids[count - 1])
    }

    // MARK: Marking

    /// Taking a thread's mark away fails: the mark is there again, here as on the server, and the
    /// next try works.
    func testC41AMarkThatCannotBeClearedComesBack() throws {
        let rig = try RedDotsRig(self, room: "Geht nicht")
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        let reply = try rig.anna.send("Fadenantwort \(rig.stamp)", in: rig.room, thread: root)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        try rig.member.readReceipt(reply, in: rig.room, thread: root)
        let flags = "de.iphoneblog.marked_unread_threads"
        try rig.member.setRoomAccountData(flags, in: rig.room, ["roots": [root]])
        let proxy = try CuttableProxy(to: rig.member.base)
        addTeardownBlock { proxy.stop() }

        let app = rig.launch(through: proxy)
        let room = rig.roomEntry(app)
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isMarked(room) }, "the thread's mark does not show on its room")
        rig.threadsEntry(app).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fadenstart \(rig.stamp)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread is not in \"Threads\"")
        let action = app.buttons["Als gelesen markieren"]
        proxy.refuse("account_data/" + flags)
        row.press(forDuration: 1.2)
        XCTAssertTrue(action.waitForExistence(timeout: 10), "a marked thread cannot be marked read")
        action.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { proxy.refusals > 0 }, "the app did not ask to take the mark away")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isMarked(room) }, "it failed, and the mark is gone here: \(room.label)")
        assertStays(for: 4, "the mark went after all") { RedDotsRig.isMarked(room) }
        attach(app, "dots-mark-came-back")

        proxy.restore()
        rig.threadsEntry(app).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the thread left \"Threads\"")
        row.press(forDuration: 1.2)
        XCTAssertTrue(action.waitForExistence(timeout: 10), "the thread no longer offers to be marked read")
        action.tap()
        XCTAssertTrue(waitUntil(timeout: 20) { (try? rig.member.roomAccountData(flags, in: rig.room))?["roots"] as? [String] == [] },
                      "the second try did not reach the server")
        leaveToRooms(rig, app)
        XCTAssertTrue(waitUntil(timeout: 20) { RedDotsRig.isClear(room) }, "marked read, and the mark stays: \(room.label)")
    }

    /// "Alles gelesen" for the rooms, from a room's menu: every room and every thread in them.
    func testC39AllesGelesenReadsEveryRoom() throws {
        let rig = try RedDotsRig(self, room: "Raum eins")
        let two = try rig.anotherRoom(self, "Raum zwei")
        let first = try rig.anna.send("Erste \(rig.stamp)", in: rig.room)
        let second = try rig.anna.send("Zweite \(rig.stamp)", in: two.id)
        let reply = try rig.anna.send("Antwort \(rig.stamp)", in: two.id, thread: second)
        let app = rig.launch()
        let one = rig.roomEntry(app), other = rig.roomEntry(app, two.name)
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isMarked(one) && RedDotsRig.isMarked(other) }, "the rooms show no news")
        one.press(forDuration: 1.2)
        let all = app.buttons["Alles gelesen"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10), "no \"Alles gelesen\" for the rooms")
        all.tap()
        XCTAssertTrue(waitUntil(timeout: 30) { RedDotsRig.isClear(one) && RedDotsRig.isClear(other) }, "a room keeps its mark")
        XCTAssertTrue(waitUntil(timeout: 30) {
            rig.isRead(first) && [second, reply].allSatisfy { (try? rig.member.receiptsCover($0, in: two.id, thread: $0 == reply ? second : nil)) == true }
        }, "a room or its thread is not read on the server")
    }

    // MARK: Helpers

    /// "Punkt 007 …": three digits, so 2 is not found in 20.
    private func text(_ n: Int, _ rig: RedDotsRig) -> String { String(format: "Punkt %03d %d", n, rig.stamp) }

    /// How often each post has lit up so far, by its ID (IPHONEBLOG_EXPOSE_LIGHTS).
    private func lights(_ app: XCUIApplication) -> [String: Int] {
        let pairs = app.staticTexts["debug.lights"].label.split(separator: " ").dropFirst().compactMap { part -> (String, Int)? in
            let sides = part.split(separator: "=")
            guard sides.count == 2, let count = Int(sides[1]) else { return nil }
            return (String(sides[0]), count)
        }
        return Dictionary(pairs) { $1 }
    }

    /// The room's one thread, by its card.
    private func openThread(_ app: XCUIApplication) throws {
        let card = app.buttons["thread-row"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "no thread card in the room")
        card.tap()
        XCTAssertTrue(app.textViews["Antworten…"].waitForExistence(timeout: 30), "the thread did not open")
    }

    /// Back to where the rooms are listed. The iPad shows them beside the room; from Threads, its
    /// Foyer tab.
    private func leaveToRooms(_ rig: RedDotsRig, _ app: XCUIApplication) {
        if RedDotsRig.isPad {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Foyer'")).firstMatch.tap()
            return
        }
        for _ in 0..<3 where !app.buttons["one.threads"].exists && !app.descendants(matching: .any)["one.coverflow"].exists {
            app.tabBars.buttons["one"].tap()
            sleep(1)
        }
        rig.showRooms(app)
    }
}
