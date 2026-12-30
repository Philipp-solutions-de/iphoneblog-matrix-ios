//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// ChatKit's public face: the only types the app uses. Everything else in this framework is
// Element X's code (Vendor/ElementX) or a small replacement for a part we left out (Shim/).
// The app talks to it through App/Sources/Bridge (docs/architecture.md, "Kept apart").

import Combine
import Compound
import MatrixRustSDK
import SwiftUI

/// What ChatKit tells the app without a host: posted on the main queue.
public enum ChatKitEvents {
    /// A message was deleted from this phone; `userInfo["eventID"]` names its event.
    public static let messageDeleted = Notification.Name("ChatKit.messageDeleted")
}

/// What ChatKit asks of the app, the one channel between them (ios#401): navigation and links,
/// and the signed-in account's answers. The app owns the navigation, so a thread opens wherever
/// the app puts threads (a pushed screen on iPhone, a column on iPad). Each screen gets a host;
/// ChatKit's lookups outside a screen ask the account's (`ChatKitAccount`), which the sign-out
/// drops with every answer of that account.
@MainActor
public protocol ChatKitHost: AnyObject {
    /// The reader tapped "n replies" under a message, or chose "Reply in thread".
    func openThread(roomID: String, rootEventID: String)
    /// A link or pill that names another room.
    func openRoom(roomID: String)
    /// The reader tapped a sender's name or avatar.
    func openUser(userID: String)
    /// A web link in a message. The app decides where it opens.
    func openURL(_ url: URL)
    /// A short notice for something ChatKit does not offer.
    func showMessage(_ text: String)
    /// "Melden" in a message's menu (App Review 1.2): the app asks why and reports it.
    func reportMessage(roomID: String, eventID: String)
    /// "GIFs aus dem Chat" in the + menu: the app shows its library and calls `send` with the
    /// GIF picked, which ChatKit sends into the room or thread the composer belongs to.
    func pickGIF(roomID: String, send: @escaping @MainActor (ChatGIF) -> Void)

    // The account's answers (`ChatKitAccount.host`).

    /// A long press on a sender's name or avatar: "Kontaktdaten teilen" with this person
    /// (the app shows nothing for the reader's own name).
    func shareContact(userID: String)
    /// Writing to this person from the member sheet; nil: not offered (ChatMemberMessage).
    func messageOffer(to userID: String) async -> ChatMessageOffer?
    /// The reader saw a timeline up to here: the room, the thread root (nil for the room's own
    /// timeline), the newest event seen, and whether its receipt is private. The app sends the
    /// receipt (ios#551) and shows it read at once (`ChatKitReadState`).
    func didSee(roomID: String, threadRootEventID: String?, eventID: String, isPrivate: Bool)
    /// A room was opened: its "ungelesen" mark goes. `isMarkedUnread`: the room's own flag.
    func didOpenRoom(roomID: String, isMarkedUnread: Bool)
    /// Who types in this room now, by user ID; nil without an answer (ChatTypingNames).
    func typing(roomID: String) async -> [String]?
    /// The reader marked something read: a thread, or "Alles gelesen" for a room's threads.
    /// `newest`: the thread's latest reply as the list shows it.
    func markRead(_ reading: ChatNews.Reading, roomID: String, newest: (eventID: String, date: Date)?)
    /// The pause before something that got no answer is asked again (AskAgain): not in the background,
    /// and not while the app's own requests pause after an error (ios#608).
    func waitToAskAgain(_ pause: Duration) async
    /// Whether this timeline (room, thread root or nil) is the screen the reader sees now: a
    /// timeline kept alive behind another tab or screen sends no read receipt.
    func isOnScreen(roomID: String, threadRootEventID: String?) -> Bool
    /// Whether a room's composer offers "GIFs aus dem Chat" (#one rooms and their threads, never
    /// the Blog room).
    func offersGIFs(roomID: String) -> Bool
    /// Whether a GIF (by the SHA-256 of its file) needs tags for the library.
    func gifNeedsTags(sha256: String) async -> Bool
    /// Adds tags to a GIF after it was sent.
    func tagGIF(sha256: String, tags: [String]) async
    /// "jubeln, facepalm" as tags, or why not (the server's rules).
    func parseGIFTags(_ text: String) -> (tags: [String], problem: String?)
    /// Whether a room (and its threads) takes text only (`ChatTextOnly`).
    func isTextOnly(roomID: String) -> Bool
    /// Whether a room's threads are article discussions (the Blog room, `ChatMentionScope`).
    func isDiscussionRoom(roomID: String) -> Bool
    /// Everyone who replied in a discussion (not the bot's start post, not a deleted reply).
    func discussionParticipants(roomID: String, rootEventID: String) async -> Set<String>
    /// Fetch a thread's name (at most once a minute per thread); it arrives in
    /// `ChatKitThreadNames.names`. A thread card in the channel asks on appear.
    func loadThreadName(roomID: String, rootEventID: String)
    /// Whether the reader may name this thread (the app's rule, ThreadNames).
    func mayRenameThread(roomID: String, rootEventID: String) async -> Bool
    /// Names a thread; an empty name removes it.
    func renameThread(roomID: String, rootEventID: String, to name: String) async throws
    /// Flags (`true`) or clears a thread's "ungelesen" mark; the answer comes back in
    /// `ChatThreadMarks.marked`.
    func markThread(roomID: String, rootEventID: String, marked: Bool)
    /// Reads the marks again (the Threads list opened; the web may have set one).
    func refreshThreadMarks()
    /// The thread replies the bot erased (Konto löschen), from `de.iphoneblog.deleted` with the
    /// root as state key; `ChatErasedReplies` shows a row for each.
    func erasedReplies(roomID: String, rootEventID: String) async -> [ChatErasedReply]
}

/// The signed-in account's host: what ChatKit asks outside a screen (a read receipt, the
/// composer's GIF and text-only rules, thread names, marks and notifications). The app starts it
/// with the account and ends it at the sign-out; nothing of the last account answers after that.
@MainActor
public enum ChatKitAccount {
    /// Held for as long as the account is signed in; the app's adapter holds the app weakly.
    static var host: ChatKitHost?
    @MainActor static weak var session: ChatKitSession?

    public static func start(host: ChatKitHost) { self.host = host }
    public static func end() { host = nil }
}

/// The device's own network, as the app watches it. "Threads" waits for no answer without one (ios#596).
@MainActor
public enum ChatKitNetwork {
    public static let isOffline = CurrentValueSubject<Bool, Never>(false)
}

/// The app's look for ChatKit: our own views read `ChatKitStyle.current`, Element X's views read
/// Compound's design tokens, which are recoloured here. Call once at app start.
public enum ChatKitTheme {
    @MainActor
    public static func apply(_ style: ChatKitStyle) {
        registerMentionPills()
        ChatKitStyle.current = style
        let c = style.colors
        let colors = Color.compound
        // Text and canvas.
        colors.override(\.textPrimary, with: c.ink)
        colors.override(\.textSecondary, with: c.ink2)
        colors.override(\.bgCanvasDefault, with: c.background)
        // Links, buttons and accents: teal.
        colors.override(\.textActionAccent, with: c.accent)
        colors.override(\.textLinkExternal, with: c.accent)
        colors.override(\.iconAccentPrimary, with: c.accentBright)
        colors.override(\.iconAccentTertiary, with: c.accentBright)
        // The send button and the edit's checkmark: the style's send colour (neutral in the app).
        colors.override(\.bgAccentRest, with: c.send)
        colors.override(\.bgAccentHovered, with: c.send)
        colors.override(\.bgAccentPressed, with: c.send)
        colors.override(\.bgActionPrimaryRest, with: c.accent)
        // The Neu divider's lines (ReadMarkerRoomTimelineView): Compound's own green otherwise,
        // which showed as teal inside #one (OneHubUITests, 2026-11-30).
        colors.override(\.borderAccentPrimary, with: c.accent)
        // Reactions: yours on soft teal with a teal edge, others' on the raised surface.
        colors.override(\.bgSubtlePrimary, with: c.accentSoft)
        colors.override(\.borderInteractivePrimary, with: c.accent)
        colors.override(\.bgSubtleSecondary, with: c.surface)
        // Mentions of you: white on solid teal. Others' mentions: Shim/LeftOut.swift, MentionPillColors.
        colors.override(\.bgBadgeAccent, with: c.highlightSoft)
        colors.override(\.textBadgeAccent, with: c.highlight)
        // Raised canvas (sheets, menus) and dividers, so dark mode sits on the blog's #111.
        colors.override(\.bgCanvasDefaultLevel1, with: c.surface)
        colors.override(\.bgSubtleSecondaryLevel0, with: c.surface)
        colors.override(\.borderInteractiveSecondary, with: c.line)
        // UIKit parts (the timeline's table view, its separators) read Compound's UIColor tokens.
        // A UIColor made from these Colors keeps their light and dark variants.
        let ui = UIColor.compound
        ui.override(\.bgCanvasDefault, with: UIColor(c.background))
        ui.override(\.textPrimary, with: UIColor(c.ink))
        ui.override(\.textSecondary, with: UIColor(c.ink2))
        ui.override(\.iconTertiary, with: UIColor(c.ink3))
        ui.override(\.borderInteractiveSecondary, with: UIColor(c.line))
    }

    /// Element X's app delegate registers the view that draws a mention as a name pill.
    private static var pillsRegistered = false
    @MainActor
    private static func registerMentionPills() {
        guard !pillsRegistered else { return }
        NSTextAttachment.registerViewProviderClass(PillAttachmentViewProvider.self, forFileType: InfoPlistReader.main.pillsUTType)
        pillsRegistered = true
    }
}

/// One signed-in account's chat screens. The app creates it after sign-in, beside its own room
/// list, and keeps it for the session.
@MainActor
public final class ChatKitSession {
    let userSession: ChatUserSession
    let clientProxy: ChatClientProxy
    let roomListService: RoomListService
    let analytics: AnalyticsServiceProtocol = NoAnalytics()
    let emojiProvider: EmojiProviderProtocol
    let linkMetadataProvider: LinkMetadataProviderProtocol = LinkMetadataProvider()
    let timelineControllerFactory: TimelineControllerFactoryProtocol
    let mediaPlayerProvider: MediaPlayerProviderProtocol = MediaPlayerProvider()

    private var roomProxies: [String: JoinedRoomProxyProtocol] = [:]

    /// - Parameters:
    ///   - client: the signed-in SDK client.
    ///   - roomListService: the room list service of the app's running sync service.
    public init(client: Client, roomListService: RoomListService) throws {
        let settings = UserSettings()
        ChatPostingNotice.shared.client = client
        ChatReadStart.removeStoredPositions()
        clientProxy = try ChatClientProxy(client: client)
        ChatThreadRoots.shared.attach(client: client, userID: clientProxy.userID)
        ChatThreadsKept.shared.attach(userID: clientProxy.userID)
        userSession = ChatUserSession(clientProxy: clientProxy, userSettings: settings)
        self.roomListService = roomListService
        emojiProvider = EmojiProvider(userSettings: settings)
        EmojiCodes.load(from: emojiProvider)
        timelineControllerFactory = TimelineControllerFactory(userSettings: settings)
        ChatKitAccount.session = self
    }

    /// A channel or direct message: its timeline with threads, reactions, replies and the composer.
    public func roomView(roomID: String, host: ChatKitHost) -> AnyView {
        AnyView(ChatScreenLoader(id: roomID) { [weak self, weak host] presenter in
            guard let self, let host else { throw ChatKitError.sessionEnded }
            ChatOpenTrace.begin("room \(roomID.prefix(8))")
            let roomProxy = try await joinedRoomProxy(roomID)
            ChatOpenTrace.mark("proxy")
            // Opening a room marked "ungelesen" takes its mark away, as the web does and as opening
            // a thread takes the thread's (#415).
            ChatKitAccount.host?.didOpenRoom(roomID: roomID, isMarkedUnread: roomProxy.infoPublisher.value.isMarkedUnread)
            let start = await ChatReadStart.room(client: clientProxy.client, roomID: roomID, ownUserID: clientProxy.userID)
            ChatOpenTrace.mark("first unread")
            let coordinator = ChatRoomCoordinator(session: self, roomProxy: roomProxy, start: start,
                                                  presenter: presenter, host: host)
            ChatOpenTrace.mark("coordinator")
            return coordinator
        })
    }

    /// Where a room or a thread opens, asked again ("Zum ersten Neuen").
    func start(of place: ChatNewsStore.Place) async -> ChatReadStart.Start {
        if let root = place.root { return await ChatThreadActivity.shared.start(roomID: place.roomID, rootEventID: root) }
        return await ChatReadStart.room(client: clientProxy.client, roomID: place.roomID, ownUserID: clientProxy.userID)
    }

    /// One thread: the first message on top, its replies below, a composer that answers in it.
    public func threadView(roomID: String, rootEventID: String, host: ChatKitHost) -> AnyView {
        AnyView(ChatScreenLoader(id: "\(roomID)/\(rootEventID)") { [weak self, weak host] presenter in
            guard let self, let host else { throw ChatKitError.sessionEnded }
            let roomProxy = try await joinedRoomProxy(roomID)
            return try await ChatThreadCoordinator(session: self, roomProxy: roomProxy, rootEventID: rootEventID,
                                                   presenter: presenter, host: host)
        })
    }

    /// Every thread you take part in, across all rooms, newest first. The app gives it its title.
    public func threadsView(host: ChatKitHost) -> AnyView {
        AnyView(ChatThreadsListView(model: self.threadsModel,
                                    mediaProvider: userSession.mediaProvider) { [weak host] entry in
            host?.openThread(roomID: entry.roomID, rootEventID: entry.rootEventID)
        })
    }

    /// Shows a message in its room's timeline, in context (a search result's tap); with a thread
    /// root, the reply in that thread's screen when it opens next (a link to a reply).
    /// `isNews`: from a notification or Für dich, so it reads up to there (C27); a search hit or a
    /// link reads nothing (C26).
    public func focus(roomID: String, eventID: String, threadRootEventID: String? = nil, isNews: Bool = false) {
        ChatFocusRequests.shared.pending = .init(roomID: roomID, eventID: eventID, threadRootEventID: threadRootEventID, isNews: isNews)
    }

    /// The "Threads" row for the top of a channel: your threads with news, counted.
    public func threadsEntryView(open: @escaping () -> Void) -> AnyView {
        AnyView(ChatThreadsEntryRow(model: self.threadsModel, open: open))
    }

    private lazy var threadsModel = ChatThreadsListModel(client: self.clientProxy.client, ownUserID: self.clientProxy.userID)

    /// The threads you take part in, newest activity first, for the app's own lists ("Für dich").
    /// Starts the thread lists if nothing else has.
    public func involvedThreads() -> AnyPublisher<[ChatKitThread], Never> {
        let model = threadsModel
        Task { await model.start() }
        return model.$entries
            .combineLatest(ChatThreadActivity.shared.objectWillChange.prepend(()).map { _ in () })
            .map { entries, _ in
                // Only the threads you wrote in: the list's named others are not "Für dich".
                // Nor rows from the device: they stand in for the list alone (ChatThreadsKept).
                entries.filter { $0.isMine && !$0.isKept }.map { entry in
                    ChatKitThread(roomID: entry.roomID, roomName: entry.roomName, rootEventID: entry.rootEventID,
                                  rootText: entry.rootText, rootSenderID: entry.rootSender.id,
                                  rootSenderName: entry.rootSender.displayName,
                                  latestSenderID: entry.latestSender?.id, latestSenderName: entry.latestSender?.displayName,
                                  latestText: entry.latestText, latestIsOwn: entry.latestIsOwn,
                                  replies: ChatThreadCount.replies(server: ChatThreadActivity.shared.thread(roomID: entry.roomID, rootEventID: entry.rootEventID)?.serverReplies,
                                                                   timeline: entry.replies, repliers: 0),
                                  lastActivity: entry.lastActivity,
                                  // The Threads list's rule (#275): a hidden thread is folded away
                                  // under "Ausgeblendet", so it does not count as new here either.
                                  isUnread: ChatThreadSeen.isUnread(entry)
                                      && !ChatThreadHidden.shared.isHidden(roomID: entry.roomID, rootEventID: entry.rootEventID))
                }
            }
            .eraseToAnyPublisher()
    }

    /// Für dich shows: the receipts of threads that look unread are looked up again, so a thread
    /// read on the web or another device shows read here (hub#54).
    public func refreshThreadReads() {
        ChatThreadActivity.shared.recheckReadMarks()
    }

    /// "Als gelesen" and "Alle gelesen" in Für dich: each thread gets a threaded read receipt on
    /// its newest reply, as the Threads list's "Gelesen" (hub#54). Before, Für dich only noted them
    /// seen on this device, and the web and the other devices kept them unread.
    public func markThreadsSeen(_ threads: [(roomID: String, rootEventID: String)]) {
        let model = threadsModel
        let keys = Set(threads.map { ChatThreadActivity.key($0.roomID, $0.rootEventID) })
        let entries = model.entries.filter { keys.contains($0.id) }
        entries.forEach(model.markRead)
    }

    /// The room from the room list service. Right after a sign-in, sliding sync may not have
    /// listed it yet (a chat link to a Blog reply opened at once and showed "RoomNotFound",
    /// CI 2026-11-28): then the room is asked for by subscription, and the screen waits until
    /// the service has it, 30 s at most.
    private func listedRoom(_ roomID: String) async throws -> Room {
        if let room = try? roomListService.room(roomId: roomID) { return room }
        try? await roomListService.setRoomSubscriptions(roomIds: [roomID])
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if let room = try? roomListService.room(roomId: roomID) { return room }
            try await Task.sleep(for: .milliseconds(200))
        }
        return try roomListService.room(roomId: roomID)
    }

    func joinedRoomProxy(_ roomID: String) async throws -> JoinedRoomProxyProtocol {
        if let proxy = roomProxies[roomID] { return proxy }
        let room = try await listedRoom(roomID)
        let proxy = try await JoinedRoomProxy(roomListService: roomListService,
                                              room: room,
                                              userSettings: userSession.userSettings,
                                              analyticsService: analytics,
                                              eventStringBuilder: .pinnedEventStringBuilder(userID: clientProxy.userID))
        // As Element X's room flow does before it shows a room: live updates for this room.
        await proxy.subscribeForUpdates()
        roomProxies[roomID] = proxy
        return proxy
    }

    func timelineItemFactory() -> RoomTimelineItemFactory {
        RoomTimelineItemFactory(userID: clientProxy.userID,
                                attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder()),
                                stateEventStringBuilder: RoomStateEventStringBuilder(userID: clientProxy.userID))
    }

    func appMediator(host: ChatKitHost) -> AppMediatorProtocol {
        AppMediator { [weak host] url in host?.openURL(url) }
    }
}

enum ChatKitError: Error {
    case sessionEnded
    case threadUnavailable
}

/// The link "Link kopieren" copies. The app sets it: its readable links on its own domain
/// (App/Sources/Navigation/ChatLink.swift). Nil keeps no link and shows Element X's error toast.
public enum ChatKitLinks {
    /// (room ID, canonical alias, event ID). The link names no thread: the opener finds it.
    public static var message: ((String, String?, String) -> URL?)?
    /// Opens a link that is none of the app's own screens where the reader's setting says
    /// (App/Sources/Navigation/LinkOpener.swift); false for a chat link or a person's.
    @MainActor public static var openOutside: (@MainActor (URL) -> Bool)?
    /// Whether the app opens this link nowhere (a way to buy #one, App Review 3.1.3(f)).
    @MainActor public static var opensNothing: (@MainActor (URL) -> Bool)?

    /// A video starts in the chat (ChatVideoPlayer): the app's own players make way.
    @MainActor public static var videoStarts: (@MainActor () -> Void)?
    /// One of the app's own players starts: the chat's videos make way.
    @MainActor public static func pauseVideos() { ChatVideoWebView.pauseAll() }
    /// A chat video opens in full screen or leaves it; whether it is taller than wide.
    @MainActor public static var videoFullScreen: (@MainActor (_ isFull: Bool, _ isTall: Bool) -> Void)?

    /// Whether a link leads to a room or a message of this chat (ChatLink).
    @MainActor public static var isHere: (@MainActor (URL) -> Bool)?

    /// For our views in a hosting controller of their own, which do not inherit the app's
    /// `openURL`: a picture's caption, the notice before the first post (hub#190).
    @MainActor static var openURLAction: OpenURLAction {
        OpenURLAction { url in openOutside?(url) == true ? .handled : .systemAction }
    }
}

/// What the reader has seen, for the timelines: the account's `didSee` and `isOnScreen`, nil
/// while no account is signed in (a timeline then reads as on screen and tells no one).
public enum ChatKitReads {
    /// Room, thread root (nil for the room's timeline), event, and whether the receipt was private.
    public static var seen: ((String, String?, String, Bool) -> Void)? {
        guard let host = ChatKitAccount.host else { return nil }
        return { [weak host] roomID, threadRoot, eventID, isPrivate in
            host?.didSee(roomID: roomID, threadRootEventID: threadRoot, eventID: eventID, isPrivate: isPrivate)
        }
    }
    /// Whether this timeline (room, thread root or nil) is the screen the reader sees now.
    public static var isOnScreen: ((String, String?) -> Bool)? {
        guard let host = ChatKitAccount.host else { return nil }
        return { [weak host] roomID, threadRoot in
            host?.isOnScreen(roomID: roomID, threadRootEventID: threadRoot) ?? false
        }
    }
}

/// "Kontaktdaten teilen" from a long press on a sender's name or avatar: the account's
/// `shareContact`, nil while no account is signed in.
public enum ChatKitContacts {
    public static var share: ((String) -> Void)? {
        guard let host = ChatKitAccount.host else { return nil }
        return { [weak host] userID in host?.shareContact(userID: userID) }
    }
}

/// How many replies a thread row shows: the server's count, else the timeline's; never fewer
/// than the repliers shown beside it, so "Noch keine Antworten" appears only for a thread with
/// no replies and no repliers.
public enum ChatThreadCount {
    /// `server`: just asked for this thread. Until then the larger of what the timeline has and
    /// what the room's list of threads said (`listed`, ChatThreadRoots): the SDK counts only the
    /// replies on the device, so an old thread with one new reply read "1 Antwort" (hub#198).
    public static func replies(server: Int?, timeline: Int, listed: Int? = nil, repliers: Int) -> Int {
        max(server ?? max(timeline, listed ?? 0), repliers)
    }

    /// Whether a message in the channel gets a thread card. The SDK can hold a thread summary
    /// with no replies for a message whose thread was only opened (a tap on a message opens its
    /// empty thread): the card then read "Noch keine Antworten" under a message nobody answered,
    /// after the app's next start (v1.0.0-rc3, ThreadsUITests.testExistingThreadShowsItsCount,
    /// under ThreadHeaderUITests' "Doppeltipp"). No card once the server says 0 and the timeline
    /// knows neither a reply nor a replier; while the server has not answered, the card stays
    /// (a thread whose replies the SDK has not loaded yet, #bugs 2026-12-06).
    public static func hasThread(server: Int?, timeline: Int, repliers: Int, latestReplyKnown: Bool) -> Bool {
        server != 0 || timeline > 0 || repliers > 0 || latestReplyKnown
    }

    /// One reply of a thread, as the server's thread relations list it.
    public struct Reply: Equatable {
        public let senderID: String
        public let date: Date
        /// The reply's event, to open the thread at it (`firstNew`).
        public let eventID: String?
        public init(senderID: String, date: Date, eventID: String? = nil) {
            self.senderID = senderID
            self.date = date
            self.eventID = eventID
        }
    }

    /// "N neu" on a thread card (Thorsten, 2026-12-06): the replies of others after the point you
    /// last read the thread. That point is the newest of `readUpTo` (opened here, "Gelesen", or a
    /// read receipt of this account from any device) and your own newest reply, since you read
    /// what you answered. A thread you never read nor wrote in counts only when it is `followed`
    /// (you started it or the server says you took part); otherwise every reply would be "neu".
    public static func newReplies(_ replies: [Reply], ownUserID: String, readUpTo: Date?, followed: Bool) -> Int {
        new(replies, ownUserID: ownUserID, readUpTo: readUpTo, followed: followed).count
    }

    /// Where a thread opened from "Für dich" starts (issue 240): the oldest of the replies
    /// `newReplies` counts, by the same read point. Nil when nothing is new; the thread then
    /// opens as before (its read position or the end).
    public static func firstNew(_ replies: [Reply], ownUserID: String, readUpTo: Date?, followed: Bool) -> String? {
        new(replies, ownUserID: ownUserID, readUpTo: readUpTo, followed: followed)
            .filter { $0.eventID != nil }
            .min { $0.date < $1.date }?.eventID
    }

    /// How many replies a thread has: what the server says of its first message (`bundled`), else those
    /// fetched, when they are all. Nil: more than those, and nobody knows how many (ios#629).
    public static func total(bundled: Int?, fetched: Int, hasMore: Bool) -> Int? {
        bundled ?? (hasMore ? nil : fetched)
    }

    /// Where a thread opens by the newest replies fetched, `total` of them in all (nil: not known).
    public nonisolated enum Start: Equatable { case at(String), end, unknown }

    public static func start(_ replies: [Reply], total: Int?, ownUserID: String, readUpTo: Date?) -> Start {
        guard let first = firstNew(replies, ownUserID: ownUserID, readUpTo: readUpTo, followed: true) else { return .end }
        // New from the oldest one fetched on: older ones, not fetched, can be new too.
        let lastOwn = replies.filter { $0.senderID == ownUserID }.map(\.date).max()
        let read = [readUpTo, lastOwn].compactMap { $0 }.max()
        let reachesRead = read.map { read in replies.contains { $0.date <= read } } ?? false
        return total.map { replies.count >= $0 } != true && !reachesRead ? .unknown : .at(first)
    }

    private static func new(_ replies: [Reply], ownUserID: String, readUpTo: Date?, followed: Bool) -> [Reply] {
        let lastOwn = replies.filter { $0.senderID == ownUserID }.map(\.date).max()
        let since = [readUpTo, lastOwn].compactMap { $0 }.max()
        guard followed || since != nil else { return [] }
        return replies.filter { reply in
            reply.senderID != ownUserID && since.map { reply.date > $0 } ?? true
        }
    }
}

/// One thread you take part in, as the app's own lists show it.
public struct ChatKitThread: Identifiable, Equatable {
    public var id: String { roomID + "|" + rootEventID }
    public let roomID: String
    public let roomName: String
    public let rootEventID: String
    public let rootText: String
    public let rootSenderID: String
    public let rootSenderName: String?
    public let latestSenderID: String?
    public let latestSenderName: String?
    public let latestText: String?
    public let latestIsOwn: Bool
    public let replies: Int
    public let lastActivity: Date
    /// New replies since you last had the thread open on this device.
    public let isUnread: Bool
}
