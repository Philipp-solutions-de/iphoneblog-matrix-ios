import XCTest
@testable import iphoneblog

@MainActor
final class RouterTests: XCTestCase {
    /// Never more than 5 tabs, the search included: a sixth would go behind "Mehr" (Thorsten,
    /// 2026-12-06: "Max 5, drop a tab"). Fails with the compiler flag TWO on: when "two" comes
    /// back, Thorsten decides which tab gives way.
    func testNeverMoreThanFiveTabs() {
        XCTAssertLessThanOrEqual(Router.Tab.allCases.filter { !Router.wideTabs.contains($0) }.count, 5, "a sixth tab goes behind \"Mehr\" (the wide tabs are iPad only)")
    }

    /// The app opens on the Blog tab, signed in or not.
    func testStartsOnBlog() {
        XCTAssertEqual(Router().tab, .blog)
    }

    /// The selected Blog tab tapped again on the iPad's wide layout: out of a discussion, then
    /// to the Blog list (ios#371). On the iPhone it changes nothing.
    func testBlogTabTappedAgainLeadsBackOnlyWhenWide() {
        let router = Router()
        var homes = 0
        router.blogHome = { homes += 1 }
        router.tab = .blog
        router.places.blogPath = [.article(URL(string: "https://beta.iphoneblog.de/a/")!)]
        router.select(.blog)
        XCTAssertEqual(router.places.blogPath.count, 1, "the iPhone's Blog tab popped the discussion")
        XCTAssertEqual(homes, 0, "the iPhone's Blog tab went home")
        router.wide = true
        router.tab = .blog
        router.select(.blog)
        XCTAssertEqual(router.places.blogPath, [], "the discussion stays open")
        XCTAssertEqual(homes, 0, "home before the discussion closed")
        router.select(.blog)
        XCTAssertEqual(homes, 1, "the Blog page did not go to its start")
        router.select(.threads)
        router.select(.blog)
        XCTAssertEqual(homes, 1, "switching to the Blog tab went home")
        XCTAssertEqual(router.tab, .blog)
    }

    /// A thread opens over Chat in #one, from any tab but "Für dich", so back leads into the
    /// room under the room bar, and back again to the hub.
    func testOpenThreadPutsItOverItsRoom() {
        let router = Router()
        router.tab = .me
        router.open(.thread(.init(roomID: "!a", rootEventID: "$root")))
        XCTAssertEqual(router.tab, .chat)
        XCTAssertEqual(router.places.chatPath, [.chat, .thread(Router.ThreadRoute(roomID: "!a", rootEventID: "$root"))])
        XCTAssertEqual(router.selectedRoomID, "!a")
    }

    /// From "Für dich" the thread goes on top of it, so back returns to "Für dich", not into the
    /// room (Thorsten, 2026-12-06). Its read receipts count it on screen there; a push still
    /// opens the chat tab.
    func testThreadFromFuerDichStaysInFuerDich() {
        let router = Router()
        router.tab = .forYou
        let roomBefore = router.currentRoomID
        router.open(.thread(.init(roomID: "!a", rootEventID: "$root")))
        XCTAssertEqual(router.tab, .forYou)
        XCTAssertEqual(router.places.forYouPath, [.thread(.init(roomID: "!a", rootEventID: "$root"))])
        XCTAssertEqual(router.places.chatPath, [])
        XCTAssertEqual(router.currentRoomID, roomBefore, "#one's room changed")
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: "$root"))
        XCTAssertFalse(router.isOnScreen(roomID: "!a", threadRootEventID: nil))

        router.correctThread(roomID: "!a", from: "$root", to: "$real")
        XCTAssertEqual(router.places.forYouPath, [.thread(.init(roomID: "!a", rootEventID: "$real"))])

        router.places.forYouPath = []
        router.open(.thread(.init(roomID: "!a", rootEventID: "$root")), from: .outside)
        XCTAssertEqual(router.tab, .chat)
        XCTAssertEqual(router.places.forYouPath, [])
    }

    /// Everything a "Für dich" row opens goes on top of the list, so back returns to it (issue
    /// 214): a thread in the Blog room as its discussion, a room message as the room at that
    /// message, a room as it was left. Each counts as on screen for read receipts there.
    func testEverythingFromFuerDichStaysInFuerDich() {
        let router = Router()
        router.blogRoomID = "!blog"
        router.tab = .forYou

        router.open(.thread(.init(roomID: "!blog", rootEventID: "$article")))
        XCTAssertEqual(router.places.forYouPath, [.discussion(rootEventID: "$article")])
        XCTAssertTrue(router.isOnScreen(roomID: "!blog", threadRootEventID: "$article"))

        router.places.forYouPath = []
        router.open(mention("$d", place: .discussion(rootEventID: "$article", title: nil)).chatPlace, from: .forYou)
        XCTAssertEqual(router.places.forYouPath, [.discussion(rootEventID: "$article")])

        router.places.forYouPath = []
        router.open(mention("$m", place: .channel(roomID: "!a", threadRoot: nil, name: nil)).chatPlace, from: .forYou)
        XCTAssertEqual(router.places.forYouPath, [.message(roomID: "!a", eventID: "$m")])
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: nil))
        XCTAssertFalse(router.isOnScreen(roomID: "!a", threadRootEventID: "$m"))

        router.places.forYouPath = []
        router.open(mention("$r", place: .room(roomID: "!b", name: nil)).chatPlace, from: .forYou)
        XCTAssertEqual(router.places.forYouPath, [.message(roomID: "!b", eventID: "$r")])

        router.places.forYouPath = []
        router.open(.room("!a"), from: .forYou)
        XCTAssertEqual(router.places.forYouPath, [.room("!a")])
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: nil))

        XCTAssertEqual(router.tab, .forYou)
        XCTAssertEqual(router.places.chatPath, [])
        XCTAssertEqual(router.places.blogPath, [])
    }

    /// Outside "Für dich" the same places open in their own tabs, as before.
    func testMentionsElsewhereOpenTheirOwnTab() {
        let router = Router()
        router.blogRoomID = "!blog"
        router.tab = .search
        router.open(mention("$d", place: .discussion(rootEventID: "$article", title: nil)).chatPlace, from: .forYou)
        XCTAssertEqual(router.tab, .blog)
        XCTAssertEqual(router.places.blogPath, [.thread(rootEventID: "$article")])

        router.tab = .forYou
        router.open(.thread(.init(roomID: "!blog", rootEventID: "$article")), from: .outside)
        XCTAssertEqual(router.tab, .blog)
        XCTAssertEqual(router.places.forYouPath, [])
    }

    private func mention(_ id: String, place: MentionsModel.Mention.Place) -> MentionsModel.Mention {
        let room: String = switch place {
        case .channel(let roomID, _, _), .room(let roomID, _): roomID
        case .discussion: "!blog"
        }
        return MentionsModel.Mention(id: id, roomID: room, place: place, senderID: "@a:x", senderName: "A",
                                     body: "hallo", date: Date(), threadRoot: nil, unread: true)
    }

    /// A room opens in Chat, under the room bar, and is remembered as the last room read.
    func testOpenRoomBecomesTheCurrentRoom() {
        let router = Router()
        router.openThreadsList()
        router.open(.room("!b"))
        XCTAssertEqual(router.places.chatPath, [.chat])
        XCTAssertEqual(router.currentRoomID, "!b")
        XCTAssertEqual(Router().currentRoomID, "!b", "the last room read is not remembered")
    }

    /// From the Threads list or a search, a thread goes on top, so back returns there.
    func testThreadFromTheThreadsListGoesOnTop() {
        let router = Router()
        router.openThreadsList()
        router.open(.thread(.init(roomID: "!b", rootEventID: "$r")))
        XCTAssertEqual(router.places.chatPath, [.threads, .thread(.init(roomID: "!b", rootEventID: "$r"))])
    }

    /// An article's discussion from #one's Threads list goes on top of the list, in #one, so back
    /// returns to the Threads overview, not to the Blog (#468); it is on screen for receipts.
    func testArticleDiscussionFromTheThreadsListGoesOnTop() {
        let router = Router()
        router.blogRoomID = "!blog"
        router.tab = .chat
        router.openThreadsList()
        router.open(.thread(.init(roomID: "!blog", rootEventID: "$article")))
        XCTAssertEqual(router.tab, .chat)
        XCTAssertEqual(router.places.chatPath, [.threads, .discussion(rootEventID: "$article")])
        XCTAssertEqual(router.places.blogPath, [])
        XCTAssertTrue(router.isOnScreen(roomID: "!blog", threadRootEventID: "$article"))
        // Back: the list again.
        router.places.chatPath.removeLast()
        XCTAssertEqual(router.places.chatPath, [.threads])
    }

    /// Anywhere else, and from a push, an article's discussion still opens in the Blog tab.
    func testArticleDiscussionElsewhereOpensTheBlogTab() {
        let router = Router()
        router.blogRoomID = "!blog"
        router.tab = .chat
        router.places.chatPath = [.chat]
        router.open(.thread(.init(roomID: "!blog", rootEventID: "$article")))
        XCTAssertEqual(router.tab, .blog)
        XCTAssertEqual(router.places.blogPath, [.thread(rootEventID: "$article")])

        router.tab = .chat
        router.places.chatPath = [.threads]
        router.places.blogPath = []
        router.open(.thread(.init(roomID: "!blog", rootEventID: "$article")), from: .outside)
        XCTAssertEqual(router.tab, .blog)
        XCTAssertEqual(router.places.chatPath, [.threads])
    }

    /// A thread opened on a reply moves to its real root, in place, and the receipts' screen
    /// check then matches the root (ResolvedThreadScreen).
    func testCorrectThreadMovesTheRouteToItsRoot() {
        let router = Router()
        router.open(.thread(.init(roomID: "!a", rootEventID: "$reply")))
        router.correctThread(roomID: "!a", from: "$reply", to: "$root")
        XCTAssertEqual(router.places.chatPath, [.chat, .thread(.init(roomID: "!a", rootEventID: "$root"))])
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: "$root"))
        XCTAssertFalse(router.isOnScreen(roomID: "!a", threadRootEventID: "$reply"))
    }

    /// ios#377: on a wide iPad the Foyer shows a thread in a column beside its room. Both are on
    /// screen, so both send receipts; before, the thread stayed "neu" here and on the web.
    func testAThreadInTheFoyerColumnIsOnScreen() {
        let router = Router()
        router.foyerThreadColumn = true
        router.places.foyerSelection = .room("!a")
        router.tab = .foyer
        router.open(.thread(.init(roomID: "!a", rootEventID: "$r")))
        XCTAssertEqual(router.places.foyerThread, Router.ThreadRoute(roomID: "!a", rootEventID: "$r"))
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: "$r"))
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: nil), "the room beside it too")
        XCTAssertFalse(router.isOnScreen(roomID: "!a", threadRootEventID: "$other"))
        router.correctThread(roomID: "!a", from: "$r", to: "$root")
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: "$root"), "correctThread moves the column")
        XCTAssertFalse(router.isOnScreen(roomID: "!a", threadRootEventID: "$r"))
        router.tab = .me
        XCTAssertFalse(router.isOnScreen(roomID: "!a", threadRootEventID: "$root"), "another tab in front")
    }

    /// The hub is no timeline: nothing on it sends a receipt; Chat on top is the room on screen.
    func testHubSendsNoReceiptChatDoes() {
        let router = Router()
        router.tab = .chat
        router.currentRoomID = "!a"
        router.places.chatPath = []
        XCTAssertFalse(router.isOnScreen(roomID: "!a", threadRootEventID: nil), "the hub counts as the room")
        router.openChat()
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: nil))
        router.openChat(roomID: "!b")
        XCTAssertEqual(router.currentRoomID, "!b")
        XCTAssertEqual(router.places.chatPath, [.chat])
    }

    /// A push or link into an article thread opens it in the Blog tab, not in #one-Chat (from
    /// "Für dich" a row's discussion stays there: testEverythingFromFuerDichStaysInFuerDich).
    func testBlogThreadOpensInBlogTab() {
        let router = Router()
        router.blogRoomID = "!blog"
        router.tab = .chat
        let roomBefore = router.currentRoomID
        router.open(.thread(.init(roomID: "!blog", rootEventID: "$article")))
        XCTAssertEqual(router.tab, .blog)
        XCTAssertEqual(router.places.blogPath, [.thread(rootEventID: "$article")])
        XCTAssertEqual(router.places.chatPath, [])
        XCTAssertEqual(router.currentRoomID, roomBefore, "#one changed for a Blog thread")
    }

    /// Signing out leaves the Blog tab, readable, and nothing of the account.
    func testResetAfterSignOut() {
        let router = Router()
        router.blogRoomID = "!blog"
        router.open(.room("!a"))
        router.reset()
        XCTAssertEqual(router.tab, .blog)
        XCTAssertTrue(router.places.chatPath.isEmpty)
        XCTAssertNil(router.blogRoomID)
    }

    /// Signing out on an iPad leaves nothing of the wide layout either: the next account would
    /// start on the last one's open room and thread (#380).
    func testResetAfterSignOutClearsTheWideLayout() {
        let router = Router()
        let thread = Router.ThreadRoute(roomID: "!a", rootEventID: "$r")
        router.places.foyerSelection = .room("!a")
        router.places.foyerPath = [.thread(thread)]
        router.places.foyerThread = thread
        router.places.threadsSelection = thread
        router.places.threadsPath = [.thread(thread)]
        router.places.mediathekPath = [.videos]
        router.showMe = true
        router.reset()
        XCTAssertNil(router.places.foyerSelection, "the last account's room is still chosen in the Foyer")
        XCTAssertTrue(router.places.foyerPath.isEmpty)
        XCTAssertNil(router.places.foyerThread)
        XCTAssertNil(router.places.threadsSelection, "the last account's thread is still open in Threads")
        XCTAssertTrue(router.places.threadsPath.isEmpty)
        XCTAssertTrue(router.places.mediathekPath.isEmpty)
        XCTAssertFalse(router.showMe, "the Ich sheet is still up")
    }

    /// Only the timeline on top of the visible tab reads (sends receipts).
    func testOnlyTheTimelineOnTopIsOnScreen() {
        let router = Router()
        router.open(.room("!a"))
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: nil))
        XCTAssertFalse(router.isOnScreen(roomID: "!b", threadRootEventID: nil))
        router.open(.thread(.init(roomID: "!a", rootEventID: "$r")))
        XCTAssertFalse(router.isOnScreen(roomID: "!a", threadRootEventID: nil), "the room under the thread is not on screen")
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: "$r"))
        router.tab = .me
        XCTAssertFalse(router.isOnScreen(roomID: "!a", threadRootEventID: "$r"), "a timeline behind another tab is not on screen")
    }

    /// A UI test's start link names the same start place as the launch environment.
    func testStartLinkReadsAsTheLaunchEnvironment() throws {
        var link = URLComponents(string: "de.iphoneblog.chat://iphoneblog-ui-test-start")!
        link.queryItems = [.init(name: "tab", value: "chat"), .init(name: "thread", value: "!r:x|$root")]
        XCTAssertEqual(TestStart.environment(try XCTUnwrap(link.url)),
                       ["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "!r:x|$root"])
        XCTAssertNil(TestStart.environment(URL(string: "de.iphoneblog.chat:/oauth/callback?code=1")!))
    }

    /// A start link clears what the last test left open and lands where a launch would.
    func testStartLinkClearsTheLastTestsScreens() {
        let router = Router()
        router.tab = .search
        router.profile = .init(userID: "@a:x", shareNow: false)
        router.places.blogPath = [.thread(rootEventID: "$a")]
        router.applyStart(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_THREAD": "!r:x|$root"])
        XCTAssertEqual(router.tab, .chat)
        XCTAssertNil(router.profile)
        XCTAssertEqual(router.places.blogPath, [])
        XCTAssertEqual(router.currentRoomID, "!r:x")
        XCTAssertEqual(router.places.chatPath, [.chat, .thread(.init(roomID: "!r:x", rootEventID: "$root"))])
        router.applyStart(["IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1"])
        XCTAssertEqual(router.places.chatPath, [])
    }

    // MARK: Ich › Chat-Ansicht (#two)

    #if !TWO
    /// Without the flag `TWO` the app is #one alone: Element everywhere, even with an "Eigen"
    /// stored by an earlier TestFlight build, and a push, a link or Für dich opens in "one".
    func testWithoutTheFlagEverythingOpensInOne() {
        let key = "chat.views"
        let before = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        UserDefaults.standard.set("own", forKey: key)
        XCTAssertTrue(ChatScreens.current === ChatScreens.element)
        XCTAssertEqual(ChatScreens.all.count, 1)
        let router = Router()
        router.isMember = true
        router.tab = .forYou
        router.open(.thread(.init(roomID: "!a", rootEventID: "$root")), from: .outside)
        XCTAssertEqual(router.tab, .chat)
        XCTAssertEqual(router.places.chatPath, [.chat, .thread(.init(roomID: "!a", rootEventID: "$root"))])
        XCTAssertEqual(Router.tab(named: "two"), .blog, "no tab two to start in")
    }
    #endif

    #if TWO

    /// With "Eigen", a push opens the thread in "two" on our own views; a tap in Für dich keeps
    /// it in Für dich. With "Element" a room opens in "one". The switch is kept.
    func testTheSwitchDecidesWhereFuerDichOpens() {
        let before = ChatViewChoice.stored
        defer { ChatViewChoice.stored = before }
        let router = Router()
        router.isMember = true
        router.chatViews = .own
        XCTAssertEqual(ChatViewChoice.stored, .own)
        XCTAssertTrue(ChatScreens.current === ChatScreens.own)
        router.tab = .forYou
        router.open(.thread(.init(roomID: "!a", rootEventID: "$root")), from: .outside)
        XCTAssertEqual(router.tab, .two)
        XCTAssertEqual(router.places.twoPath, [.thread(.init(roomID: "!a", rootEventID: "$root"))])
        XCTAssertTrue(router.isOnScreen(roomID: "!a", threadRootEventID: "$root"))

        router.chatViews = .element
        XCTAssertTrue(ChatScreens.current === ChatScreens.element)
        router.tab = .forYou
        router.open(.room("!b"))
        XCTAssertEqual(router.tab, .chat)
        XCTAssertEqual(router.places.chatPath, [.chat])
    }

    /// Inside "one" or "two" a tap stays in that tab, whatever the switch says; a push follows
    /// the switch.
    func testTheChatTabsKeepTheirOwnViews() {
        let before = ChatViewChoice.stored
        defer { ChatViewChoice.stored = before }
        let router = Router()
        router.isMember = true
        router.chatViews = .element
        router.tab = .two
        router.open(.thread(.init(roomID: "!a", rootEventID: "$r")))
        XCTAssertEqual(router.tab, .two)
        XCTAssertEqual(router.places.chatPath, [])
        XCTAssertTrue(ChatScreens.provider(for: .two) === ChatScreens.own)
        XCTAssertTrue(ChatScreens.provider(for: .chat) === ChatScreens.element)

        router.chatViews = .own
        router.tab = .chat
        router.open(.room("!b"))
        XCTAssertEqual(router.tab, .chat)
        router.open(.room("!c"), from: .outside)
        XCTAssertEqual(router.tab, .two)
        XCTAssertEqual(router.places.twoPath, [])
        XCTAssertTrue(router.isOnScreen(roomID: "!c", threadRootEventID: nil))
    }

    /// Without #one there is no "two": the switch falls back to "one".
    func testNoTwoForNonMembers() {
        let before = ChatViewChoice.stored
        defer { ChatViewChoice.stored = before }
        let router = Router()
        router.chatViews = .own
        router.open(.room("!a"))
        XCTAssertEqual(router.tab, .chat)
    }
    #endif

    /// Only http/https reach SafariView; mailto/tel go to the system; unsafe schemes are dropped.
    func testOpenExternalFiltersSchemes() {
        let router = Router()
        var openedBySystem: [URL] = []
        let system: (URL) -> Void = { openedBySystem.append($0) }

        router.openExternal(URL(string: "javascript:alert(1)")!, openSystem: system)
        router.openExternal(URL(string: "file:///etc/hosts")!, openSystem: system)
        XCTAssertNil(router.presentedURL)
        XCTAssertTrue(openedBySystem.isEmpty)

        let mail = URL(string: "mailto:test@example.org")!
        router.openExternal(mail, openSystem: system)
        XCTAssertNil(router.presentedURL)
        XCTAssertEqual(openedBySystem, [mail])

        let web = URL(string: "https://www.iphoneblog.de/")!
        router.openExternal(web, openSystem: system)
        XCTAssertEqual(router.presentedURL, web)
    }

    /// hub#54: a discussion opened from its article ("Diskussion" in the Blog tab) sent no read
    /// receipt, because only `.thread` counted as on screen there; the web kept it unread.
    func testAnArticlesDiscussionInTheBlogTabIsOnScreen() {
        let router = Router()
        router.blogRoomID = "!blog"
        router.tab = .blog
        let article = URL(string: "https://www.iphoneblog.de/artikel/")!
        router.places.blogPath = [.article(article)]
        XCTAssertFalse(router.isOnScreen(roomID: "!blog", threadRootEventID: "$root"), "not before its thread is known")
        router.articleRoots[article] = "$root"
        XCTAssertTrue(router.isOnScreen(roomID: "!blog", threadRootEventID: "$root"))
        XCTAssertFalse(router.isOnScreen(roomID: "!blog", threadRootEventID: "$other"))
        XCTAssertFalse(router.isOnScreen(roomID: "!blog", threadRootEventID: nil), "the Blog's own timeline is not shown")
        router.tab = .chat
        XCTAssertFalse(router.isOnScreen(roomID: "!blog", threadRootEventID: "$root"), "another tab in front")
    }
}
