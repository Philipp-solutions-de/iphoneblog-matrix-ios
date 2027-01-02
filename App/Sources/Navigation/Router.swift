import Foundation
import IBChatKit
import SwiftUI
import UIKit

/// Where the app is: the tab, the open channel, the open thread, the sign-in sheet.
/// One per app, signed in or not; the signed-in session borrows it.
@MainActor
final class Router: ObservableObject {
    /// `search`: the search over blog and #one, iOS 26's search tab at the tab bar's end
    /// (Thorsten, 2026-12-06: variant 3).
    /// Every case is one tab in the bar, and there are never more than 5: a sixth goes behind
    /// "Mehr" (Thorsten, 2026-12-06: "Max 5, drop a tab"). RouterTests checks it; if #two
    /// (branch `two`, docs/two.md) comes back, Thorsten decides which tab gives way.
    /// `foyer`, `threads`, `mediathek`: the wide layout only (an iPad's regular-width window, `wide`):
    /// the web chat's sidebar plus the Mediathek as "Mediathek" (Thorsten, 2026-12-10). There they
    /// take the place of "one". The iPhone keeps at most 5 tabs.
    /// The raw value is what the app keeps as the last tab (`lastTabKey`): never rename a case's.
    enum Tab: String, Hashable, CaseIterable {
        case blog, chat, foyer, threads, forYou, mediathek, me
        case search
    }

    /// A page under Ich's overview (MePages.swift).
    enum MePage: Hashable {
        case notifications, one, privacy, account, about
    }

    struct ThreadRoute: Hashable {
        let roomID: String
        let rootEventID: String
        /// Opened from Für dich: the mention it lists the thread for (C27). No part of which thread
        /// it is: the same one opened again is no other screen.
        var mention: String?

        static func == (a: Self, b: Self) -> Bool { a.roomID == b.roomID && a.rootEventID == b.rootEventID }
        func hash(into hasher: inout Hasher) {
            hasher.combine(roomID)
            hasher.combine(rootEventID)
        }
    }

    /// A discussion under an article: from the blog's "Diskussion" link (by the article's URL)
    /// or from a push or a mention (by the thread's root event).
    enum DiscussionRoute: Hashable {
        case article(URL)
        case thread(rootEventID: String)

        /// The article, for a route that names one.
        var articleURL: URL? {
            if case .article(let url) = self { return url }
            return nil
        }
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
        /// Search in these rooms; `current` is the open room, for the "this room" chip.
        case search([String], current: String?)
        /// An article's discussion (a thread in the Blog room) opened from the Threads list or a
        /// search: on top of them, so back returns there and not to the Blog (#468).
        case discussion(rootEventID: String)
        /// "Direkt" (hub#234): the conversations of two, and "Anfragen" on top. In #one only; the
        /// Foyer has it in its sidebar (`FoyerItem.directs`).
        case directs
        /// What a row of it opened.
        case direct(DirectRoute)
    }

    /// One step under "Direkt".
    enum DirectRoute: Hashable {
        /// "Anfragen": what others asked.
        case requests
        /// One of them, from a list of several.
        case request(String)
        /// One of the reader's own, waiting.
        case sent(String)
        /// A conversation, at a notification's message if there is one.
        case conversation(String, eventID: String?)

        var isConversation: Bool { if case .conversation = self { true } else { false } }

        /// The same without the message: what makes it another screen.
        var place: DirectRoute { if case .conversation(let id, _) = self { .conversation(id, eventID: nil) } else { self } }
    }

    /// A place in the chat: what a link, a mention, a search hit, a push or a row of "Für dich"
    /// opens (`open(_:from:)`). Each lands by where it was opened from and by the layout.
    enum Place: Hashable {
        /// A room as the reader left it.
        case room(String)
        /// A room, scrolled to one message: a mention or a message outside a thread.
        case message(roomID: String, eventID: String)
        case thread(ThreadRoute)
        /// An article's discussion: a thread in the Blog room.
        case discussion(rootEventID: String)

        /// Nil for a discussion: the Blog tab opens it.
        var roomID: String? {
            switch self {
            case .room(let id), .message(let id, _): id
            case .thread(let thread): thread.roomID
            case .discussion: nil
            }
        }
    }

    /// One step in "Für dich", on top of the list: whatever a row opens sits here, so back (the
    /// button or the swipe) returns to the list at the same place (issue 214). A push or a link
    /// still opens the place in its own tab.
    typealias ForYouRoute = Place

    /// Where a place was opened from.
    enum Origin {
        /// A tap on the screen: a link in a message, a search hit, a thread in a list. The tab in
        /// front decides: a thread stays in "Für dich", the Threads tab or the Foyer.
        case screen
        /// A row of "Für dich": a room or a message stays in "Für dich" too.
        case forYou
        /// A push: the place's own tab, whatever is in front.
        case outside
    }

    /// Every tab's stack and every selection: what back and a tap on a tab return to. One value,
    /// so a reset is one assignment and no list of paths can miss one (ios#391).
    struct Places: Equatable {
        /// #one: the hub at the root; Chat (the room bar and the open room), Videos or an episode
        /// pushed on it; in Chat a thread, the Threads list or a search on top. `.room` routes are
        /// not pushed any more; the room bar switches rooms.
        var chatPath: [ChatRoute] = []
        /// What the Foyer's sidebar has open: a room, or "Direkt".
        var foyerSelection: FoyerItem?
        /// The room the Foyer opened because the room list at the start did not have the last one
        /// yet; the last room still replaces it when the list brings it (ios#592).
        var foyerStandIn: FoyerItem?
        /// The Foyer's detail: a thread or a search on top of the open room, or what a row of
        /// "Direkt" opened on top of that list.
        var foyerPath: [ChatRoute] = []
        /// The Foyer in landscape: the thread open in a column beside the room, as Slack has it
        /// (Thorsten, 2026-12-10). Set only while `foyerThreadColumn`.
        var foyerThread: ThreadRoute?
        /// The Threads tab: a thread on top of the list (unused while the list and the thread
        /// stand side by side).
        var threadsPath: [ChatRoute] = []
        /// The Threads tab: the thread open beside the list, as the web chat has it (Thorsten,
        /// 2026-12-10).
        var threadsSelection: ThreadRoute?
        /// "Mediathek": the full list of episodes on top of the Mediathek.
        var mediathekPath: [ChatRoute] = []
        /// "Für dich": what a row opened, on top of the list (`ForYouRoute`).
        var forYouPath: [ForYouRoute] = []
        /// Blog: the open discussion on top of the blog.
        var blogPath: [DiscussionRoute] = []
        /// The search: a post or a discussion a hit opened, over the hits.
        var searchPath: [SearchRoute] = []
        /// Ich: the overview at the root, one of its pages on top (variant B, Thorsten 2026-12-06).
        var mePath: [MePage] = []

        /// A thread opened on one of its replies, moved to its real root wherever it is open.
        mutating func correctThread(roomID: String, from wrong: String, to root: String) {
            func fix(_ thread: ThreadRoute?) -> ThreadRoute? { thread?.corrected(roomID: roomID, from: wrong, to: root) }
            chatPath.correctThread(roomID: roomID, from: wrong, to: root)
            foyerPath.correctThread(roomID: roomID, from: wrong, to: root)
            threadsPath.correctThread(roomID: roomID, from: wrong, to: root)
            threadsSelection = fix(threadsSelection)
            foyerThread = fix(foyerThread)
            forYouPath = forYouPath.map { route in
                if case .thread(let thread) = route, let thread = fix(thread) { return .thread(thread) }
                return route
            }
        }
    }

    @Published var places = Places() {
        didSet {
            // Whether #one had its room open (Chat over the hub), kept with the last tab (hub#144).
            guard signedIn, remembersTab else { return }
            let inChat = places.chatPath.first == .chat
            if inChat != defaults.bool(forKey: Self.lastInChatKey) { defaults.set(inChat, forKey: Self.lastInChatKey) }
        }
    }

    @Published var tab: Tab = Router.startTab {
        didSet {
            if !visitedTabs.contains(tab) { visitedTabs.insert(tab) }
            if tab != oldValue { TabSwitchTrace.began("\(tab)") }
            // Anything but the launch's own choice ends it: the reader, a push, a link.
            if tab != launchPick { launchPick = nil }
            if signedIn, remembersTab, tab != .search, tab != oldValue {
                defaults.set(tab.rawValue, forKey: Self.lastTabKey)
            }
        }
    }

    // MARK: - The start tab (ios#541)

    /// The last tab a signed-in reader chose, reopened at the next launch (Thorsten, 2026-12-21:
    /// "merken wo der User zuletzt war").
    static let lastTabKey = "app.lastTab"
    /// #one had its room open, not the hub: the next launch opens the room again, the last one
    /// read (`lastRoomKey`). The Foyer opens that room by itself.
    static let lastInChatKey = "app.lastInChat"
    /// Where the last tab is kept: the standard defaults, a suite of their own in unit tests.
    private let defaults: UserDefaults
    /// The app keeps and reopens the last tab: always in a Release build; in a debug build not in
    /// a UI test, screenshot or performance run (`Router.remembersTabByDefault`).
    let remembersTab: Bool
    /// Someone is signed in (AppModel sets it): only their tab changes are kept.
    var signedIn = false
    /// The tab kept by the last launch, read once as this launch chose its tab.
    private var launchSaved: Tab?
    /// The last launch left #one with its room open (`lastInChatKey`).
    private var launchInChat = false
    /// The tab this launch chose, while nothing else has moved the app: the reader's tap, a push
    /// or a link clears it. While it is set, a layout or membership that settles later chooses
    /// again (a first launch learns the membership after the sync, an iPad its wide layout when
    /// the window appears).
    private var launchPick: Tab?

    /// The tab a signed-in launch opens on: the kept tab where this layout and role have it,
    /// otherwise #one, in the wide layout the Mediathek (Thorsten, 2026-12-21). `wide` is
    /// `Router.wide` (a member's wide layout), `member` `Router.isMember`. A kept tab this
    /// layout does not have is mapped as `wide`'s didSet maps it; the search never reopens.
    static func launchTab(saved: Tab?, wide: Bool, member: Bool) -> Tab {
        let fallback: Tab = wide ? .mediathek : .chat
        guard let saved else { return fallback }
        switch saved {
        case .blog: return .blog
        case .chat: return wide ? .foyer : .chat
        case .foyer, .threads, .mediathek: return wide ? saved : .chat
        case .forYou: return member ? .forYou : fallback
        // Ich is a sheet in the wide layout, not a tab.
        case .me: return member && !wide ? .me : fallback
        case .search: return fallback
        }
    }

    /// A signed-in launch, before the session shows (AppModel): the tab to open on. A push or a
    /// link that arrives afterwards still opens where it goes. Not in debug runs whose start tab
    /// a switch sets (IPHONEBLOG_START_TAB wins) or that do not remember tabs.
    func openSignedInLaunch() {
        guard remembersTab, !Self.startTabSet else { return }
        let kept = defaults.string(forKey: Self.lastTabKey)
        // "Direkt" had a tab of its own in one beta (hub#234); it stands in the Foyer.
        launchSaved = kept == "direct" ? .foyer : kept.flatMap(Tab.init(rawValue:))
        // #one's room counts where #one opens: kept as the last tab, or the default nothing was
        // kept against (a first launch's #one, left in a room, saved no tab).
        launchInChat = (launchSaved ?? .chat) == .chat && defaults.bool(forKey: Self.lastInChatKey)
        // The launch's choice replaces the wide layout's own first Mediathek.
        openedWide = true
        chooseLaunchTab()
    }

    /// The launch's tab for the layout and membership known now.
    private func chooseLaunchTab() {
        let pick = Self.launchTab(saved: launchSaved, wide: wide, member: isMember)
        // #one as it was left: its last room open, not the hub (hub#144).
        if pick == .chat, launchInChat, currentRoomID != nil, places.chatPath.isEmpty { places.chatPath = [.chat] }
        launchPick = pick
        tab = pick
    }

    /// A push looks for its room, though nothing is open yet: the launch chooses no other tab any more
    /// when the membership or the layout is known.
    func endLaunch() { launchPick = nil }

    /// A debug run's IPHONEBLOG_START_TAB: it opens that tab, never the kept one.
    private static var startTabSet: Bool {
        #if DEBUG
        return TestSwitches.value("IPHONEBLOG_START_TAB") != nil
        #else
        return false
        #endif
    }

    /// Release builds keep the last tab. A debug build does too, but not in a run the test tools
    /// started (any IPHONEBLOG_ switch: UI tests, screenshots, performance runs), so no test
    /// opens on a tab an earlier run kept. IPHONEBLOG_REMEMBER_TAB=1 turns it on for the UI test
    /// of the kept tab; =fresh also forgets the kept tab first, as a first launch would have none.
    nonisolated static var remembersTabByDefault: Bool {
        #if DEBUG
        let env = TestSwitches.environment
        if let remember = env["IPHONEBLOG_REMEMBER_TAB"] { return remember == "1" || remember == "fresh" }
        return !env.keys.contains { $0.hasPrefix("IPHONEBLOG_") }
        #else
        return true
        #endif
    }
    /// The tabs shown so far: a tab's screens are built when it is first shown, not at launch
    /// (MainView, 2026-11-21, docs/performance.md).
    @Published private(set) var visitedTabs: Set<Tab> = [Router.startTab]
    /// The room open in #one, remembered across launches: the tab opens the last room read.
    @Published var currentRoomID: String? = UserDefaults.standard.string(forKey: Router.lastRoomKey) {
        didSet {
            if let currentRoomID { UserDefaults.standard.set(currentRoomID, forKey: Router.lastRoomKey) }
            else { UserDefaults.standard.removeObject(forKey: Router.lastRoomKey) }
        }
    }
    private static let lastRoomKey = "one.lastRoom"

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

    /// An episode's page, over the screen it is opened from. A keyboard up there goes first: the
    /// page is a layer of the same window, and the keyboard would cover it (hub#171).
    func openEpisode(_ episode: Episode) {
        hideKeyboard()
        videoRequest = nil
        watching = episode
    }

    /// The room the #one tab shows on top: the open room, or the room of a thread on top. nil
    /// on the hub, the videos and the episodes. The search opened from here offers "Nur dieser
    /// Raum" for it (hub#53).
    var roomOnScreen: String? {
        switch places.chatPath.last {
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
    /// instead of "one" (MainView sets it from `LayoutMode.wideTabs`). Rooms and threads
    /// opened from anywhere then land in the Foyer, the room list in its sidebar.
    @Published var wide = false {
        didSet {
            guard wide != oldValue else { return }
            // The launch's tab for the layout now known, while the reader has not moved (ios#541).
            if launchPick != nil { return chooseLaunchTab() }
            // Otherwise (a sign-in after launch, a run that keeps no tab) the wide layout opens on
            // the Mediathek (Thorsten, 2026-12-10), once per launch, when membership makes the
            // layout wide and the reader is still on the start tab.
            if wide, !openedWide {
                openedWide = true
                if tab == Self.startTab, tab == .blog { tab = .mediathek }
            }
            turnDirects()
            if wide, tab == .chat { tab = .foyer }
            if wide, tab == .me { tab = .blog; showMe = true }
            if !wide, Self.wideTabs.contains(tab) { tab = .chat }
        }
    }

    /// What is open over the list "Direkt", nil where the layout's tab has another place open. The
    /// list is a step in #one and a row of the Foyer's sidebar; what it opened is the same path (hub#234).
    private var directPath: [ChatRoute]? {
        if wide { return places.foyerSelection == .directs ? places.foyerPath : nil }
        return places.chatPath.first == .directs ? Array(places.chatPath.dropFirst()) : nil
    }

    private func showDirects(_ path: [ChatRoute]) {
        if wide {
            chooseInFoyer(.directs)
            places.foyerPath = path
        } else {
            places.chatPath = [.directs] + path
        }
    }

    /// The layout has changed: what is open under "Direkt" stays open in the other one.
    private func turnDirects() {
        if wide, places.chatPath.first == .directs {
            showDirects(Array(places.chatPath.dropFirst()))
            places.chatPath = []
        } else if !wide, tab == .foyer, places.foyerSelection == .directs {
            showDirects(places.foyerPath)
            // The Foyer takes the last room again when it is back.
            chooseInFoyer(nil)
        }
    }

    /// Direct messages are on, in this build and on the server (ChatSession sets it): the Foyer's
    /// sidebar has the row "Direkt". It comes and goes while the app runs; going, it closes what is
    /// open there.
    @Published var hasDirects = false {
        didSet {
            guard oldValue, !hasDirects else { return }
            if places.chatPath.first == .directs { places.chatPath = [] }
            if places.foyerSelection == .directs { chooseInFoyer(nil) }
        }
    }

    /// The chat server offers this member the search for people (ServerOffer).
    @Published var hasMemberSearch = false
    /// And the list of one person's messages in their profile (PersonPosts).
    @Published var hasPersonPosts = false

    private var openedWide = false

    /// What the Foyer's sidebar has open: a room, or "Direkt" above them (hub#234).
    enum FoyerItem: Hashable {
        case room(String)
        case directs
    }
    /// The Foyer is wide enough for a thread column (FoyerTab measures it).
    @Published var foyerThreadColumn = false

    /// A row tapped in the Foyer's sidebar: opened from the top, a room kept as the last one, as
    /// #one's room bar does on the iPhone (ios#592).
    func chooseInFoyer(_ item: FoyerItem?) {
        places.foyerPath = []
        places.foyerThread = nil
        places.foyerStandIn = nil
        places.foyerSelection = item
        if case .room(let id)? = item { currentRoomID = id }
    }

    /// Nothing chosen yet: the room last read in #one, else the first one not locked, as before
    /// the Foyer listed locked rooms (#390). The list kept from the last launch may lack the last
    /// room; when the server's list brings it, the Foyer moves to it, once, and only while the
    /// stand-in is still open with nothing on top of it (ios#592).
    func openFirstFoyerRoom(in rooms: [ChatSession.OneRoom]) {
        let last = currentRoomID.flatMap { id in rooms.first { $0.id == id } }
        if places.foyerSelection == nil {
            guard let room = last ?? rooms.first(where: { !$0.locked }) ?? rooms.first else { return }
            places.foyerSelection = .room(room.id)
            places.foyerStandIn = last == nil && currentRoomID != nil ? .room(room.id) : nil
        } else if let standIn = places.foyerStandIn {
            let untouched = places.foyerSelection == standIn && places.foyerPath.isEmpty && places.foyerThread == nil
            if untouched, let last { places.foyerSelection = .room(last.id) }
            if !untouched || last != nil { places.foyerStandIn = nil }
        }
    }

    /// The Foyer with a room open, `routes` on top.
    private func showInFoyer(_ roomID: String, with routes: [ChatRoute] = []) {
        currentRoomID = roomID
        places.foyerSelection = .room(roomID)
        places.foyerThread = nil
        if foyerThreadColumn, routes.count == 1, case .thread(let thread) = routes[0] {
            places.foyerPath = []
            places.foyerThread = thread
        } else {
            places.foyerPath = routes
        }
        tab = .foyer
    }

    /// What a row of "Für dich" opens: on top of the list, or in the wide layout beside it,
    /// replacing what was open there (Thorsten, 2026-12-10, as the web chat).
    private func pushForYou(_ route: ForYouRoute) {
        if wide { places.forYouPath = [route] } else { places.forYouPath.append(route) }
    }

    /// The Mediathek's "Alle": on top of the tab it stands in.
    func openVideosList() {
        if tab == .mediathek { places.mediathekPath.append(.videos) } else { places.chatPath.append(.videos) }
    }

    /// The Blog page to its start (BlogWebModel.goHome); MainView sets it.
    var blogHome: (() -> Void)?

    /// A tap on a tab. The selected Blog tab tapped again leads back: first out of an open
    /// discussion, then to the Blog list, and on the list to its top (ios#371 on the iPad, ios#481
    /// on the iPhone too, as iOS tabs do; the iPhone's logo stays a second way).
    func select(_ new: Tab) {
        launchPick = nil
        if new == tab, new == .blog {
            if places.blogPath.isEmpty { blogHome?() } else { places.blogPath = [] }
        }
        tab = new
    }
    /// The Blog room's ID once known, so a push or a link into it opens the Blog tab.
    var blogRoomID: String?
    /// The discussion thread of each article opened in the Blog tab, once DiscussionView found
    /// it: an article's discussion on top of the stack is on screen too (isOnScreen).
    var articleRoots: [URL: String] = [:]

    /// The page in a sheet: the blog's own, and in the beta app any other in Safari's view (the live
    /// app opens that one in Safari, hub#190). Never a way to buy #one (App Review 3.1.3(f),
    /// `BlogLinks.isPurchase`): a chat link, a profile's link or a search hit there opens nothing.
    @Published var presentedURL: URL? {
        didSet {
            guard let url = presentedURL else { return }
            if BlogLinks.isPurchase(url, blogHost: nil) {
                presentedURL = nil
            } else if LinkOpener.leavesTheApp(url) {
                presentedURL = nil
                LinkOpener.open(url)
            }
        }
    }

    /// Opens an untrusted external URL safely: web, mail and phone links go to `LinkOpener`,
    /// other schemes nowhere.
    func openExternal(_ url: URL, open: @MainActor (URL) -> Void = { LinkOpener.open($0) }) {
        switch url.scheme?.lowercased() {
        case "http", "https", "mailto", "tel":
            open(url)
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
    /// The tab the search was opened from: its back button returns there (#313).
    var tabBeforeSearch: Tab = .blog
    /// A person's profile sheet; `shareNow` opens "Kontaktdaten teilen" in it at once,
    /// `asksNow` the request for a direct message, and the profile is not shown at all.
    struct Person: Identifiable, Hashable {
        let userID: String
        let shareNow: Bool
        var asksNow = false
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
    /// "Aufholen" (hub#202): the stack over every tab, and what was opened from a card.
    @Published var catchUpOpen = false
    @Published var catchUpPath: [ChatRoute] = []

    func openCatchUp() {
        catchUpPath = []
        catchUpOpen = true
    }

    func closeCatchUp() {
        catchUpOpen = false
        catchUpPath = []
    }
    /// Für dich's badge: its unread notifications, in messages (ios#413). The #one tab carries
    /// none; its tiles show what is new. ChatSession keeps it current; MainView observes only the
    /// router, so it lives here.
    @Published var forYouBadge = 0
    /// The mark on "Direkt", #one's tile and the Foyer's row: its conversations' unread messages, else
    /// a dot for a request (hub#234). The number repeats what "Für dich" counts and is never added to it.
    @Published var directMark = ChatNews.Mark.none
    /// The small dot on the tab "one", the Foyer on the iPad: a new request waits.
    @Published var oneDot = false
    /// Whether a room is a conversation of two: those open under "Direkt" from anywhere but a row
    /// of "Für dich", and never as a room of #one. ChatSession sets it.
    var isConversation: (_ roomID: String) -> Bool = { _ in false }
    /// Whether a place in this room has to wait, because nobody knows the room here; it calls the last
    /// argument once it does (RoomFinder). ChatSession sets it.
    var looksFor: (_ roomID: String, _ origin: Origin, _ open: @escaping @MainActor () -> Void) -> Bool = { _, _, _ in false }
    /// The mark on "Threads", the hub's tile and the iPad's tab. SessionNews keeps it current.
    @Published var threadsMark = ChatNews.Mark.none
    /// What the app last wrote on its icon: the same number (ios#413), for the UI tests.
    @Published var iconBadge = 0
    /// Whether the server has answered about #one since the sign-in (or the warm start knew it):
    /// until then #one shows that it loads, not "Kein Zugang zu #one" (ios#572).
    @Published var membershipKnown = false
    /// A #one member: only members see #one-Chat and @Mentions (Thorsten, 2026-11-16). Set by
    /// ChatSession whenever membership changes, so the tabs follow without a restart.
    @Published var isMember = false {
        didSet {
            // The launch's tab for the membership now known (a first launch learns it after the
            // sync), while the reader has not moved (ios#541).
            if isMember != oldValue, launchPick != nil { return chooseLaunchTab() }
            if !isMember, tab == .forYou || tab == .me || Self.wideTabs.contains(tab) { tab = .chat }
        }
    }

    /// Debug screenshot runs open a discussion (IPHONEBLOG_START_DISCUSSION=<root event>), a room
    /// (IPHONEBLOG_START_ROOM=<room>) or a thread (IPHONEBLOG_START_THREAD=<room>|<root event>).
    /// `defaults` keeps the last tab, and `remembersTab` says whether the app keeps and reopens
    /// it (unit tests pass their own).
    init(defaults: UserDefaults = .standard, remembersTab: Bool = Router.remembersTabByDefault) {
        self.defaults = defaults
        self.remembersTab = remembersTab
        #if DEBUG
        // The UI test of the kept tab starts as a first launch would, with none kept.
        if TestSwitches.value("IPHONEBLOG_REMEMBER_TAB") == "fresh" {
            defaults.removeObject(forKey: Self.lastTabKey)
            defaults.removeObject(forKey: Self.lastInChatKey)
        }
        applyStart(TestSwitches.environment, atLaunch: true)
        #endif
    }

    #if DEBUG
    /// The start place of a debug run, from the launch environment or, in a running app, from a
    /// UI test's start link (`TestStart`): the tab, then a discussion, a profile, a room or a
    /// thread. A link first clears every screen and sheet the last test left open, so a UI test
    /// that shares a running app starts where a fresh launch would (docs/ui-tests.md).
    func applyStart(_ env: [String: String], atLaunch: Bool = false) {
        if !atLaunch {
            LinkOpener.close()
            presentedURL = nil
            blogPageRequest = nil
            profile = nil
            moderation = nil
            gifPick = nil
            notice = nil
            showSignIn = false
            watching = nil
            videoRequest = nil
            places = Places()
            launchPick = nil
            tab = Router.tab(named: env["IPHONEBLOG_START_TAB"])
        }
        if let root = env["IPHONEBLOG_START_DISCUSSION"], !root.isEmpty {
            places.blogPath = [.thread(rootEventID: root)]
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
            places.chatPath = [.chat]
        }
        // Tests and pictures: the stack open at the start (hub#202).
        if env["IPHONEBLOG_START_CATCHUP"] == "1" { catchUpOpen = true }
        if let value = env["IPHONEBLOG_START_THREAD"], case let parts = value.split(separator: "|"), parts.count == 2 {
            currentRoomID = String(parts[0])
            let thread = ChatRoute.thread(ThreadRoute(roomID: String(parts[0]), rootEventID: String(parts[1])))
            places.chatPath = [.chat, thread]
        }
    }

    static func tab(named name: String?) -> Tab {
        switch name {
        case "chat": return .chat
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

    /// The tab before anyone is known: the Blog, where a signed-out reader stays; a signed-in
    /// launch then chooses its own (`openSignedInLaunch`). Debug screenshot and UI test runs set it
    /// (IPHONEBLOG_START_TAB=blog|chat|foryou|me), and it wins there.
    private static var startTab: Tab {
        #if DEBUG
        return tab(named: TestSwitches.value("IPHONEBLOG_START_TAB"))
        #else
        return .blog
        #endif
    }

    /// The tab a room, thread or message opens in: always "one". (#two, on the branch `two`,
    /// had a second chat tab here; docs/two.md.)
    func chatTab(outside: Bool = false) -> Tab {
        return .chat
    }

    /// The room bar's stack of a chat tab, with `routes` on top of the open room.
    private func showRoom(in target: Tab, with routes: [ChatRoute] = []) {
        tab = target
        places.chatPath = [.chat] + routes
    }

    /// Opens a place where it lands from `origin`:
    ///
    /// | Place | "Für dich" in front (not a push) | Wide layout | Otherwise |
    /// |---|---|---|---|
    /// | room, message | on top of the list, from a row only | the Foyer, the room chosen | #one: the room under the room bar |
    /// | thread | on top of the list | the Threads tab beside its list, the Foyer over or beside its room; elsewhere the Foyer | #one: over a Threads list or search on top, else over its room |
    /// | discussion | on top of the list, from a row only | the Blog tab | the Blog tab |
    ///
    /// A conversation of two opens over the list "Direkt", in #one or the Foyer, a push for it
    /// included; from a row of "Für dich" on top of that list, as a room does.
    ///
    /// A room that neither #one's list has nor is a conversation opens nothing yet: it is looked for
    /// first (`looksFor`), so nobody lands in another room. A row of "Für dich" opens its room by
    /// itself, on top of the list.
    ///
    /// The Blog room has no room screen: its rooms and messages open the Blog tab's list, its
    /// threads the article's discussion there.
    ///
    /// While "Aufholen" is open it covers every tab: a room or a thread opened in it goes on top of
    /// it, so back leads down to the same card; for everything else it closes first (`catchUpPath(to:)`).
    func open(_ place: Place, from origin: Origin = .screen) {
        // A push or a link wins over the launch's tab, even where it opens that same tab.
        launchPick = nil
        LinkOpener.close()
        if origin != .forYou, !opensOverList(place, from: origin), let roomID = place.roomID,
           looksFor(roomID, origin, { [weak self] in self?.open(place, from: origin) }) { return }
        if let route = conversationRoute(place) {
            guard origin == .forYou, tab == .forYou else { return openDirect(route) }
            if case .thread(let thread) = place { return pushForYou(.room(thread.roomID)) }
            return pushForYou(place)
        }
        let outside = origin == .outside
        if catchUpOpen {
            // From outside only what is on screen there already: it stays, moved to the message.
            if let path = catchUpPath(to: place), !outside || path == catchUpPath {
                catchUpPath = path
                if case .message(let roomID, let eventID) = place {
                    ChatScreens.provider(for: tab).focus(roomID: roomID, eventID: eventID, isNews: outside)
                }
                return
            }
            closeCatchUp()
        }
        // From "Für dich" the place goes on top of it, so back returns to "Für dich" (2026-12-06:
        // back from a thread landed in the room; issue 214: from a discussion in the Blog tab).
        if !outside, tab == .forYou, let route = forYouRoute(place, from: origin) {
            return pushForYou(route)
        }
        switch place {
        case .room(let roomID):
            showRoom(roomID, outside: outside)
        case .message(let roomID, let eventID):
            showRoom(roomID, outside: outside)
            ChatScreens.provider(for: tab).focus(roomID: roomID, eventID: eventID, isNews: outside)
        case .thread(let thread):
            showThread(thread, outside: outside)
        case .discussion(let root):
            tab = .blog
            places.blogPath = [.thread(rootEventID: root)]
        }
    }

    /// The stack of an open "Aufholen" with `place` on top: back at it where it is in the stack
    /// already, since a room's title in its thread leads to that room. Nil for what belongs to the
    /// Blog tab.
    private func catchUpPath(to place: Place) -> [ChatRoute]? {
        let route: ChatRoute
        switch place {
        case .room(let roomID) where roomID != blogRoomID, .message(let roomID, _) where roomID != blogRoomID: route = .room(roomID)
        case .thread(let thread) where thread.roomID != blogRoomID: route = .thread(thread)
        default: return nil
        }
        if let open = catchUpPath.firstIndex(of: route) { return Array(catchUpPath[...open]) }
        return catchUpPath + [route]
    }

    /// `place` in a conversation of two, nil for everything else. A conversation has no threads: a
    /// push for a reply in one opens the conversation.
    private func conversationRoute(_ place: Place) -> DirectRoute? {
        switch place {
        case .room(let roomID): isConversation(roomID) ? .conversation(roomID, eventID: nil) : nil
        case .message(let roomID, let eventID): isConversation(roomID) ? .conversation(roomID, eventID: eventID) : nil
        case .thread(let thread): isConversation(thread.roomID) ? .conversation(thread.roomID, eventID: nil) : nil
        case .discussion: nil
        }
    }

    /// "Direkt", #one's tile or the Foyer's row: the conversations and requests (hub#234).
    func openDirects() {
        showDirects([])
        tab = wide ? .foyer : .chat
    }

    /// A conversation or a request, over the list "Direkt".
    func openDirect(_ route: DirectRoute) {
        launchPick = nil
        LinkOpener.close()
        if catchUpOpen { closeCatchUp() }
        let home = wide ? Tab.foyer : .chat
        var path = tab == home ? directPath ?? [] : []
        switch path.last {
        // Open already: it stays, moved to the message.
        case .direct(let top)? where top.place == route.place: path[path.count - 1] = .direct(route)
        case nil, .direct(.requests)?: path.append(.direct(route))
        default: path = [.direct(route)]
        }
        showDirects(path)
        tab = home
    }

    /// A request is done: the conversation in its place, or back to what is left.
    func replaceRequest(with room: String?) {
        guard let path = directPath, case .direct(let open)? = path.last, !open.isConversation else { return }
        showDirects(room.map { [.direct(.conversation($0, eventID: nil))] } ?? Array(path.dropLast()))
    }

    /// The conversation was left: back to the list, wherever it was open.
    func closeConversation(_ roomID: String) {
        let isIt = { (route: ChatRoute) -> Bool in if case .direct(.conversation(roomID, _)) = route { true } else { false } }
        places.chatPath.removeAll(where: isIt)
        places.foyerPath.removeAll(where: isIt)
        places.forYouPath.removeAll { if case .conversation(roomID, _)? = conversationRoute($0) { true } else { false } }
    }

    /// A thread from the iPhone's Threads list or its search goes on top of them (`showThread`): no room
    /// shows under it, so none has to be known. A room an admin took out of #one keeps its members, and
    /// its threads stay in the list (ios#694).
    private func opensOverList(_ place: Place, from origin: Origin) -> Bool {
        guard case .thread = place, origin == .screen, !wide, tab == .chat else { return false }
        return chatTop?.isListOrSearch == true
    }

    /// What `place` puts on top of "Für dich", or nil where it opens in its own tab: a thread
    /// from any tap, a room, a message or a discussion only from a row of the list.
    private func forYouRoute(_ place: Place, from origin: Origin) -> ForYouRoute? {
        switch place {
        case .thread(let thread):
            return thread.roomID == blogRoomID ? .discussion(rootEventID: thread.rootEventID) : place
        case .room(let roomID), .message(let roomID, _):
            return origin == .forYou && roomID != blogRoomID ? place : nil
        case .discussion:
            return origin == .forYou ? place : nil
        }
    }

    private func showRoom(_ roomID: String, outside: Bool) {
        if roomID == blogRoomID {
            tab = .blog
            places.blogPath = []
            return
        }
        if wide { return showInFoyer(roomID) }
        currentRoomID = roomID
        showRoom(in: chatTab(outside: outside))
    }

    private func showThread(_ thread: ThreadRoute, outside: Bool) {
        let isBlog = thread.roomID == blogRoomID
        let route = ChatRoute.thread(thread)
        // From the Threads list, beside it; in the Foyer, over the open room or beside it.
        if !outside, tab == .threads {
            // At once, no animation: a fade of the whole thread ran at a low frame rate
            // (Thorsten, 2026-12-10).
            var instant = Transaction(animation: nil)
            instant.disablesAnimations = true
            withTransaction(instant) { places.threadsSelection = thread }
            return
        }
        if !outside, tab == .foyer, !isBlog, places.foyerSelection != .directs {
            if foyerThreadColumn { places.foyerThread = thread } else { places.foyerPath.append(route) }
            return
        }
        // Anywhere else in the wide layout: in the Foyer, over its room.
        if wide, !isBlog { return showInFoyer(thread.roomID, with: [route]) }
        // An article's discussion from the Threads list or a search in #one: on top of them, so
        // back returns to the list, like a history (#468). From anywhere else the Blog tab.
        if isBlog, !outside, tab == chatTab(outside: false), let top = chatTop, top.isListOrSearch {
            let discussion = ChatRoute.discussion(rootEventID: thread.rootEventID)
            places.chatPath.append(discussion)
            return
        }
        if isBlog {
            tab = .blog
            places.blogPath = [.thread(rootEventID: thread.rootEventID)]
            return
        }
        let target = chatTab(outside: outside)
        // From the Threads list or a search, the thread goes on top, so back returns there.
        let top = places.chatPath.last
        switch top {
        case .threads?, .search?:
            tab = target
            places.chatPath.append(route)
            return
        default: break
        }
        // Otherwise over its room, so back leads into the room.
        currentRoomID = thread.roomID
        showRoom(in: target, with: [route])
    }

    /// Chat from the hub: the tile, "Alle", or a row of "Gerade aktiv" (that room).
    func openChat(roomID: String? = nil) {
        if let roomID { currentRoomID = roomID }
        if wide, let id = currentRoomID { return showInFoyer(id) }
        tab = .chat
        places.chatPath = [.chat]
    }

    func openThreadsList() {
        if wide { tab = .threads; return }
        places.chatPath.append(.threads)
    }

    /// The top of the chat tab's stack.
    private var chatTop: ChatRoute? {
        return places.chatPath.last
    }

    /// The timeline the reader sees: the top of the visible tab's stack. Only it sends read
    /// receipts ("read up to here" must not reach messages nobody had on screen).
    func isOnScreen(roomID: String, threadRootEventID: String?) -> Bool {
        if isCovered { return false }
        // Over the stack only what a card opened reads; the cards themselves read nothing (C33).
        if catchUpOpen {
            switch catchUpPath.last {
            case .room(let id)?: return threadRootEventID == nil && id == roomID
            case .thread(let thread)?: return thread.roomID == roomID && thread.rootEventID == threadRootEventID
            case .discussion(let root)?: return roomID == blogRoomID && root == threadRootEventID
            default: return false
            }
        }
        switch tab {
        case .chat:
            switch places.chatPath.last {
            case .chat?: return threadRootEventID == nil && currentRoomID == roomID
            case .room(let id)?: return threadRootEventID == nil && id == roomID
            case .thread(let thread)?: return thread.roomID == roomID && thread.rootEventID == threadRootEventID
            case .discussion(let root)?: return roomID == blogRoomID && root == threadRootEventID
            case .direct(.conversation(let id, _))?: return threadRootEventID == nil && id == roomID
            default: return false
            }
        case .forYou:
            switch places.forYouPath.last {
            case .thread(let thread)?: return thread.roomID == roomID && thread.rootEventID == threadRootEventID
            case .message(let id, _)?, .room(let id)?: return threadRootEventID == nil && id == roomID
            case .discussion(let root)?: return roomID == blogRoomID && root == threadRootEventID
            case nil: return false
            }
        case .threads:
            guard let open = places.threadsSelection else { return false }
            return open.roomID == roomID && open.rootEventID == threadRootEventID
        case .foyer:
            // The thread in the column beside the room (landscape iPad) is on screen too: it sent
            // no receipt and stayed "neu" here and on the web (ios#377).
            if let open = places.foyerThread, places.foyerPath.isEmpty, threadRootEventID != nil {
                return open.roomID == roomID && open.rootEventID == threadRootEventID
            }
            switch places.foyerPath.last {
            case .thread(let thread)?: return thread.roomID == roomID && thread.rootEventID == threadRootEventID
            case .direct(.conversation(let id, _))?: return threadRootEventID == nil && id == roomID
            case nil:
                if case .room(let id)? = places.foyerSelection { return threadRootEventID == nil && id == roomID }
                return false
            default: return false
            }
        case .blog:
            switch places.blogPath.last {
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

    /// A page, a sheet or the sign-in lies over the tabs.
    private var isCovered: Bool {
        presentedURL != nil || LinkOpener.coversTheApp || profile != nil || moderation != nil || showSignIn
    }

    /// "Anfragen" is what the reader looks at: its tab is in front and nothing it opened lies on top.
    /// SwiftUI does not say so: a tab left behind gets no `onDisappear`.
    var showsRequests: Bool {
        if isCovered || catchUpOpen { return false }
        return switch tab {
        case .chat: places.chatPath.last == .direct(.requests)
        case .foyer: places.foyerPath.last == .direct(.requests)
        default: false
        }
    }

    func openSearch(in roomIDs: [String], current: String? = nil) {
        if wide, tab == .foyer { places.foyerPath.append(.search(roomIDs, current: current)); return }
        places.chatPath.append(.search(roomIDs, current: current))
    }

    /// A thread was opened on one of its replies: the route takes the real root, so the timeline
    /// and its receipts name the thread the server knows (ResolvedThreadScreen). Also on the stack
    /// of "Aufholen" over the tabs (ios#654).
    func correctThread(roomID: String, from wrong: String, to root: String) {
        places.correctThread(roomID: roomID, from: wrong, to: root)
        catchUpPath.correctThread(roomID: roomID, from: wrong, to: root)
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
            // A #one episode's passage plays in its episode page; an article's own video (no
            // `episode`, ADR-0010) is not in the episode list, so its article opens at the
            // second, where the website's player starts (ios#479: "Video nicht gefunden").
            let page = hit.deepLink ?? hit.url
            if chat, hit.episode != nil, let postID = hit.postID {
                return .video(postID: postID, seconds: hit.seconds ?? 0, page: page)
            }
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

    /// Puts the keyboard away; tests count it instead.
    var hideKeyboard: () -> Void = {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// Opens a search hit's target; `.outside` is the caller's (Safari). The search field's
    /// keyboard goes first: it stayed up behind the page a hit opened (ios#479).
    func open(hit target: SearchTarget) {
        if target != .nothing { hideKeyboard() }
        switch target {
        case .blogPage(let url):
            // Over the search, as a video opens: back returns to the hits, not to the Blog tab's
            // page before (#323).
            tab = .search
            places.searchPath = [.post(url)]
        case .video(let postID, let seconds, let page):
            // Over the search, so closing the page returns to the hits.
            videoRequest = VideoRequest(postID: postID, seconds: seconds, page: page)
        case .message(let roomID, let eventID):
            open(.message(roomID: roomID, eventID: eventID))
        case .thread(let roomID, let root):
            open(.thread(ThreadRoute(roomID: roomID, rootEventID: root)))
        case .discussion(let root):
            open(.discussion(rootEventID: root))
        case .outside, .nothing:
            break
        }
    }

    /// Back to a clean state after signing out; the Blog tab stays readable.
    func reset() {
        // The next account starts as a first launch would, not on this one's last tab.
        signedIn = false
        launchPick = nil
        defaults.removeObject(forKey: Self.lastTabKey)
        defaults.removeObject(forKey: Self.lastInChatKey)
        watching = nil
        videoRequest = nil
        currentRoomID = nil
        tab = .blog
        // Every stack and selection, the wide layout's too (#380): the next account starts on
        // nothing of this one's.
        places = Places()
        blogRoomID = nil
        showMe = false
        forYouBadge = 0
        hasDirects = false
        hasMemberSearch = false
        hasPersonPosts = false
        directMark = .none
        oneDot = false
        isConversation = { _ in false }
        looksFor = { _, _, _ in false }
        threadsMark = .none
        iconBadge = 0
        isMember = false
        membershipKnown = false
        moderation = nil
        profile = nil
    }
}

extension MentionsModel.Mention {
    /// A row from before the Blog room was known says "a room" for it: its discussion all the same.
    func chatPlace(blogRoomID: String?) -> Router.Place {
        if roomID == blogRoomID, case .room = place { return .discussion(rootEventID: threadRoot ?? id) }
        return chatPlace
    }

    /// Where a mention was said: a thread reply its thread, an article's discussion the
    /// discussion, a room message the room scrolled to it.
    var chatPlace: Router.Place {
        switch place {
        case .channel(let roomID, let root?, _): .thread(Router.ThreadRoute(roomID: roomID, rootEventID: root))
        case .channel(let roomID, nil, _), .room(let roomID, _): .message(roomID: roomID, eventID: id)
        case .discussion(let root, _): .discussion(rootEventID: root)
        }
    }
}

extension Router.ChatRoute {
    /// The Threads list or a search: what an opened thread or discussion goes on top of.
    var isListOrSearch: Bool {
        switch self {
        case .threads, .search: true
        default: false
        }
    }
}

private extension Router.ThreadRoute {
    /// Its real root, if this is the thread opened on the reply `wrong`.
    func corrected(roomID: String, from wrong: String, to root: String) -> Self {
        guard self.roomID == roomID, rootEventID == wrong else { return self }
        return Self(roomID: roomID, rootEventID: root, mention: mention)
    }
}

private extension [Router.ChatRoute] {
    mutating func correctThread(roomID: String, from wrong: String, to root: String) {
        self = map { route in
            if case .thread(let thread) = route { return .thread(thread.corrected(roomID: roomID, from: wrong, to: root)) }
            return route
        }
    }
}
