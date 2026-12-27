import XCTest
@testable import iphoneblog

@MainActor
final class RouterTests: XCTestCase {
    /// Never more than 5 tabs, the search included: a sixth would go behind "Mehr" (Thorsten,
    /// 2026-12-06: "Max 5, drop a tab"). If #two (branch `two`, docs/two.md) comes
    /// back, Thorsten decides which tab gives way.
    func testNeverMoreThanFiveTabs() {
        XCTAssertLessThanOrEqual(Router.Tab.allCases.filter { !Router.wideTabs.contains($0) }.count, 5, "a sixth tab goes behind \"Mehr\" (the wide tabs are iPad only)")
    }

    /// The app opens on the Blog tab before anyone is known; a signed-in launch then chooses its
    /// own (ios#541, below).
    func testStartsOnBlog() {
        XCTAssertEqual(Router().tab, .blog)
    }

    /// The selected Blog tab tapped again, on the iPhone (ios#481) as on the iPad's wide layout
    /// (ios#371): out of a discussion, then to the Blog list; switching to the tab changes nothing.
    func testBlogTabTappedAgainLeadsBack() {
        for wide in [false, true] {
            let router = Router()
            router.wide = wide
            var homes = 0
            router.blogHome = { homes += 1 }
            router.tab = .blog
            router.places.blogPath = [.article(URL(string: "https://beta.iphoneblog.de/a/")!)]
            router.select(.blog)
            XCTAssertEqual(router.places.blogPath, [], "the discussion stays open (wide: \(wide))")
            XCTAssertEqual(homes, 0, "home before the discussion closed (wide: \(wide))")
            router.select(.blog)
            XCTAssertEqual(homes, 1, "the Blog page did not go to its start (wide: \(wide))")
            router.select(.threads)
            router.select(.blog)
            XCTAssertEqual(homes, 1, "switching to the Blog tab went home (wide: \(wide))")
            XCTAssertEqual(router.tab, .blog)
        }
    }

    /// A thread opens over Chat in #one, from any tab but "Für dich", so back leads into the
    /// room under the room bar, and back again to the hub.
    func testOpenThreadPutsItOverItsRoom() {
        let router = Router()
        router.tab = .me
        router.open(.thread(.init(roomID: "!a", rootEventID: "$root")))
        XCTAssertEqual(router.tab, .chat)
        XCTAssertEqual(router.places.chatPath, [.chat, .thread(Router.ThreadRoute(roomID: "!a", rootEventID: "$root"))])
        XCTAssertEqual(router.currentRoomID, "!a")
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

    /// A row listed before the Blog room was known says "a room" (ios#578): it opens the discussion.
    func testARowFromBeforeTheBlogRoomWasKnownOpensItsDiscussion() {
        var row = mention("$reply", place: .room(roomID: "!blog", name: "Blog"))
        XCTAssertEqual(row.chatPlace(blogRoomID: "!blog"), .discussion(rootEventID: "$reply"))
        XCTAssertEqual(row.chatPlace(blogRoomID: "!other"), .message(roomID: "!blog", eventID: "$reply"))
        row = MentionsModel.Mention(id: "$reply", roomID: "!blog", place: row.place, senderID: "@a:x", senderName: "A",
                                    body: "hallo", date: Date(), threadRoot: "$article", unread: true)
        XCTAssertEqual(row.chatPlace(blogRoomID: "!blog"), .discussion(rootEventID: "$article"))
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

    // MARK: Element everywhere (#two is on its own branch, docs/two.md)

    /// The app is #one alone: Element everywhere, even with an "Eigen"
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

    /// Web, mail and phone links reach LinkOpener; unsafe schemes are dropped.
    func testOpenExternalFiltersSchemes() {
        let router = Router()
        var opened: [URL] = []

        router.openExternal(URL(string: "javascript:alert(1)")!, open: { opened.append($0) })
        router.openExternal(URL(string: "file:///etc/hosts")!, open: { opened.append($0) })
        XCTAssertTrue(opened.isEmpty)

        let links = ["mailto:test@example.org", "tel:+4900000", "https://www.iphoneblog.de/"].map { URL(string: $0)! }
        for link in links { router.openExternal(link, open: { opened.append($0) }) }
        XCTAssertEqual(opened, links)
    }

    /// App Review 3.1.3(f): the sheet never shows a way of buying #one. Taps on such a link:
    /// LinkOpenerTests.
    func testAPurchaseLinkOpensNothing() {
        let router = Router()
        for link in ["https://buy.stripe.com/00wcN5cFp6SC5Uw7Ut8IU04", "https://www.iphoneblog.de/one/",
                     "https://www.iphoneblog.de/konto/"] {
            router.presentedURL = URL(string: link)!
            XCTAssertNil(router.presentedURL, "set directly: \(link)")
        }
        let rules = URL(string: "https://www.iphoneblog.de/regeln/")!
        router.presentedURL = rules
        XCTAssertEqual(router.presentedURL, rules)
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

    // MARK: - The start tab (ios#541)

    /// A router as the app has it, its last tab kept in `defaults`, which no other test sees.
    private func launchRouter(_ defaults: UserDefaults, member: Bool, remembers: Bool = true) -> Router {
        let router = Router(defaults: defaults, remembersTab: remembers)
        router.isMember = member
        return router
    }

    private func freshDefaults() -> UserDefaults {
        let name = "RouterTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)! // swiftlint:disable:this force_unwrapping
    }

    /// Signed out, the app opens on the Blog and keeps no tab: nothing chooses a launch tab, and
    /// tapping around signed out is not kept.
    func testSignedOutStartsOnBlogAndKeepsNothing() {
        let defaults = freshDefaults()
        let router = launchRouter(defaults, member: false)
        XCTAssertEqual(router.tab, .blog)
        router.select(.chat)
        XCTAssertNil(defaults.string(forKey: Router.lastTabKey), "a signed-out tab was kept")
    }

    /// A first signed-in launch on an iPhone (or an iPad's narrow window) opens #one, member or not.
    func testFirstSignedInLaunchOnIPhoneOpensOne() {
        for member in [true, false] {
            let router = launchRouter(freshDefaults(), member: member)
            router.openSignedInLaunch()
            XCTAssertEqual(router.tab, .chat, "member: \(member)")
            XCTAssertTrue(router.visitedTabs.contains(.chat), "the #one tab is not built (member: \(member))")
        }
    }

    /// A first signed-in launch in the iPad's wide layout opens the Mediathek, whether the window
    /// or the membership (a first launch learns it after the sync) makes the layout wide later.
    func testFirstSignedInLaunchOnWideIPadOpensMediathek() {
        let warm = launchRouter(freshDefaults(), member: true)
        warm.openSignedInLaunch()
        warm.wide = true
        XCTAssertEqual(warm.tab, .mediathek, "warm launch")

        let cold = launchRouter(freshDefaults(), member: false)
        cold.openSignedInLaunch()
        XCTAssertEqual(cold.tab, .chat)
        cold.isMember = true
        cold.wide = true
        XCTAssertEqual(cold.tab, .mediathek, "membership after the sync")

        // Without #one there is no wide layout: the iPad opens #one, as an iPhone does.
        let nonMember = launchRouter(freshDefaults(), member: false)
        nonMember.openSignedInLaunch()
        XCTAssertEqual(nonMember.tab, .chat, "non-member on an iPad")
    }

    /// The next launch opens the tab the reader chose last, on the iPhone and in the wide layout.
    func testRelaunchOpensTheLastTab() {
        let defaults = freshDefaults()
        let first = launchRouter(defaults, member: true)
        first.openSignedInLaunch()
        first.signedIn = true
        first.select(.forYou)
        XCTAssertEqual(defaults.string(forKey: Router.lastTabKey), "forYou")
        let next = launchRouter(defaults, member: true)
        next.openSignedInLaunch()
        XCTAssertEqual(next.tab, .forYou, "the last tab did not reopen")

        // The Blog, chosen in the wide layout, reopens there and is not turned into the Mediathek.
        let wideDefaults = freshDefaults()
        let ipad = launchRouter(wideDefaults, member: true)
        ipad.openSignedInLaunch()
        ipad.signedIn = true
        ipad.wide = true
        ipad.select(.threads)
        ipad.select(.blog)
        let again = launchRouter(wideDefaults, member: true)
        again.openSignedInLaunch()
        again.wide = true
        XCTAssertEqual(again.tab, .blog, "the Blog did not reopen in the wide layout")
    }

    /// #one reopens as it was left (hub#144): its last room open when the reader was in the room,
    /// the hub when they were on the hub. A first launch's #one, never tapped, counts too.
    func testRelaunchOpensTheLastRoomInOne() {
        let defaults = freshDefaults()
        let first = launchRouter(defaults, member: true)
        first.openSignedInLaunch()
        first.signedIn = true
        first.currentRoomID = "!room"
        first.places.chatPath = [.chat]
        XCTAssertTrue(defaults.bool(forKey: Router.lastInChatKey))
        XCTAssertNil(defaults.string(forKey: Router.lastTabKey), "the launch's own tab was kept as a choice")
        let next = launchRouter(defaults, member: true)
        next.currentRoomID = "!room" // kept under lastRoomKey
        next.openSignedInLaunch()
        XCTAssertEqual(next.tab, .chat)
        XCTAssertEqual(next.places.chatPath, [.chat], "the last room did not reopen")

        next.signedIn = true
        next.places.chatPath = []
        let hub = launchRouter(defaults, member: true)
        hub.currentRoomID = "!room"
        hub.openSignedInLaunch()
        XCTAssertEqual(hub.places.chatPath, [], "the hub, left last, opened a room")

        // A room kept by #one does not follow another tab: the Blog reopens as the Blog.
        next.places.chatPath = [.chat]
        next.select(.blog)
        let blog = launchRouter(defaults, member: true)
        blog.currentRoomID = "!room"
        blog.openSignedInLaunch()
        XCTAssertEqual(blog.tab, .blog)
        XCTAssertEqual(blog.places.chatPath, [])
        // Signing out forgets it.
        blog.signedIn = true
        blog.reset()
        XCTAssertFalse(defaults.bool(forKey: Router.lastInChatKey))
    }

    /// A kept tab this layout or role does not have opens where `wide` and the membership map
    /// it, or the default; the search never reopens.
    func testUnavailableLastTabFallsBack() {
        let cases: [(saved: Router.Tab?, wide: Bool, member: Bool, opens: Router.Tab)] = [
            (nil, false, true, .chat), (nil, true, true, .mediathek),
            (.search, false, true, .chat), (.search, true, true, .mediathek),
            (.forYou, false, false, .chat), (.forYou, false, true, .forYou), (.forYou, true, true, .forYou),
            (.me, false, false, .chat), (.me, false, true, .me), (.me, true, true, .mediathek),
            (.foyer, false, true, .chat), (.threads, false, true, .chat), (.mediathek, false, false, .chat),
            (.foyer, true, true, .foyer), (.threads, true, true, .threads), (.mediathek, true, true, .mediathek),
            (.chat, true, true, .foyer), (.chat, false, false, .chat),
            (.blog, false, false, .blog), (.blog, true, true, .blog),
        ]
        for item in cases {
            XCTAssertEqual(Router.launchTab(saved: item.saved, wide: item.wide, member: item.member), item.opens,
                           "\(String(describing: item.saved)), wide: \(item.wide), member: \(item.member)")
        }
        // Through the router: a Für dich kept by a member who lost #one opens #one, and a value
        // no tab has (an older build's) the default.
        let defaults = freshDefaults()
        defaults.set("forYou", forKey: Router.lastTabKey)
        let lost = launchRouter(defaults, member: false)
        lost.openSignedInLaunch()
        XCTAssertEqual(lost.tab, .chat)
        defaults.set("two", forKey: Router.lastTabKey)
        let unknown = launchRouter(defaults, member: true)
        unknown.openSignedInLaunch()
        XCTAssertEqual(unknown.tab, .chat)
    }

    /// The search is never kept: the tab before it stays the one to reopen.
    func testSearchIsNeverKept() {
        let defaults = freshDefaults()
        let router = launchRouter(defaults, member: true)
        router.openSignedInLaunch()
        router.signedIn = true
        router.select(.blog)
        router.select(.search)
        XCTAssertEqual(defaults.string(forKey: Router.lastTabKey), "blog")
    }

    /// A push or a link at launch wins: once it opened its place, the layout settling later does
    /// not move the reader to the launch's tab.
    func testPushAtLaunchWinsOverTheLaunchTab() {
        let defaults = freshDefaults()
        defaults.set("blog", forKey: Router.lastTabKey)
        let router = launchRouter(defaults, member: true)
        router.openSignedInLaunch()
        XCTAssertEqual(router.tab, .blog)
        router.open(.room("!room"), from: .outside)
        XCTAssertEqual(router.tab, .chat)
        router.wide = true
        XCTAssertEqual(router.tab, .foyer, "the pushed room left for the launch's tab")

        // A thread pushed while the launch's tab is #one stays open when the iPad turns wide.
        let same = launchRouter(freshDefaults(), member: true)
        same.openSignedInLaunch()
        same.open(.thread(.init(roomID: "!room", rootEventID: "$root")), from: .outside)
        same.wide = true
        XCTAssertNotEqual(same.tab, .mediathek, "the pushed thread gave way to the Mediathek")
    }

    /// Signing out forgets the last tab: the next account starts as on a first launch.
    func testSignOutForgetsTheLastTab() {
        let defaults = freshDefaults()
        let router = launchRouter(defaults, member: true)
        router.openSignedInLaunch()
        router.signedIn = true
        router.select(.me)
        router.reset()
        XCTAssertEqual(router.tab, .blog)
        XCTAssertNil(defaults.string(forKey: Router.lastTabKey), "the last account's tab is still kept")
    }

    /// A run that keeps no tab (UI tests, screenshots) opens where its start switch says and keeps
    /// nothing; its iPad still opens the Mediathek as before.
    func testRunWithoutKeptTabsStartsAsBefore() {
        let defaults = freshDefaults()
        defaults.set("forYou", forKey: Router.lastTabKey)
        let router = launchRouter(defaults, member: true, remembers: false)
        router.openSignedInLaunch()
        XCTAssertEqual(router.tab, .blog, "a test run opened a kept tab")
        router.signedIn = true
        router.select(.me)
        XCTAssertEqual(defaults.string(forKey: Router.lastTabKey), "forYou", "a test run kept its tab")
        router.select(.blog)
        router.wide = true
        XCTAssertEqual(router.tab, .mediathek)
    }

    /// hub#171: with a message being written, the way from the floating video to the episode's
    /// page left the keyboard up, over the page.
    func testOpeningAnEpisodePutsTheKeyboardAway() throws {
        let router = Router()
        var hidden = 0
        router.hideKeyboard = { hidden += 1 }
        let episode = try JSONDecoder().decode(Episode.self, from: Data(#"{"post_id":1,"title":"t","published":"2026-12-01T00:00:00Z","video_id":"v"}"#.utf8))
        router.openEpisode(episode)
        XCTAssertEqual(hidden, 1)
        XCTAssertEqual(router.watching, episode)
    }

    /// The mention a thread was opened for stays with it when its root was a reply (C27).
    func testACorrectedThreadKeepsItsMention() {
        var places = Router.Places()
        places.forYouPath = [.thread(.init(roomID: "!a", rootEventID: "$reply", mention: "$m"))]
        places.correctThread(roomID: "!a", from: "$reply", to: "$root")
        guard case .thread(let thread)? = places.forYouPath.last else { return XCTFail("no thread") }
        XCTAssertEqual(thread.rootEventID, "$root")
        XCTAssertEqual(thread.mention, "$m")
    }
}
