import XCTest
@testable import iphoneblog

/// Where each place in the chat lands, by where it was opened from and by layout: the table at
/// `Router.open(_:from:)` (ios#391). These passed against the seven `open…` functions it
/// replaced, through a shim, before the refactor, so it moves no screen. RouterTests holds the
/// older cases.
@MainActor
final class RouterPlacesTests: XCTestCase {
    private let thread = Router.ThreadRoute(roomID: "!a", rootEventID: "$r")

    private func router(tab: Router.Tab = .me, wide: Bool = false) -> Router {
        let router = Router()
        router.reset()
        router.blogRoomID = "!blog"
        router.isMember = true
        router.wide = wide
        router.tab = tab
        return router
    }

    // MARK: iPhone: a tap on the screen

    /// A room link or a message tapped while "Für dich" is in front opens in #one, not on top of
    /// "Für dich": only a row of the list stacks a room or a message there.
    func testARoomOrMessageFromALinkInFuerDichOpensInOne() {
        let r = router(tab: .forYou)
        r.open(.room("!a"))
        XCTAssertEqual(r.tab, .chat)
        XCTAssertEqual(r.places.chatPath, [.chat])
        XCTAssertEqual(r.places.forYouPath, [])
        XCTAssertEqual(r.currentRoomID, "!a")

        r.tab = .forYou
        r.open(.message(roomID: "!b", eventID: "$m"))
        XCTAssertEqual(r.tab, .chat)
        XCTAssertEqual(r.places.chatPath, [.chat])
        XCTAssertEqual(r.currentRoomID, "!b")
        XCTAssertEqual(r.places.forYouPath, [])
    }

    /// The Blog room has no room screen: a room or message in it opens the Blog tab at its list,
    /// from a link or from a row of "Für dich" alike.
    func testTheBlogRoomOpensTheBlogTab() {
        let r = router(tab: .chat)
        r.places.blogPath = [.thread(rootEventID: "$old")]
        r.open(.room("!blog"))
        XCTAssertEqual(r.tab, .blog)
        XCTAssertEqual(r.places.blogPath, [])

        r.tab = .forYou
        r.places.blogPath = [.thread(rootEventID: "$old")]
        r.open(.room("!blog"), from: .forYou)
        XCTAssertEqual(r.tab, .blog)
        XCTAssertEqual(r.places.blogPath, [])
        XCTAssertEqual(r.places.forYouPath, [])

        r.tab = .forYou
        r.open(.message(roomID: "!blog", eventID: "$m"), from: .forYou)
        XCTAssertEqual(r.tab, .blog, "a Blog room mention stacked on Für dich")
        XCTAssertEqual(r.places.forYouPath, [])
    }

    /// A "Für dich" row opened while another tab is in front (a test, a late tap) opens in its
    /// own tab, as a link would.
    func testAFuerDichRowElsewhereOpensInItsOwnTab() {
        let r = router(tab: .me)
        r.open(.room("!a"), from: .forYou)
        XCTAssertEqual(r.tab, .chat)
        XCTAssertEqual(r.places.chatPath, [.chat])
        XCTAssertEqual(r.places.forYouPath, [])
    }

    /// An article's discussion from a search hit or a mention outside "Für dich": the Blog tab,
    /// with only the discussion on its stack.
    func testADiscussionOpensInTheBlogTab() {
        let r = router(tab: .search)
        r.places.blogPath = [.thread(rootEventID: "$old"), .thread(rootEventID: "$older")]
        r.open(.discussion(rootEventID: "$d"))
        XCTAssertEqual(r.tab, .blog)
        XCTAssertEqual(r.places.blogPath, [.thread(rootEventID: "$d")])
    }

    /// A thread tapped over a search in #one goes on top of the search, so back returns to the
    /// hits; with the room under it, a new thread replaces the stack over the room.
    func testAThreadOverASearchGoesOnTop() {
        let r = router(tab: .chat)
        r.openSearch(in: ["!a"], current: "!a")
        XCTAssertEqual(r.places.chatPath, [.search(["!a"], current: "!a")])
        r.open(.thread(thread))
        XCTAssertEqual(r.places.chatPath, [.search(["!a"], current: "!a"), .thread(thread)])

        r.places.chatPath = [.chat, .thread(.init(roomID: "!a", rootEventID: "$other"))]
        r.open(.thread(thread))
        XCTAssertEqual(r.places.chatPath, [.chat, .thread(thread)], "a thread over a thread")
    }

    /// A message opens its room in #one and asks the room screen to scroll to it.
    func testAMessageOpensItsRoom() {
        let r = router(tab: .search)
        r.open(.message(roomID: "!a", eventID: "$m"))
        XCTAssertEqual(r.tab, .chat)
        XCTAssertEqual(r.places.chatPath, [.chat])
        XCTAssertEqual(r.currentRoomID, "!a")
    }

    /// A search hit's chat targets land as the same places do.
    func testSearchTargetsLandAsTheirPlaces() {
        let r = router(tab: .search)
        r.open(hit: .thread(roomID: "!a", rootEventID: "$r"))
        XCTAssertEqual(r.tab, .chat)
        XCTAssertEqual(r.places.chatPath, [.chat, .thread(thread)])

        r.tab = .search
        r.open(hit: .discussion(rootEventID: "$d"))
        XCTAssertEqual(r.tab, .blog)
        XCTAssertEqual(r.places.blogPath, [.thread(rootEventID: "$d")])

        r.tab = .search
        r.open(hit: .message(roomID: "!b", eventID: "$m"))
        XCTAssertEqual(r.tab, .chat)
        XCTAssertEqual(r.places.chatPath, [.chat])
        XCTAssertEqual(r.currentRoomID, "!b")
    }

    /// A push opens the place's own tab whatever is in front, "Für dich" included.
    func testAPushOpensThePlacesOwnTab() {
        let r = router(tab: .forYou)
        r.open(.room("!a"), from: .outside)
        XCTAssertEqual(r.tab, .chat)
        XCTAssertEqual(r.places.chatPath, [.chat])
        XCTAssertEqual(r.places.forYouPath, [])
    }

    // MARK: The wide layout (iPad)

    /// Wide, a room or a thread from anywhere but its own list lands in the Foyer: the room
    /// chosen in the sidebar, a thread over it, or in the column beside it when there is room.
    func testWideRoomsAndThreadsLandInTheFoyer() {
        let r = router(tab: .blog, wide: true)
        r.open(.room("!a"))
        XCTAssertEqual(r.tab, .foyer)
        XCTAssertEqual(r.places.foyerSelection, .room("!a"))
        XCTAssertEqual(r.places.foyerPath, [])
        XCTAssertEqual(r.currentRoomID, "!a")

        r.tab = .mediathek
        r.open(.thread(thread))
        XCTAssertEqual(r.tab, .foyer)
        XCTAssertEqual(r.places.foyerPath, [.thread(thread)])
        XCTAssertNil(r.places.foyerThread)

        r.foyerThreadColumn = true
        r.tab = .mediathek
        r.open(.thread(thread))
        XCTAssertEqual(r.places.foyerPath, [])
        XCTAssertEqual(r.places.foyerThread, thread)

        r.tab = .mediathek
        r.open(.message(roomID: "!b", eventID: "$m"))
        XCTAssertEqual(r.tab, .foyer)
        XCTAssertEqual(r.places.foyerSelection, .room("!b"))
        XCTAssertNil(r.places.foyerThread, "the last room's thread stayed in the column")
    }

    /// Wide, a push opens the Foyer even from the Threads tab, where a tap would open the thread
    /// beside the list.
    func testWidePushFromTheThreadsTabOpensTheFoyer() {
        let r = router(tab: .threads, wide: true)
        r.open(.thread(thread), from: .outside)
        XCTAssertEqual(r.tab, .foyer)
        XCTAssertEqual(r.places.foyerPath, [.thread(thread)])
        XCTAssertNil(r.places.threadsSelection)

        r.tab = .threads
        r.open(.thread(thread))
        XCTAssertEqual(r.tab, .threads)
        XCTAssertEqual(r.places.threadsSelection, thread)
    }

    /// Wide, inside the Foyer a thread goes over the open room, or into the column beside it.
    func testWideThreadInTheFoyerStaysInTheFoyer() {
        let r = router(tab: .foyer, wide: true)
        r.places.foyerSelection = .room("!z")
        r.open(.thread(thread))
        XCTAssertEqual(r.places.foyerPath, [.thread(thread)])
        XCTAssertEqual(r.places.foyerSelection, .room("!z"), "the Foyer switched rooms")
        r.foyerThreadColumn = true
        r.open(.thread(.init(roomID: "!a", rootEventID: "$s")))
        XCTAssertEqual(r.places.foyerThread, .init(roomID: "!a", rootEventID: "$s"))
        XCTAssertEqual(r.places.foyerPath, [.thread(thread)])
    }

    /// Wide, a Blog-room thread is the article's discussion in the Blog tab, from the Foyer too.
    func testWideBlogThreadOpensTheBlogTab() {
        let r = router(tab: .foyer, wide: true)
        r.open(.thread(.init(roomID: "!blog", rootEventID: "$d")))
        XCTAssertEqual(r.tab, .blog)
        XCTAssertEqual(r.places.blogPath, [.thread(rootEventID: "$d")])
        XCTAssertEqual(r.places.foyerPath, [])
    }

    /// Wide, "Für dich" shows what a row opened beside the list: one place, replaced by the next.
    func testWideFuerDichReplacesWhatIsOpen() {
        let r = router(tab: .forYou, wide: true)
        r.open(.thread(thread), from: .forYou)
        r.open(.room("!b"), from: .forYou)
        XCTAssertEqual(r.places.forYouPath, [.room("!b")])
        XCTAssertEqual(r.tab, .forYou)
    }

    /// Wide, the hub's ways in: Chat lands in the Foyer, the Threads list is its own tab, a search
    /// from the Foyer goes over its room.
    func testWideHubEntries() {
        let r = router(tab: .mediathek, wide: true)
        r.openChat(roomID: "!a")
        XCTAssertEqual(r.tab, .foyer)
        XCTAssertEqual(r.places.foyerSelection, .room("!a"))
        XCTAssertEqual(r.places.chatPath, [])

        r.openSearch(in: ["!a"])
        XCTAssertEqual(r.places.foyerPath, [.search(["!a"], current: nil)])
        XCTAssertEqual(r.places.chatPath, [])

        r.openThreadsList()
        XCTAssertEqual(r.tab, .threads)
        XCTAssertEqual(r.places.chatPath, [])

        r.tab = .mediathek
        r.openVideosList()
        XCTAssertEqual(r.places.mediathekPath, [.videos])
        XCTAssertEqual(r.places.chatPath, [])
    }

    // MARK: All places at once

    /// A thread opened on a reply moves to its root wherever it is open.
    func testCorrectThreadReachesEveryPlace() {
        let r = router(tab: .threads, wide: true)
        let wrong = Router.ThreadRoute(roomID: "!a", rootEventID: "$reply")
        let right = Router.ThreadRoute(roomID: "!a", rootEventID: "$root")
        r.places.chatPath = [.chat, .thread(wrong)]
        r.places.foyerPath = [.thread(wrong)]
        r.places.threadsPath = [.thread(wrong)]
        r.places.threadsSelection = wrong
        r.places.foyerThread = wrong
        r.places.forYouPath = [.thread(wrong)]
        r.correctThread(roomID: "!a", from: "$reply", to: "$root")
        XCTAssertEqual(r.places.chatPath, [.chat, .thread(right)])
        XCTAssertEqual(r.places.foyerPath, [.thread(right)])
        XCTAssertEqual(r.places.threadsPath, [.thread(right)])
        XCTAssertEqual(r.places.threadsSelection, right)
        XCTAssertEqual(r.places.foyerThread, right)
        XCTAssertEqual(r.places.forYouPath, [.thread(right)])
    }

    // MARK: The Foyer's last room (ios#592)

    private func rooms(_ ids: String...) -> [ChatSession.OneRoom] {
        ids.map { ChatSession.OneRoom(id: $0, name: $0, topic: nil, locked: $0.hasPrefix("!locked")) }
    }

    /// A tap in the sidebar opens the room from the top, is the last room from then on, and counts
    /// as on screen in the Foyer only: what is read and which pushes stay quiet do not change.
    func testARoomTappedInTheFoyerIsTheLastRoom() {
        let r = router(tab: .foyer, wide: true)
        r.currentRoomID = "!a"
        r.places.foyerPath = [.thread(thread)]
        r.chooseInFoyer(.room("!b"))
        XCTAssertEqual(r.places.foyerSelection, .room("!b"))
        XCTAssertEqual(r.places.foyerPath, [])
        XCTAssertEqual(Router().currentRoomID, "!b", "the tapped room is not kept for the next launch")
        XCTAssertTrue(r.isOnScreen(roomID: "!b", threadRootEventID: nil))
        XCTAssertFalse(r.isOnScreen(roomID: "!a", threadRootEventID: nil))
        r.tab = .mediathek
        XCTAssertFalse(r.isOnScreen(roomID: "!b", threadRootEventID: nil), "read while another tab is in front")
        // The sidebar cleared (the List may set nil): the last room stays kept.
        r.chooseInFoyer(nil)
        XCTAssertEqual(r.currentRoomID, "!b")
    }

    func testTheFoyerOpensTheLastRoomElseTheFirstOpenOne() {
        let r = router(tab: .foyer, wide: true)
        r.openFirstFoyerRoom(in: [])
        XCTAssertNil(r.places.foyerSelection)
        r.openFirstFoyerRoom(in: rooms("!locked", "!a", "!b"))
        XCTAssertEqual(r.places.foyerSelection, .room("!a"))
        XCTAssertNil(r.places.foyerStandIn, "without a last room nothing is waited for")
        r.places = Router.Places()
        r.currentRoomID = "!b"
        r.openFirstFoyerRoom(in: rooms("!locked", "!a", "!b"))
        XCTAssertEqual(r.places.foyerSelection, .room("!b"))
    }

    /// The last room comes with a later list: the Foyer moves to it once.
    func testTheFoyerMovesToALastRoomThatComesLater() {
        let r = router(tab: .foyer, wide: true)
        r.currentRoomID = "!late"
        r.openFirstFoyerRoom(in: rooms("!a", "!b"))
        XCTAssertEqual(r.places.foyerSelection, .room("!a"))
        XCTAssertEqual(r.currentRoomID, "!late", "the stand-in replaced the last room")
        r.openFirstFoyerRoom(in: rooms("!a", "!b", "!c"))
        XCTAssertEqual(r.places.foyerSelection, .room("!a"))
        r.openFirstFoyerRoom(in: rooms("!a", "!b", "!late"))
        XCTAssertEqual(r.places.foyerSelection, .room("!late"))
        XCTAssertNil(r.places.foyerStandIn)
    }

    /// Never away from what the reader chose: a tap on a room, the stand-in's own row included, or
    /// a thread opened over or beside it.
    func testTheFoyerStaysWhereTheReaderWent() {
        let steps: [(Router) -> Void] = [
            { $0.chooseInFoyer(.room("!b")) },
            { $0.chooseInFoyer(.room("!a")) },
            { $0.places.foyerPath = [.thread(self.thread)] },
            { $0.places.foyerThread = self.thread },
            { $0.open(.room("!b")) },
        ]
        for (index, step) in steps.enumerated() {
            let r = router(tab: .foyer, wide: true)
            r.currentRoomID = "!late"
            r.openFirstFoyerRoom(in: rooms("!a", "!b"))
            step(r)
            let chosen = r.places.foyerSelection
            r.openFirstFoyerRoom(in: rooms("!a", "!b", "!late"))
            XCTAssertEqual(r.places.foyerSelection, chosen, "step \(index)")
        }
    }

    /// Signing out clears every stack and selection, the iPhone's too.
    func testResetClearsEveryPlace() {
        let r = router(tab: .forYou)
        r.places.forYouPath = [.room("!a")]
        r.places.blogPath = [.thread(rootEventID: "$d")]
        r.places.searchPath = [.post(URL(string: "https://beta.iphoneblog.de/a/")!)]
        r.places.mePath = [.about]
        r.places.chatPath = [.chat]
        r.currentRoomID = "!a"
        r.reset()
        XCTAssertEqual(r.places, Router.Places())
        XCTAssertNil(r.currentRoomID)
    }

    #if DEBUG
    /// A UI test's start link clears the wide layout's stacks too, as a launch would: before
    /// ios#391 it missed the Foyer, Threads and Mediathek, so an iPad test could start on the last
    /// test's room or thread. The room last read stays, as across a launch.
    func testStartLinkClearsEveryPlace() {
        let r = router(tab: .foyer, wide: true)
        r.places.foyerSelection = .room("!a")
        r.places.foyerPath = [.thread(thread)]
        r.places.foyerThread = thread
        r.places.threadsSelection = thread
        r.places.mediathekPath = [.videos]
        r.currentRoomID = "!a"
        r.applyStart(["IPHONEBLOG_START_TAB": "mediathek"])
        XCTAssertEqual(r.places, Router.Places())
        XCTAssertEqual(r.tab, .mediathek)
        XCTAssertEqual(r.currentRoomID, "!a")
    }
    #endif
}
