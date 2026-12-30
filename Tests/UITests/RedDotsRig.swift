import XCTest

/// A room of its own and a member of its own for the red dots tests (ios#551): the shared accounts
/// carry news from every other test, which would mark "Threads" whatever the app does.
struct RedDotsRig {
    let member: TestServer
    let anna: TestServer
    let room: String
    let roomName: String
    let stamp: Int
    private let login: (name: String, password: String)

    /// The member joins an empty room in #one, so everything written after this counts as new.
    /// - Parameter isStamped: false: the name as it is, for a test of its length. Rooms of earlier runs have it too.
    init(_ test: XCTestCase, room title: String, isStamped: Bool = true) throws {
        let tester = try TestServer.signIn(1), admin = try TestServer.signIn(0)
        let anna = try TestServer.signIn(2)
        test.addTeardownBlock { [tester, admin, anna].forEach { $0.signOut() } }
        let name = "dots\(Int.random(in: 100_000..<999_999))", password = UUID().uuidString
        try admin.createUser(name, password: password, displayName: "Punkte Test")
        let member = try TestServer.signIn(user: name, password: password)
        // The app joins the shared channel by itself. An account left there pushes the people other
        // tests look for out of the ＠ list, which shows four rows (MentionHintUITests).
        test.addTeardownBlock { @MainActor in
            XCUIApplication().terminate()
            for room in (try? member.joinedRooms()) ?? [] { try? member.leave(room) }
            XCTAssertEqual(try? member.joinedRooms(), [], "the test account is still in a room")
            member.signOut()
        }

        stamp = Int(Date().timeIntervalSince1970)
        roomName = isStamped ? "\(title) \(stamp)" : title
        let space = try tester.resolve(test.env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let room = try tester.createRoom(roomName)
        // "c": right after the seeded rooms, where the hub builds the tile without scrolling.
        try tester.addChild(room, toSpace: space, order: "c\(stamp)")
        test.addTeardownBlock { try? tester.removeChild(room, fromSpace: space) }
        try anna.join(room)
        for place in [space, room] {
            try tester.invite(member.userID, to: place)
            try member.join(place)
        }
        // The start line, as another client left it: the member has used the chat before (C53).
        try member.setAccountData("de.iphoneblog.read_base", ["ts": Int(Date().timeIntervalSince1970 * 1000)])
        self.member = member
        self.anna = anna
        self.room = room
        login = (name, password)
    }

    /// Another room in #one with the member in it.
    func anotherRoom(_ test: XCTestCase, _ title: String) throws -> (id: String, name: String) {
        let tester = try TestServer.signIn(1)
        test.addTeardownBlock { tester.signOut() }
        let space = try tester.resolve(test.env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let name = "\(title) \(stamp)", room = try tester.createRoom(name)
        try tester.addChild(room, toSpace: space, order: "c\(stamp)b")
        test.addTeardownBlock { try? tester.removeChild(room, fromSpace: space) }
        try anna.join(room)
        try tester.invite(member.userID, to: room)
        try member.join(room)
        return (room, name)
    }

    /// The room is no longer one of #one's: taken out of the space, as when a room leaves #one.
    /// A #one room the member leaves is joined again at the app's next start (ChatSession joins
    /// every room of the space), so a room the member has left for good is one of these.
    func dropFromOne(_ test: XCTestCase, _ room: String) throws {
        let tester = try TestServer.signIn(1)
        defer { tester.signOut() }
        let space = try tester.resolve(test.env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        try tester.removeChild(room, fromSpace: space)
    }

    /// Signed in as the member; `inRoom`: in the room, else where the rooms are listed.
    /// `through`: the proxy the test can cut. `extra` wins over the rest.
    func launch(inRoom: Bool = false, through proxy: CuttableProxy? = nil, extra: [String: String] = [:],
                arguments: [String] = []) -> XCUIApplication {
        var place = ["IPHONEBLOG_START_TAB": "chat"]
        if inRoom { place["IPHONEBLOG_START_ROOM"] = room } else if !Self.isPad { place["IPHONEBLOG_START_HUB"] = "1" }
        place["IPHONEBLOG_DEV_USER"] = login.name
        place["IPHONEBLOG_DEV_PASSWORD"] = login.password
        // Tests open rooms at the end unless they ask for the read position.
        place["IPHONEBLOG_READ_START"] = "1"
        if let proxy { place["IPHONEBLOG_HOMESERVER"] = proxy.url }
        let app = TestApp.launch(place.merging(extra) { $1 }, arguments: TestApp.german + arguments, fresh: true)
        if !inRoom, extra.isEmpty { showRooms(app) }
        return app
    }

    /// The iPhone's tiles lie under the cover flow, out of the tree until scrolled to.
    func showRooms(_ app: XCUIApplication) {
        guard !Self.isPad else { return }
        // Without a video sign-in there is no cover flow, and the tiles are on screen at once.
        let room = roomEntry(app), flow = app.descendants(matching: .any)["one.coverflow"].firstMatch
        // `for … where` would go on asking after the answer: 120 looks, ten minutes on a slow Mac.
        for _ in 0..<120 {
            if room.exists || flow.exists { break }
            sleep(1)
        }
        for _ in 0..<6 {
            if room.waitForExistence(timeout: 5) { break }
            app.swipeUp()
        }
    }

    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// The same account signed in anew, as a second device: only what the server has counts there.
    func secondDevice(_ test: XCTestCase) throws -> TestServer {
        let device = try TestServer.signIn(user: login.name, password: login.password)
        test.addTeardownBlock { device.signOut() }
        return device
    }

    // MARK: Marks

    /// The room where the rooms are listed: the hub's tile, on the iPad the Foyer's row.
    func roomEntry(_ app: XCUIApplication, _ name: String? = nil) -> XCUIElement {
        app.descendants(matching: .any)[(Self.isPad ? "foyer.room." : "one.room.") + (name ?? roomName)].firstMatch
    }

    /// "Threads": the hub's tile, on the iPad the tab.
    func threadsEntry(_ app: XCUIApplication) -> XCUIElement {
        Self.isPad ? app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Threads'")).firstMatch : app.buttons["one.threads"]
    }

    /// What VoiceOver reads for the entry says that there is something new, in today's words or
    /// the case table's ("neu", C52).
    static func isMarked(_ entry: XCUIElement) -> Bool {
        guard entry.exists else { return false }
        let spoken = entry.label + ", " + (entry.value as? String ?? "")
        return [", neu", "ungelesen", "neuen Antworten", "Erwähnung", "neue Beiträge", "neuer Beitrag"].contains { spoken.contains($0) }
    }

    /// Listed, and without a mark: an entry that is not there is no proof.
    static func isClear(_ entry: XCUIElement) -> Bool { entry.exists && !isMarked(entry) }

    // MARK: On the server

    /// The member's receipts cover the event, as every client reads them.
    func isRead(_ event: String, root: String? = nil) -> Bool {
        (try? member.receiptsCover(event, in: room, thread: root)) == true
    }

    /// They do not. A request that fails is neither.
    func isNew(_ event: String, root: String? = nil) -> Bool {
        (try? member.receiptsCover(event, in: room, thread: root)) == false
    }

    // MARK: Posts on screen

    /// The post whose text contains `text`, between the bars.
    static func isOnScreen(_ text: String, _ app: XCUIApplication) -> Bool { frame(text, app) != nil }

    /// Its frame. From one snapshot of the app: a query per element takes seconds each.
    static func frame(_ text: String, _ app: XCUIApplication, from minX: CGFloat = 0) -> CGRect? {
        guard let root = try? app.snapshot() else { return nil }
        let window = app.windows.firstMatch.frame
        var found: CGRect?
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType == .other, node.label.contains(text), node.frame.minX >= minX,
               node.frame.minY > window.minY + 100, node.frame.maxY < window.maxY - 80,
               found.map({ node.frame.height < $0.height }) ?? true { found = node.frame }
            node.children.forEach(walk)
        }
        walk(root)
        return found
    }
}
