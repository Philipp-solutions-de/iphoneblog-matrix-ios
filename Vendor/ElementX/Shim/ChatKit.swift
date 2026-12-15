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

/// What ChatKit asks of the app: navigation and links. The app owns the navigation, so a thread
/// opens wherever the app puts threads (a pushed screen on iPhone, a column on iPad).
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
        userSession = ChatUserSession(clientProxy: clientProxy, userSettings: settings)
        self.roomListService = roomListService
        emojiProvider = EmojiProvider(userSettings: settings)
        timelineControllerFactory = TimelineControllerFactory(userSettings: settings)
    }

    /// A channel or direct message: its timeline with threads, reactions, replies and the composer.
    public func roomView(roomID: String, host: ChatKitHost) -> AnyView {
        AnyView(ChatScreenLoader(id: roomID) { [weak self, weak host] presenter in
            guard let self, let host else { throw ChatKitError.sessionEnded }
            ChatOpenTrace.begin("room \(roomID.prefix(8))")
            let roomProxy = try await joinedRoomProxy(roomID)
            ChatOpenTrace.mark("proxy")
            let firstUnread = await ChatReadStart.room(client: clientProxy.client, roomID: roomID, ownUserID: clientProxy.userID)
            ChatOpenTrace.mark("first unread")
            let coordinator = ChatRoomCoordinator(session: self, roomProxy: roomProxy, firstUnread: firstUnread,
                                                  presenter: presenter, host: host)
            ChatOpenTrace.mark("coordinator")
            return coordinator
        })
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
    public func focus(roomID: String, eventID: String, threadRootEventID: String? = nil) {
        ChatFocusRequests.shared.pending = .init(roomID: roomID, eventID: eventID, threadRootEventID: threadRootEventID)
    }

    /// The "Threads" row for the top of a channel: your threads with news, counted.
    public func threadsEntryView(open: @escaping () -> Void) -> AnyView {
        AnyView(ChatThreadsEntryRow(model: self.threadsModel, open: open))
    }

    /// Thread replies show while they are sent (ChatPendingReplies); call once after init.
    public func startPendingReplies() async {
        await ChatPendingReplies.shared.start(client: clientProxy.client)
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
                entries.filter(\.isMine).map { entry in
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

    /// The first reply in this thread the reader has not read yet ("Für dich", issue 240), or
    /// nil. Ask before the thread opens: opening marks it seen.
    public func firstNewReply(roomID: String, rootEventID: String) async -> String? {
        await ChatThreadActivity.shared.firstNewReply(roomID: roomID, rootEventID: rootEventID)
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
        Task { for entry in entries { await model.markRead(entry) } }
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
}

/// What the reader has seen: called after a timeline sent its read receipt, with the room, the
/// thread root (nil for the room's own timeline) and the newest visible event. The app keeps
/// @Mentions in step: the server marks mentions up to the receipt read, but a thread's receipt
/// changes no room count the list would otherwise follow.
public enum ChatKitReads {
    /// Room, thread root (nil for the room's timeline), event, and whether the receipt was private.
    public static var seen: ((String, String?, String, Bool) -> Void)?
    /// Whether this timeline (room, thread root or nil) is the screen the reader sees now: a
    /// timeline kept alive behind another tab or screen sends no read receipt.
    public static var isOnScreen: ((String, String?) -> Bool)?
    /// A read receipt from "Gelesen" did not reach the server: the text to show the reader.
    public static var failed: ((String) -> Void)?
}

/// "Kontaktdaten an <Name> senden" from a long press on a sender's name or avatar. The app sets it and
/// shows its own sheet (and nothing for the reader's own name).
public enum ChatKitContacts {
    public static var share: ((String) -> Void)?
}

/// How many replies a thread row shows: the server's count, else the timeline's; never fewer
/// than the repliers shown beside it, so "Noch keine Antworten" appears only for a thread with
/// no replies and no repliers.
public enum ChatThreadCount {
    public static func replies(server: Int?, timeline: Int, repliers: Int) -> Int {
        max(server ?? timeline, repliers)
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
