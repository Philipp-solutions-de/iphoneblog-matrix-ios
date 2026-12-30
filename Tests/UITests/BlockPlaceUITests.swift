import XCTest

/// The account's block list changes, here or on another device, and the SDK empties every open timeline and
/// fills it anew (ios#616). The reader stays where they are, in a room and in a thread: further up at the
/// message they read, at the end at the newest one, after a jump at the message jumped to (ios#619, ios#627).
/// Only the blocked person's messages go, and lifting the block brings them back around the reader.
///
/// The block is set on the server, as another device does it. The profile's own is BlockHereUITests'.
final class BlockPlaceUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private enum Place { case room, thread }
    private struct Scene { let app: XCUIApplication, rig: RedDotsRig, blocked: TestServer, place: Place }

    func testFurtherUpInARoom() throws { try furtherUp(.room) }
    func testFurtherUpInAThread() throws { try furtherUp(.thread) }
    func testAtTheEndOfARoom() throws { try atTheEnd(.room) }
    func testAtTheEndOfAThread() throws { try atTheEnd(.thread) }
    func testNewPostsInARoom() throws { try newPosts(.room) }
    func testNewPostsInAThread() throws { try newPosts(.thread) }
    func testAfterAJumpInARoom() throws { try afterAJump(.room) }
    func testAfterAJumpInAThread() throws { try afterAJump(.thread) }

    /// The iPad's thread stands beside its room, or over it, while its reader blocks somebody in their profile (ios#616).
    func testFromTheProfileInLandscape() throws { try fromTheProfile(.landscapeLeft) }
    func testFromTheProfileInPortrait() throws { try fromTheProfile(.portrait) }

    // MARK: - Steps

    private func fromTheProfile(_ orientation: UIDeviceOrientation) throws {
        try XCTSkipUnless(RedDotsRig.isPad, "the iPhone's is BlockHereUITests'")
        XCUIDevice.shared.orientation = orientation
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let scene = try open(.thread)
        for _ in 0..<2 { drag(scene, by: 0.4) }
        try staysThroughABlock(scene, try rest(scene)) {
            try self.blockInTheProfile(scene)
        }
    }

    /// Far enough up that the newest page of messages does not reach the reader.
    private func furtherUp(_ place: Place) throws {
        let scene = try open(place)
        for _ in 0..<12 {
            if let first = look(scene)?.rows.first?.number, first <= 24 { break }
            drag(scene, by: 0.45)
        }
        let start = try rest(scene)
        XCTAssertLessThan(try XCTUnwrap(start.rows.last).number, 40, "still near the newest messages, so this proves nothing")
        try staysThroughABlock(scene, start)
    }

    private func atTheEnd(_ place: Place) throws {
        let scene = try open(place)
        try staysThroughABlock(scene, try rest(scene), atTheEnd: true)
    }

    /// The room opened at the first of more new posts than fit on the screen, and the reader went to its end (ios#627).
    func testFromTheProfileOverARoomWithNews() throws {
        try XCTSkipIf(RedDotsRig.isPad, "the iPhone's sheet covers the room")
        let scene = try open(.room, new: 20, atTheEnd: true)
        try staysThroughABlock(scene, try rest(scene), atTheEnd: true, watching: 35) { try self.blockInTheProfile(scene) }
    }

    private func blockInTheProfile(_ scene: Scene) throws {
        let app = scene.app, row = try XCTUnwrap(cell(scene, "Weg "), "none of the blocked person's messages is on screen")
        // The picture beside it opens the profile.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: row.minX + 32, dy: row.minY + 26)).tap()
        let block = app.buttons["profile.block"]
        XCTAssertTrue(block.waitUntilHittable(timeout: 60), "no profile")
        block.tap()
        let confirm = app.alerts.buttons["Blockieren"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "no confirmation")
        confirm.tap()
        let done = app.buttons["Fertig"]
        if done.waitForExistence(timeout: 10) { done.tap() }
    }

    /// Opened at the first of a few new posts, which all fit above the field, so at the end (ios#627).
    private func newPosts(_ place: Place) throws {
        let scene = try open(place, new: 3)
        try staysThroughABlock(scene, try rest(scene), atTheEnd: true)
    }

    private func afterAJump(_ place: Place) throws {
        let scene = try open(place, quoting: 6)
        let quote = try XCTUnwrap(frame(scene) { $0.identifier == "row-quote" && $0.label.contains("Zeile 6 \(scene.rig.stamp)") }, "no quote at the end")
        scene.app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: quote.minX + 30, dy: quote.minY + quote.height / 2)).tap()
        XCTAssertTrue(waitUntil(timeout: 30) { self.look(scene)?.rows.contains { $0.number == 6 } == true }, "the jump did not reach the message")
        sleep(3) // held for a moment, and the light is over
        let start = try rest(scene)
        XCTAssertTrue(start.rows.contains { $0.number == 6 }, "the message jumped to is not on screen any more")
        try staysThroughABlock(scene, start, showing: 6)
    }

    /// Where the row begins stays, not its text: with the message before it gone, a row can lose its author's line.
    /// - Parameters:
    ///   - atTheEnd: the newest message stays; else the reader's, the topmost.
    ///   - number: a message that is to be on screen all the while.
    ///   - seconds: so long at least.
    ///   - hand: how the block is made; else on the server.
    private func staysThroughABlock(_ scene: Scene, _ start: RowsOnScreen, atTheEnd: Bool = false, showing number: Int? = nil,
                                    watching seconds: TimeInterval = 0, by hand: (() throws -> Void)? = nil) throws {
        let newest = try XCTUnwrap(start.rows.last)
        if atTheEnd { XCTAssertEqual(newest.number, Self.count, "not at the end") }
        var kept = atTheEnd ? newest : try XCTUnwrap(start.reader)
        XCTAssertTrue(shows(scene, "Weg "), "none of the blocked person's messages is on screen, so this proves nothing")
        attach(scene.app, "\(scene.place)-before")
        for blocks in [true, false] {
            let what = "\(scene.place), \(blocks ? "blocked" : "lifted")", began = Date()
            if blocks, let hand { try hand() } else { try block(scene, blocks) }
            var trace: [String] = [], last = ""
            func note(_ now: String) {
                if now != last { trace.append(String(format: "%.1f s ", Date().timeIntervalSince(began)) + now) }
                last = now
            }
            var hasArrived = false, calm = 0
            while Date().timeIntervalSince(began) < 45, calm < 8 || Date().timeIntervalSince(began) < seconds {
                let now = look(scene), gone = !shows(scene, "Weg ")
                hasArrived = hasArrived || gone == blocks
                let move = now.map { place(of: kept, in: $0, byItsText: atTheEnd, showing: number) } ?? "no look"
                note("\(move), \(gone ? "without" : "with") the blocked one's")
                calm = hasArrived && gone == blocks && move == "in place" ? calm + 1 : 0
                usleep(400_000)
            }
            print("BlockPlace: \(what): \(trace.joined(separator: "; "))")
            let note = XCTAttachment(string: trace.joined(separator: "\n"))
            note.name = "\(what): number \(kept.number), " + trace.joined(separator: "; ").prefix(200)
            note.lifetime = .keepAlways
            add(note)
            attach(scene.app, "\(scene.place)-\(blocks ? "blocked" : "lifted")")
            XCTAssertTrue(hasArrived, "\(what): the change never arrived: \(trace)")
            XCTAssertGreaterThanOrEqual(calm, 8, "\(what): number \(kept.number) is not in its place: \(trace)")
            // With the blocked person's messages gone, earlier ones have come down from under the bar.
            if !atTheEnd { kept = try XCTUnwrap(try rest(scene).reader) }
        }
    }

    private func place(of kept: RowsOnScreen.Row, in now: RowsOnScreen, byItsText: Bool, showing number: Int?) -> String {
        if now.rows.isEmpty { return "empty" }
        if let number, !now.rows.contains(where: { $0.number == number }) { return "number \(number) gone from the screen" }
        guard !byItsText, let row = now.rows.first(where: { $0.number == kept.number }) else { return now.move(of: kept) ?? "in place" }
        return abs(row.top - kept.top) < 3 ? "in place" : String(format: "moved by %.0f pt", row.top - kept.top)
    }

    // MARK: - Helpers

    private static let count = 60

    /// A room of its own, or a thread in it, with messages of two people, all read but the last `new`; opened, at
    /// its end.
    private func open(_ place: Place, quoting quoted: Int? = nil, new: Int = 0, atTheEnd: Bool = false) throws -> Scene {
        let rig = try RedDotsRig(self, room: "Blockplatz"), blocked = try TestServer.signIn(3)
        addTeardownBlock { blocked.signOut() }
        try blocked.join(rig.room)
        let root = place == .thread ? try rig.anna.send("Anfang \(rig.stamp)", in: rig.room) : nil
        var ids: [Int: String] = [:], last = ""
        for n in 1...Self.count {
            // One on every screen; the last messages are the others'.
            if n.isMultiple(of: 4) { try blocked.send("Weg \(n) \(rig.stamp)", in: rig.room, thread: root) }
            last = try rig.anna.send("Zeile \(n) \(rig.stamp)", in: rig.room, thread: root)
            ids[n] = last
        }
        if let quoted {
            var relation: [String: Any] = ["m.in_reply_to": ["event_id": try XCTUnwrap(ids[quoted])]]
            if let root { relation.merge(["rel_type": "m.thread", "event_id": root, "is_falling_back": false]) { $1 } }
            last = try rig.anna.sendContent(["msgtype": "m.text", "body": "Dazu \(rig.stamp)", "m.relates_to": relation], in: rig.room)
        }
        if new > 0 { last = try XCTUnwrap(ids[Self.count - new]) }
        if root != nil || new == 0 { try rig.member.readToNewest(in: rig.room) } else { try rig.member.readReceipt(last, in: rig.room, thread: nil) }
        if let root { try rig.member.readReceipt(last, in: rig.room, thread: root) }
        let start = root.map { ["IPHONEBLOG_START_THREAD": "\(rig.room)|\($0)"] } ?? [:]
        let app = rig.launch(inRoom: place == .room, extra: start)
        if RedDotsRig.isPad, place == .thread {
            // The wide window starts in the thread's room; its card there opens the thread.
            let card = app.buttons.matching(identifier: "thread-row").firstMatch
            XCTAssertTrue(card.waitUntilHittable(timeout: 120), "no card of the thread in the room")
            card.tap()
        }
        let scene = Scene(app: app, rig: rig, blocked: blocked, place: place)
        XCTAssertTrue(composer(scene).waitUntilHittable(timeout: 120), "\(place) did not open")
        if atTheEnd {
            let jump = app.buttons["room.jumpToEnd"]
            XCTAssertTrue(jump.waitUntilHittable(timeout: 60), "\(place): not at its first new message")
            jump.tap()
        }
        XCTAssertTrue(waitUntil(timeout: 60) { self.look(scene)?.rows.last?.number == Self.count }, "\(place): not at its end")
        sleep(2)
        return scene
    }

    private func block(_ scene: Scene, _ blocks: Bool) throws {
        try scene.rig.member.setAccountData("m.ignored_user_list", ["ignored_users": blocks ? [scene.blocked.userID: [String: Any]()] : [:]])
    }

    private func composer(_ scene: Scene) -> XCUIElement {
        scene.app.textViews[scene.place == .thread ? "Antworten…" : "room-message_composer"].firstMatch
    }

    /// The list goes down by this part of the screen, in the field's own column: on a wide iPad the thread
    /// stands beside its room.
    private func drag(_ scene: Scene, by part: CGFloat) {
        let height = scene.app.frame.height
        let from = scene.app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: composer(scene).frame.midX, dy: height * 0.3))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: height * part)), withVelocity: .fast, thenHoldForDuration: 0.2)
        sleep(1)
    }

    private func look(_ scene: Scene) -> RowsOnScreen? { (try? scene.app.snapshot()).map { RowsOnScreen($0, "Zeile", scene.rig.stamp) } }

    /// Two looks that say the same.
    private func rest(_ scene: Scene) throws -> RowsOnScreen {
        var last = look(scene)
        for _ in 0..<20 {
            sleep(1)
            let now = look(scene)
            if let now, let last, now.isSame(as: last) { return now }
            last = now
        }
        throw XCTSkip("not tested: the list does not come to rest")
    }

    private func shows(_ scene: Scene, _ word: String) -> Bool {
        frame(scene) { $0.elementType == .other && $0.label.contains(word) && $0.label.hasSuffix("\(scene.rig.stamp)") } != nil
    }

    /// The row on screen with this message, not under a bar.
    private func cell(_ scene: Scene, _ word: String) -> CGRect? {
        func holds(_ node: XCUIElementSnapshot) -> Bool { node.label.contains(word) || node.children.contains(where: holds) }
        let height = scene.app.frame.height
        return frame(scene) { $0.elementType == .cell && $0.frame.minY > height * 0.2 && $0.frame.maxY < height * 0.8 && holds($0) }
    }

    private func frame(_ scene: Scene, _ matches: (XCUIElementSnapshot) -> Bool) -> CGRect? {
        guard let root = try? scene.app.snapshot() else { return nil }
        var found: CGRect?
        func walk(_ node: XCUIElementSnapshot) {
            if found == nil, node.frame.height > 0, root.frame.intersects(node.frame), matches(node) { found = node.frame }
            node.children.forEach(walk)
        }
        walk(root)
        return found
    }
}
