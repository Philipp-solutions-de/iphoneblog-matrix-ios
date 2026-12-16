import Foundation
import SwiftUI
import UIKit

/// Where the app is: the tab, the open channel, the open thread, the sign-in sheet.
/// One per app, signed in or not; the signed-in session borrows it.
@MainActor
final class Router: ObservableObject {
    /// `two` is #one's rooms on our own conversation views, beside `chat` on Element's
    /// (docs/two.md). Only with the compiler flag `TWO`: not in any build by default.
    /// `search`: the search over blog and #one, iOS 26's search tab at the tab bar's end
    /// (Thorsten, 2026-12-06: variant 3).
    /// Every case is one tab in the bar, and there are never more than 5: a sixth goes behind
    /// "Mehr" (Thorsten, 2026-12-06: "Max 5, drop a tab"). RouterTests checks it; when "two"
    /// comes back, Thorsten decides which tab gives way.
    /// `foyer`, `threads`, `tv`: the wide layout only (an iPad's regular-width window, `wide`):
    /// the web chat's sidebar plus the Mediathek as "Mediathek" (Thorsten, 2026-12-10). There they
    /// take the place of "one". The iPhone keeps at most 5 tabs.
    enum Tab: Hashable, CaseIterable {
        case blog, chat, foyer, threads, forYou, mediathek, me
        #if TWO
        case two
        #endif
        case search
    }

    /// A page under Ich's overview (MePages.swift).
    enum MePage: Hashable {
        case notifications, one, privacy, account, about
    }

    struct ThreadRoute: Hashable {
        let roomID: String
        let rootEventID: String
    }

    /// A discussion under an article: from the blog's "Diskussion" link (by the article's URL)
    /// or from a push or a mention (by the thread's root event).
    enum DiscussionRoute: Hashable {
        case article(URL)
        case thread(rootEventID: String)
    }

    /// One step in the #one tab, on top of the hub (variant A, Thorsten 2026-11-18).
    enum ChatRoute: Hashable {
        /// The #one chat: the room bar and the open room (`currentRoomID`).
        case chat
        /// All episodes, newest first.
        case videos
        case room(String)
        case thread(ThreadRoute)
        /// The threads you take part in, across the #one rooms.
        case threads
        /// Search in these rooms: one room from its header, all from the list's.
        /// Search in these rooms; `current` is the open room, for the "this room" chip.
        case search([String], current: String?)
    }

    /// One step in "Für dich", on top of the list: whatever a row opens sits here, so back (the
    /// button or the swipe) returns to the list at the same place (issue 214). A push or a link
    /// still opens the place in its own tab.
    enum ForYouRoute: Hashable {
        case thread(ThreadRoute)
        /// A room, scrolled to one message: a mention or a message outside a thread.
        case message(roomID: String, eventID: String)
        /// A room as the reader left it.
        case room(String)
        /// An article's discussion: a thread in the Blog room.
        case discussion(rootEventID: String)
    }

    @Published var tab: Tab = Router.startTab {
        didSet { if !visitedTabs.contains(tab) { visitedTabs.insert(tab) } }
    }
    /// The tabs shown so far: a tab's screens are built when it is first shown, not at launch
    /// (MainView, 2026-11-21, docs/performance.md).
    @Published private(set) var visitedTabs: Set<Tab> = [Router.startTab]
    /// #one: the hub at the root; Chat (the room bar and the open room), Videos or an episode
    /// pushed on it; in Chat a thread, the Threads list or a search on top. `.room` routes are
    /// not pushed any more; the room bar switches rooms.
    @Published var chatPath: [ChatRoute] = []
    /// "two": the room bar and the open room at the root (no hub); a thread, the Threads list or
    /// a search on top. Only `.thread`, `.threads` and `.search` are pushed here.
    #if TWO
    @Published var twoPath: [ChatRoute] = []
    /// Ich › Chat-Ansicht: whose conversation views open outside the two chat tabs.
    @Published var chatViews: ChatViewChoice = ChatViewChoice.stored {
        didSet { ChatViewChoice.stored = chatViews }
    }
    #endif
    /// The room open in #one, remembered across launches: the tab opens the last room read.
    @Published var currentRoomID: String? = UserDefaults.standard.string(forKey: Router.lastRoomKey) {
        didSet {
            if let currentRoomID { UserDefaults.standard.set(currentRoomID, forKey: Router.lastRoomKey) }
            else { UserDefaults.standard.removeObject(forKey: Router.lastRoomKey) }
        }
    }
    private static let lastRoomKey = "one.lastRoom"
    /// The room on screen in #one, if any.
    var selectedRoomID: String? { currentRoomID }

    /// The episode open in its page: a layer above every tab and the tab bar, not a page pushed
    /// on a tab, after YouTube (Thorsten, 2026-12-09). Closing it shows exactly the screen it
    /// was opened from, whichever tab and place that was: a real back, not a fixed target
    /// (Thorsten, 2026-12-09). Video and podcast alike (EpisodeView.swift, VideoPageLayer).
    @Published var watching: Episode?

    /// A video passage or post from the search, while its episode is looked up: the page layer
    /// shows it loading, over the search (SearchVideoPage).
    struct VideoRequest: Equatable {
        let postID: Int
        let seconds: Int
        let page: URL?
    }
    @Published var videoRequest: VideoRequest?

    /// An episode's page, over the screen it is opened from.
    func openEpisode(_ episode: Episode) {
        videoRequest = nil
        watching = episode
    }

    /// The room the #one tab shows on top: the open room, or the room of a thread on top. nil
    /// on the hub, the videos and the episodes. The search opened from here offers "Nur dieser
    /// Raum" for it (hub#53).
    var roomOnScreen: String? {
        switch chatPath.last {
        case .chat: return currentRoomID
        case .room(let id): return id
        case .thread(let thread): return thread.roomID
        default: return nil
        }
    }
    /// "Ich" in the wide layout: a sheet from the profile button at the top right, not a tab
    /// (Thorsten, 2026-12-10: seven words overflow the iPad's top bar).
    @Published var showMe = false

    /// The tabs that exist only in the wide layout.
    static let wideTabs: Set<Tab> = [.foyer, .threads, .mediathek]

    /// An iPad's regular-width window with a member signed in: Foyer, Threads and "Mediathek"
    /// instead of "one" (MainView sets it; MediathekLayout decides wide). Rooms and threads
    /// opened from anywhere then land in the Foyer, the room list in its sidebar.
    @Published var wide = false {
        didSet {
            guard wide != oldValue else { return }
            // The wide layout opens on the Mediathek (Thorsten, 2026-12-10): once per launch, when
            // membership makes the layout wide and the reader is still on the start tab.
            if wide, !openedWide {
                openedWide = true
                if tab == Self.startTab, tab == .blog { tab = .mediathek }
            }
            if wide, tab == .chat { tab = .foyer }
            if wide, tab == .me { tab = .blog; showMe = true }
            if !wide, Self.wideTabs.contains(tab) { tab = .chat }
        }
    }

    private var openedWide = false

    /// What the Foyer's sidebar has open: a room.
    enum FoyerItem: Hashable {
        case room(String)
    }
    @Published var foyerSelection: FoyerItem?
    /// The Foyer's detail: a thread or a search on top of the open room.
    @Published var foyerPath: [ChatRoute] = []
    /// The Foyer in landscape: the thread open in a column beside the room, as Slack has it
    /// (Thorsten, 2026-12-10). Set only while `foyerThreadColumn`.
    @Published var foyerThread: ThreadRoute?
    /// The Foyer is wide enough for a thread column (FoyerTab measures it).
    var foyerThreadColumn = false
    /// The Threads tab: a thread on top of the list (unused while the list and the thread
    /// stand side by side).
    @Published var threadsPath: [ChatRoute] = []
    /// The Threads tab: the thread open beside the list, as the web chat has it (Thorsten,
    /// 2026-12-10).
    @Published var threadsSelection: ThreadRoute?
    /// "Mediathek": the full list of episodes on top of the Mediathek.
    @Published var mediathekPath: [ChatRoute] = []

    /// The Foyer with a room open, `routes` on top.
    private func showInFoyer(_ roomID: String, with routes: [ChatRoute] = []) {
        currentRoomID = roomID
        foyerSelection = .room(roomID)
        foyerThread = nil
        if foyerThreadColumn, routes.count == 1, case .thread(let thread) = routes[0] {
            foyerPath = []
            foyerThread = thread
        } else {
            foyerPath = routes
        }
        tab = .foyer
    }

    /// What a row of "Für dich" opens: on top of the list, or in the wide layout beside it,
    /// replacing what was open there (Thorsten, 2026-12-10, as the web chat).
    private func pushForYou(_ route: ForYouRoute) {
        if wide { forYouPath = [route] } else { forYouPath.append(route) }
    }

    /// The Mediathek's "Alle": on top of the tab it stands in.
    func openVideosList() {
        if tab == .mediathek { mediathekPath.append(.videos) } else { chatPath.append(.videos) }
    }

    /// "Für dich": what a row opened, on top of the list (`ForYouRoute`).
    @Published var forYouPath: [ForYouRoute] = []
    /// Blog: the open discussion on top of the blog.
    @Published var blogPath: [DiscussionRoute] = []
    /// The Blog page to its start (BlogWebModel.goHome); MainView sets it.
    var blogHome: (() -> Void)?

    /// A tap on a tab. On the iPad's wide layout, which has no Blog logo, the selected Blog tab
    /// tapped again leads back: first out of an open discussion, then to the Blog list (ios#371).
    /// The iPhone keeps the logo for that and its tab does nothing new.
    func select(_ new: Tab) {
        if new == tab, new == .blog, wide {
            if blogPath.isEmpty { blogHome?() } else { blogPath = [] }
        }
        tab = new
    }
    /// Ich: the overview at the root, one of its pages on top (variant B, Thorsten 2026-12-06).
    @Published var mePath: [MePage] = []
    /// The Blog room's ID once known, so a push or a link into it opens the Blog tab.
    var blogRoomID: String?
    /// The discussion thread of each article opened in the Blog tab, once DiscussionView found
    /// it: an article's discussion on top of the stack is on screen too (isOnScreen).
    var articleRoots: [URL: String] = [:]

    @Published var presentedURL: URL?

    /// Opens an untrusted external URL safely: only HTTP/HTTPS reaches SFSafariViewController
    /// (other schemes crash it with NSInvalidArgumentException); mailto/tel go to the system.
    func openExternal(_ url: URL, openSystem: (URL) -> Void = { UIApplication.shared.open($0) }) {
        switch url.scheme?.lowercased() {
        case "http", "https":
            presentedURL = url
        case "mailto", "tel":
            openSystem(url)
        default:
            break
        }
    }

    /// Opens a hit where it lives; MainView sets it (the search styles' lists call it).
    var openSearchHit: (SiteSearchHit) -> Void = { _ in }

    /// A blog page for the Blog tab's web view to load; BlogTab loads it and clears it.
    @Published var blogPageRequest: URL?

    /// A step over the search's hits (#323): a post a hit opened, in a web view of its own, and
    /// that post's discussion. Back, or the back swipe, returns to the hits.
    enum SearchRoute: Hashable {
        case post(URL)
        case discussion(URL)
    }
    @Published var searchPath: [SearchRoute] = []
    /// The tab the search was opened from: its back button returns there (#313).
    var tabBeforeSearch: Tab = .blog
    /// A person's profile sheet; `shareNow` opens "Kontaktdaten an <Name> senden" in it at once.
    struct Person: Identifiable, Hashable {
        let userID: String
        let shareNow: Bool
        var id: String { userID }
    }
    @Published var profile: Person?
    /// A report from the conversation views (App/Sources/Moderation).
    @Published var moderation: ModerationRequest?
    /// "GIFs aus dem Chat" from a composer's + menu (App/Sources/GIFs).
    @Published var gifPick: GIFPickRequest?
    @Published var notice: String?
    /// The sign-in sheet, offered where reading ends and writing would start.
    @Published var showSignIn = false
    /// Für dich's badge: its unread notifications, in messages (ios#413). The #one tab carries
    /// none; its tiles show what is new. ChatSession keeps it current; MainView observes only the
    /// router, so it lives here.
    @Published var forYouBadge = 0
    /// What the app last wrote on its icon: the same number (ios#413), for the UI tests.
    @Published var iconBadge = 0
    /// A #one member: only members see #one-Chat and @Mentions (Thorsten, 2026-11-16). Set by
    /// ChatSession whenever membership changes, so the tabs follow without a restart.
    @Published var isMember = false {
        didSet {
            if !isMember, tab == .forYou || tab == .me || Self.wideTabs.contains(tab) { tab = .chat }
            #if TWO
            if !isMember, tab == .two { tab = .chat }
            #endif
        }
    }

    /// Debug screenshot runs open a discussion (IPHONEBLOG_START_DISCUSSION=<root event>), a room
    /// (IPHONEBLOG_START_ROOM=<room>) or a thread (IPHONEBLOG_START_THREAD=<room>|<root event>).
    init() {
        #if DEBUG
        applyStart(ProcessInfo.processInfo.environment, atLaunch: true)
        #endif
    }

    #if DEBUG
    /// The start place of a debug run, from the launch environment or, in a running app, from a
    /// UI test's start link (`TestStart`): the tab, then a discussion, a profile, a room or a
    /// thread. A link first clears every screen and sheet the last test left open, so a UI test
    /// that shares a running app starts where a fresh launch would (docs/ui-tests.md).
    func applyStart(_ env: [String: String], atLaunch: Bool = false) {
        if !atLaunch {
            presentedURL = nil
            blogPageRequest = nil
            profile = nil
            moderation = nil
            gifPick = nil
            notice = nil
            showSignIn = false
            watching = nil
            videoRequest = nil
            blogPath = []
            searchPath = []
            chatPath = []
            mePath = []
            forYouPath = []
            #if TWO
            twoPath = []
            #endif
            tab = Router.tab(named: env["IPHONEBLOG_START_TAB"])
        }
        #if TWO
        if let views = env["IPHONEBLOG_CHAT_VIEWS"].flatMap(ChatViewChoice.init(rawValue:)) {
            chatViews = views
        }
        #endif
        if let root = env["IPHONEBLOG_START_DISCUSSION"], !root.isEmpty {
            blogPath = [.thread(rootEventID: root)]
        }
        if let user = env["IPHONEBLOG_START_PROFILE"], !user.isEmpty {
            profile = Person(userID: user, shareNow: env["IPHONEBLOG_START_SHARE"] == "1")
        }
        if let room = env["IPHONEBLOG_START_ROOM"], !room.isEmpty {
            currentRoomID = room
        }
        // Runs that start in #one land in Chat, as before the hub; IPHONEBLOG_START_HUB=1 stays
        // on the hub.
        if env["IPHONEBLOG_START_TAB"] == "chat", env["IPHONEBLOG_START_HUB"] != "1" {
            chatPath = [.chat]
        }
        if let value = env["IPHONEBLOG_START_THREAD"], case let parts = value.split(separator: "|"), parts.count == 2 {
            currentRoomID = String(parts[0])
            let thread = ChatRoute.thread(ThreadRoute(roomID: String(parts[0]), rootEventID: String(parts[1])))
            #if TWO
            if env["IPHONEBLOG_START_TAB"] == "two" { twoPath = [thread]; return }
            #endif
            chatPath = [.chat, thread]
        }
    }

    static func tab(named name: String?) -> Tab {
        switch name {
        case "chat": return .chat
        #if TWO
        case "two": return .two
        #endif
        case "mentions", "foryou": return .forYou
        case "me": return .me
        case "search": return .search
        case "foyer": return .foyer
        case "threads": return .threads
        case "mediathek": return .mediathek
        default: return .blog
        }
    }
    #endif

    /// Blog, except in debug screenshot runs (IPHONEBLOG_START_TAB=blog|chat|foryou|me).
    private static var startTab: Tab {
        #if DEBUG
        return tab(named: ProcessInfo.processInfo.environment["IPHONEBLOG_START_TAB"])
        #else
        return .blog
        #endif
    }

    /// The tab a room, thread or message opens in. A tap inside "one" or "two" stays in that tab;
    /// from anywhere else (Für dich, a link, a search hit, the blog) and from a push (`outside`)
    /// it follows Ich › Chat-Ansicht: "one" for Element, "two" for Eigen.
    /// Without the flag `TWO` it is always "one".
    func chatTab(outside: Bool = false) -> Tab {
        #if TWO
        if !outside, tab == .chat || tab == .two { return tab }
        return chatViews == .own && isMember ? .two : .chat
        #else
        return .chat
        #endif
    }

    /// The room bar's stack of a chat tab, with `routes` on top of the open room.
    private func showRoom(in target: Tab, with routes: [ChatRoute] = []) {
        tab = target
        #if TWO
        if target == .two { twoPath = routes; return }
        #endif
        chatPath = [.chat] + routes
    }

    func openRoom(_ roomID: String, outside: Bool = false) {
        if roomID == blogRoomID {
            tab = .blog
            blogPath = []
            return
        }
        if wide { return showInFoyer(roomID) }
        currentRoomID = roomID
        showRoom(in: chatTab(outside: outside))
    }

    /// Chat from the hub: the tile, "Alle", or a row of "Gerade aktiv" (that room).
    func openChat(roomID: String? = nil) {
        if let roomID { currentRoomID = roomID }
        if wide, let id = currentRoomID { return showInFoyer(id) }
        tab = .chat
        chatPath = [.chat]
    }

    func openThreadsList() {
        if wide { tab = .threads; return }
        #if TWO
        if tab == .two { twoPath.append(.threads); return }
        #endif
        chatPath.append(.threads)
    }

    /// Where a mention was said: a thread reply opens its thread, an article's discussion the
    /// discussion, a room message the room scrolled to it. From "Für dich" each goes on top of
    /// the list (issue 214); elsewhere into the place's own tab.
    func open(_ mention: MentionsModel.Mention) {
        switch mention.place {
        case .channel(let roomID, let root?, _):
            openThread(roomID: roomID, rootEventID: root)
        case .channel(let roomID, nil, _), .room(let roomID, _):
            if tab == .forYou, roomID != blogRoomID {
                pushForYou(.message(roomID: roomID, eventID: mention.id))
                return
            }
            openMessage(roomID: roomID, eventID: mention.id)
        case .discussion(let root, _):
            if tab == .forYou {
                pushForYou(.discussion(rootEventID: root))
                return
            }
            tab = .blog
            blogPath = [.thread(rootEventID: root)]
        }
    }

    /// A room from a "Für dich" row: on top of the list, as the reader left it. The Blog room has
    /// no room screen of its own; it opens the Blog tab as before.
    func openRoomFromForYou(_ roomID: String) {
        guard tab == .forYou, roomID != blogRoomID else { return openRoom(roomID) }
        pushForYou(.room(roomID))
    }

    /// The timeline the reader sees: the top of the visible tab's stack. Only it sends read
    /// receipts ("read up to here" must not reach messages nobody had on screen).
    func isOnScreen(roomID: String, threadRootEventID: String?) -> Bool {
        if presentedURL != nil || profile != nil || moderation != nil || showSignIn { return false }
        switch tab {
        case .chat:
            switch chatPath.last {
            case .chat?: return threadRootEventID == nil && currentRoomID == roomID
            case .room(let id)?: return threadRootEventID == nil && id == roomID
            case .thread(let thread)?: return thread.roomID == roomID && thread.rootEventID == threadRootEventID
            default: return false
            }
        case .forYou:
            switch forYouPath.last {
            case .thread(let thread)?: return thread.roomID == roomID && thread.rootEventID == threadRootEventID
            case .message(let id, _)?, .room(let id)?: return threadRootEventID == nil && id == roomID
            case .discussion(let root)?: return roomID == blogRoomID && root == threadRootEventID
            case nil: return false
            }
        case .threads:
            guard let open = threadsSelection else { return false }
            return open.roomID == roomID && open.rootEventID == threadRootEventID
        case .foyer:
            // The thread in the column beside the room (landscape iPad) is on screen too: it sent
            // no receipt and stayed "neu" here and on the web (ios#377).
            if let open = foyerThread, foyerPath.isEmpty, threadRootEventID != nil {
                return open.roomID == roomID && open.rootEventID == threadRootEventID
            }
            switch foyerPath.last {
            case .thread(let thread)?: return thread.roomID == roomID && thread.rootEventID == threadRootEventID
            case nil:
                if case .room(let id)? = foyerSelection { return threadRootEventID == nil && id == roomID }
                return false
            default: return false
            }
        #if TWO
        case .two:
            switch twoPath.last {
            case nil: return threadRootEventID == nil && currentRoomID == roomID
            case .thread(let thread)?: return thread.roomID == roomID && thread.rootEventID == threadRootEventID
            default: return false
            }
        #endif
        case .blog:
            switch blogPath.last {
            case .thread(let root)?: return roomID == blogRoomID && root == threadRootEventID
            // A discussion opened from its article ("Diskussion"): before hub#54 this sent no
            // receipt at all, so the web and the other devices kept it unread.
            case .article(let url)?: return roomID == blogRoomID && threadRootEventID != nil && articleRoots[url] == threadRootEventID
            default: return false
            }
        default:
            return false
        }
    }

    func openSearch(in roomIDs: [String], current: String? = nil) {
        if wide, tab == .foyer { foyerPath.append(.search(roomIDs, current: current)); return }
        #if TWO
        if tab == .two { twoPath.append(.search(roomIDs, current: current)); return }
        #endif
        chatPath.append(.search(roomIDs, current: current))
    }

    /// A search result: the message in its channel, scrolled to and highlighted.
    func openMessage(roomID: String, eventID: String) {
        openRoom(roomID)
        ChatScreens.provider(for: tab).focus(roomID: roomID, eventID: eventID)
    }

    /// A thread was opened on one of its replies: the route takes the real root, so the timeline
    /// and its receipts name the thread the server knows (ResolvedThreadScreen).
    func correctThread(roomID: String, from wrong: String, to root: String) {
        let correct = { (route: ChatRoute) -> ChatRoute in
            if case .thread(let thread) = route, thread.roomID == roomID, thread.rootEventID == wrong {
                return .thread(ThreadRoute(roomID: roomID, rootEventID: root))
            }
            return route
        }
        chatPath = chatPath.map(correct)
        foyerPath = foyerPath.map(correct)
        threadsPath = threadsPath.map(correct)
        if let open = threadsSelection, open.roomID == roomID, open.rootEventID == wrong {
            threadsSelection = ThreadRoute(roomID: roomID, rootEventID: root)
        }
        if let open = foyerThread, open.roomID == roomID, open.rootEventID == wrong {
            foyerThread = ThreadRoute(roomID: roomID, rootEventID: root)
        }
        forYouPath = forYouPath.map { route in
            if case .thread(let thread) = route, thread.roomID == roomID, thread.rootEventID == wrong {
                return .thread(ThreadRoute(roomID: roomID, rootEventID: root))
            }
            return route
        }
        #if TWO
        twoPath = twoPath.map(correct)
        #endif
    }

    func openThread(roomID: String, rootEventID: String, outside: Bool = false) {
        // From "Für dich" the thread goes on top of it, so back returns to "Für dich" (2026-12-06:
        // back from a thread landed in the room; issue 214: from a discussion in the Blog tab).
        // A push still opens the thread's own tab.
        if !outside, tab == .forYou {
            pushForYou(roomID == blogRoomID ? .discussion(rootEventID: rootEventID)
                              : .thread(ThreadRoute(roomID: roomID, rootEventID: rootEventID)))
            return
        }
        let route = ChatRoute.thread(ThreadRoute(roomID: roomID, rootEventID: rootEventID))
        // From the Threads list, on top of it; in the Foyer, on top of the open room.
        if !outside, tab == .threads {
            // At once, no animation: a fade of the whole thread ran at a low frame rate
            // (Thorsten, 2026-12-10).
            var instant = Transaction(animation: nil)
            instant.disablesAnimations = true
            withTransaction(instant) { threadsSelection = ThreadRoute(roomID: roomID, rootEventID: rootEventID) }
            return
        }
        if !outside, tab == .foyer, roomID != blogRoomID {
            if foyerThreadColumn {
                foyerThread = ThreadRoute(roomID: roomID, rootEventID: rootEventID)
            } else {
                foyerPath.append(route)
            }
            return
        }
        // Anywhere else in the wide layout: in the Foyer, over its room.
        if wide, roomID != blogRoomID { return showInFoyer(roomID, with: [route]) }
        if roomID == blogRoomID {
            tab = .blog
            blogPath = [.thread(rootEventID: rootEventID)]
            return
        }
        let thread = ChatRoute.thread(ThreadRoute(roomID: roomID, rootEventID: rootEventID))
        let target = chatTab(outside: outside)
        // From the Threads list or a search, the thread goes on top, so back returns there.
        #if TWO
        let top = target == .two ? twoPath.last : chatPath.last
        #else
        let top = chatPath.last
        #endif
        switch top {
        case .threads?, .search?:
            tab = target
            #if TWO
            if target == .two { twoPath.append(thread); return }
            #endif
            chatPath.append(thread)
            return
        default: break
        }
        // Otherwise over its room, so back leads into the room.
        currentRoomID = roomID
        showRoom(in: target, with: [thread])
    }

    /// Where a search hit opens (ADR-0010): a post over the search in a web view of its own (a video or podcast
    /// post in its episode page), a video in its episode page at the passage, a chat message in its room or thread, a discussion reply in
    /// the article's discussion, a link in Safari. Pure, so it is tested without screens.
    enum SearchTarget: Equatable {
        case blogPage(URL)
        case video(postID: Int, seconds: Int, page: URL?)
        case message(roomID: String, eventID: String)
        case thread(roomID: String, rootEventID: String)
        case discussion(rootEventID: String)
        case outside(URL)
        case nothing
    }

    /// `chat`: the reader is a #one member with a session, so the #one tab can show rooms and
    /// episodes.
    static func target(for hit: SiteSearchHit, chat: Bool) -> SearchTarget {
        switch hit.kind {
        case .post, .one:
            // A video or podcast post opens its episode page, not the article (Thorsten,
            // 2026-12-06: "sollte der mich in die Video-View leiten und nicht zum Blogartikel").
            // Its second 0: the page as the hub opens it, no forced start.
            if chat, hit.episode != nil, let postID = hit.postID {
                return .video(postID: postID, seconds: 0, page: hit.url)
            }
            return hit.url.map(SearchTarget.blogPage) ?? .nothing
        case .video:
            let page = hit.deepLink ?? hit.url
            if chat, let postID = hit.postID { return .video(postID: postID, seconds: hit.seconds ?? 0, page: page) }
            return page.map(SearchTarget.blogPage) ?? .nothing
        case .chat, .archive:
            // A Slack message from the older `archive` type opens like a chat hit.
            guard chat, let roomID = hit.roomID, let eventID = hit.eventID else {
                return hit.deepLink.map(SearchTarget.outside) ?? .nothing
            }
            if let root = hit.threadRoot, root != eventID { return .thread(roomID: roomID, rootEventID: root) }
            return .message(roomID: roomID, eventID: eventID)
        case .discussion:
            // The reply's thread is the article's discussion, readable signed out too.
            if let root = hit.threadRoot ?? hit.eventID { return .discussion(rootEventID: root) }
            return hit.url.map(SearchTarget.blogPage) ?? .nothing
        case .link:
            return (hit.deepLink ?? hit.url).map(SearchTarget.outside) ?? .nothing
        }
    }

    /// Opens a search hit's target; `.outside` is the caller's (Safari).
    func open(_ target: SearchTarget) {
        switch target {
        case .blogPage(let url):
            // Over the search, as a video opens: back returns to the hits, not to the Blog tab's
            // page before (#323).
            tab = .search
            searchPath = [.post(url)]
        case .video(let postID, let seconds, let page):
            // Over the search, so closing the page returns to the hits.
            videoRequest = VideoRequest(postID: postID, seconds: seconds, page: page)
        case .message(let roomID, let eventID):
            openMessage(roomID: roomID, eventID: eventID)
        case .thread(let roomID, let root):
            openThread(roomID: roomID, rootEventID: root)
        case .discussion(let root):
            tab = .blog
            blogPath = [.thread(rootEventID: root)]
        case .outside, .nothing:
            break
        }
    }

    /// Back to a clean state after signing out; the Blog tab stays readable.
    func reset() {
        watching = nil
        videoRequest = nil
        currentRoomID = nil
        tab = .blog
        searchPath = []
        chatPath = []
        mePath = []
        forYouPath = []
        #if TWO
        twoPath = []
        #endif
        blogPath = []
        blogRoomID = nil
        // The wide layout's choices too (#380): the next account starts on nothing of this one's.
        foyerSelection = nil
        foyerPath = []
        foyerThread = nil
        threadsPath = []
        threadsSelection = nil
        mediathekPath = []
        showMe = false
        forYouBadge = 0
        iconBadge = 0
        isMember = false
        moderation = nil
        profile = nil
    }
}
