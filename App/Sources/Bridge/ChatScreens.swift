//
// The contract between our app shell (App/) and the conversation views (Vendor/).
//
// The app owns this file. Vendor/ElementX implements `ChatScreenProviding`; the app only ever
// talks to the views through it, so the views can be re-synced from Element X or swapped for
// another kit (exyte/Chat) without touching the shell. docs/architecture.md, "Kept apart".
//

import Combine
import IBChatKit
import MatrixRustSDK
import SwiftUI

/// A thread you take part in, for "Für dich".
struct InvolvedThread: Identifiable, Equatable {
    var id: String { roomID + "|" + rootEventID }
    let roomID: String
    let roomName: String
    let rootEventID: String
    let rootText: String
    let rootSenderID: String
    let rootSenderName: String?
    let replies: Int
    let latestSenderID: String?
    let latestSenderName: String?
    let latestText: String?
    let lastActivity: Date
    /// Replies newer than this account's read receipt in the thread (any device, hub#54).
    let isUnread: Bool
}

/// A conversation of two (hub#234), for its room's screen.
struct ConversationInfo: Equatable {
    let name: String
    let isWritable: Bool
    /// The event of the yes; nil until known.
    let yesID: String?
}

/// What the app gives the conversation views: the signed-in account and a way back into the
/// app's navigation. Implemented by the app (`ChatSession`).
@MainActor
protocol ChatHost: AnyObject {
    /// The signed-in Matrix client. Sync runs in the app; the views read and send through it.
    var client: Client { get }
    /// `@name:iphoneblog.de` of the signed-in person.
    var userID: String { get }
    /// The room list service of the running sync, for `room(roomId:)` with live room info.
    var roomListService: RoomListService { get }

    /// Opens a thread of this room as its own screen (iPhone) or column (iPad).
    func openThread(roomID: String, rootEventID: String)
    /// Opens a person's profile sheet, with "Kontaktdaten teilen…".
    func openUser(userID: String)
    /// Opens "Kontaktdaten teilen" with this person straight away (a long press on the name).
    func shareContact(userID: String)
    /// What the sheet of a member offers for writing to them; nil when they cannot be written to.
    func messageOffer(to userID: String) async -> ChatMessageOffer?
    /// Opens a room by ID, for example a room link inside a message.
    func openRoom(roomID: String)
    /// Opens a web address the way the app wants (in-app Safari).
    func openURL(_ url: URL)
    /// Shows a short notice (sent, copied, failed) the app's way.
    func showMessage(_ text: String)
    /// Asks why, then reports the message to the moderators (App/Sources/Moderation).
    func reportMessage(roomID: String, eventID: String)
    /// Whether a room's composer offers "GIFs aus dem Chat" (#one rooms only, not the Blog room).
    func offersGIFs(roomID: String) -> Bool
    /// Whether a room and its threads take text only: no + menu, no pasted pictures or files
    /// (the Blog room's discussions; #bugs, 2026-12-07).
    func isTextOnly(roomID: String) -> Bool
    /// Whether a room's threads are article discussions, whose ＠ list offers only the people
    /// who wrote in that discussion and the team (#236).
    func isDiscussionRoom(roomID: String) -> Bool
    /// Everyone who wrote in a discussion, its start post included.
    func discussionParticipants(roomID: String, rootEventID: String) async -> Set<String>
    /// Shows "GIFs aus dem Chat"; `send` gets the picked GIF's mxc, width, height and size, and
    /// the views send it into the room or thread the composer belongs to (App/Sources/GIFs).
    func pickGIF(roomID: String, send: @escaping @MainActor (_ mxc: String, _ width: Int?, _ height: Int?, _ size: Int?) -> Void)
    /// Whether a GIF of one's own (by its file's SHA-256) needs tags for the library.
    func gifNeedsTags(sha256: String) async -> Bool
    /// Adds tags to a GIF after it was sent.
    func tagGIF(sha256: String, tags: [String]) async
    /// "jubeln, facepalm" as tags, or why not, by the server's rules.
    func parseGIFTags(_ text: String) -> (tags: [String], problem: String?)
    /// The replies the bot erased from a thread (DeletedAccounts, state key = the root), oldest
    /// first: the thread view shows "Account wurde gelöscht" at each one's time.
    func erasedReplies(roomID: String, rootEventID: String) async -> [DeletedAccounts.Tombstone]
    /// The pause before something that got no answer is asked again (AskAgain).
    func waitToAskAgain(_ pause: Duration) async
    /// A timeline showed the reader up to `eventID` (in a thread when `threadRootEventID` is set)
    /// and the app sends the receipt (ReadSender), private when `isPrivate`.
    func didSee(roomID: String, threadRootEventID: String?, eventID: String, isPrivate: Bool)
    /// A room was opened: its "ungelesen" mark goes. `isMarkedUnread`: the room's own flag.
    func didOpenRoom(roomID: String, isMarkedUnread: Bool)
    /// Who types in this room now, by user ID (TypingNow); nil without an answer.
    func typing(roomID: String) async -> [String]?
    /// The reader marked something read: a thread, or "Alles gelesen" for a room's threads.
    /// `newest`: the thread's latest reply as the list shows it.
    func markRead(_ reading: ChatNews.Reading, roomID: String, newest: (eventID: String, date: Date)?)
    /// Whether this room's timeline (or this thread) is the screen on top right now.
    func isOnScreen(roomID: String, threadRootEventID: String?) -> Bool
    /// Fetches a thread's name (ThreadNames, at most once a minute per thread); it comes back
    /// through `setThreadNames`. A thread card asks when it appears, a thread when it opens.
    func loadThreadName(roomID: String, rootEventID: String)
    /// Whether the reader may name this thread (ThreadNames' rule).
    func mayRenameThread(roomID: String, rootEventID: String) async -> Bool
    /// Names a thread; an empty name removes it.
    func renameThread(roomID: String, rootEventID: String, to name: String) async throws
    /// Flags or clears a thread's "ungelesen" mark (ThreadMarks); it comes back through
    /// `setThreadMarks`.
    func markThread(roomID: String, rootEventID: String, marked: Bool)
    /// Reads the marks again (the Threads list opened; the web may have set one).
    func refreshThreadMarks()
}

/// What the conversation views give the app. Implemented once in Vendor/ (today Element X's
/// transplanted views); `PlaceholderChatScreens` stands in until that lands.
@MainActor
protocol ChatScreenProviding: AnyObject {
    /// Called once per signed-in account after sync started, before any screen is asked for.
    /// Set up per-account state here (Vendor/ElementX: its `ChatKitSession`, theme).
    func start(host: ChatHost) async throws
    /// A channel or direct message: timeline, composer, reactions, thread summaries.
    func roomScreen(roomID: String, host: ChatHost) -> AnyView
    /// One thread: root message, replies, composer that answers in the thread.
    func threadScreen(roomID: String, rootEventID: String, host: ChatHost) -> AnyView
    /// The Threads tab: every thread you take part in across channels, newest activity first,
    /// unread marked. A tap calls `host.openThread(roomID:rootEventID:)`.
    func threadsScreen(host: ChatHost) -> AnyView
    /// Scrolls a room's timeline to a message and highlights it. `isNews`: from a notification or
    /// Für dich, so it is read up to there (ios#551, C27); a search hit or a link reads nothing (C26).
    func focus(roomID: String, eventID: String, isNews: Bool)
    /// Opens the next screen of that thread on this reply.
    func focus(roomID: String, threadRootEventID: String, eventID: String, isNews: Bool)
    /// The "Threads" row at the top of #one-Chat, with the count of your threads that have news.
    func threadsEntry(host: ChatHost, open: @escaping () -> Void) -> AnyView
    /// The threads you take part in, newest activity first ("Für dich").
    func involvedThreads() -> AnyPublisher<[InvolvedThread], Never>
    /// These threads are read: a threaded read receipt on each one's newest reply (hub#54).
    func markThreadsSeen(_ threads: [InvolvedThread])
    /// Looks up again where the receipts stand in the threads that look unread: one read on the
    /// web or another device then shows read here (hub#54).
    func refreshThreadReads()
    /// The accounts the chat server lists as bots, marked "Bot" in the conversation views.
    func setBots(_ ids: Set<String>)
    /// The accounts their owners deleted (DeletedAccounts): "Gelöschtes Konto" and the letter
    /// avatar, whatever name the SDK gives.
    func setDeletedAccounts(_ ids: Set<String>)
    /// The people this account blocked, on every change (BlockedPeople, ios#609).
    func setBlockedAccounts(_ ids: Set<String>)
    /// The account's own display name, for own rows that have no profile in the room yet, such
    /// as the first comment of a discussion while it is sent (ios#456).
    func setOwnProfile(userID: String, displayName: String?)
    /// Thread names by `roomID|rootEventID` (ThreadNames): the title of the thread in the
    /// Threads list. A thread without a name has no key.
    func setThreadNames(_ names: [String: String])
    /// The lines of the renamed threads by `roomID|rootEventID`, oldest first: each stands in its
    /// thread where the name changed (hub#143).
    func setThreadRenames(_ lines: [String: [ThreadNames.Line]])
    /// The rooms that are conversations of two: no threads there, the person as the title, the yes
    /// as a line, and no composer where nobody can write.
    func setConversations(_ rooms: [String: ConversationInfo])
    /// #one's rooms: only their threads can be pinned in the Threads list (pinned threads).
    func setPinnableRooms(_ roomIDs: Set<String>)
    /// Threads marked "ungelesen" (ThreadMarks), by `roomID|rootEventID`: they show unread.
    func setThreadMarks(_ marked: Set<String>)
    /// The room under the app's own header (the #one room bar): no title of its own.
    func roomScreenUnderBar(roomID: String, host: ChatHost) -> AnyView
    /// The same with the header floating over the room's top (the room bar's Glass style): the
    /// messages run on behind it, `barHeight` keeps the oldest one reachable below it.
    func roomScreenUnderFloatingBar(roomID: String, host: ChatHost, barHeight: CGFloat) -> AnyView
    /// The same, telling `onReady` once the room shows its timeline (no more spinner), so the
    /// #one room bar can keep the last room up until the next one is there.
    func roomScreenUnderFloatingBar(roomID: String, host: ChatHost, barHeight: CGFloat,
                                    onReady: @escaping () -> Void) -> AnyView
    /// A thread under the app's own header (an article's discussion, ThreadHeader): the thread
    /// screen without its "Thread" title. `startPostInHeader`: the header shows the start post
    /// (the article), so the thread leaves it out; only the article's discussion. Every other
    /// thread keeps its start post (#147 hid it in all of them, phlp 2026-12-04).
    func discussionScreen(roomID: String, rootEventID: String, host: ChatHost, startPostInHeader: Bool) -> AnyView
    /// The same, telling `onWriting` whether someone writes: the message field has the keyboard or
    /// holds something (the video page's comments, hub#187).
    func discussionScreen(roomID: String, rootEventID: String, host: ChatHost, startPostInHeader: Bool,
                          onWriting: @escaping @MainActor (Bool) -> Void) -> AnyView
    /// The account signed out: drop what `start` set up (timelines, caches).
    func reset()
}

extension ChatScreenProviding {
    func refreshThreadReads() {}
    func setPinnableRooms(_ roomIDs: Set<String>) {}
    func setConversations(_ rooms: [String: ConversationInfo]) {}
    func setThreadRenames(_ lines: [String: [ThreadNames.Line]]) {}
    func setThreadMarks(_ marked: Set<String>) {}

    /// The room under the app's own header (the #one room bar): no title of its own.
    func roomScreenUnderBar(roomID: String, host: ChatHost) -> AnyView {
        roomScreen(roomID: roomID, host: host)
    }

    func roomScreenUnderFloatingBar(roomID: String, host: ChatHost, barHeight: CGFloat) -> AnyView {
        roomScreenUnderBar(roomID: roomID, host: host)
    }

    func roomScreenUnderFloatingBar(roomID: String, host: ChatHost, barHeight: CGFloat,
                                    onReady: @escaping () -> Void) -> AnyView {
        AnyView(roomScreenUnderFloatingBar(roomID: roomID, host: host, barHeight: barHeight).onAppear(perform: onReady))
    }

    func discussionScreen(roomID: String, rootEventID: String, host: ChatHost, startPostInHeader: Bool) -> AnyView {
        threadScreen(roomID: roomID, rootEventID: rootEventID, host: host)
    }

    func discussionScreen(roomID: String, rootEventID: String, host: ChatHost, startPostInHeader: Bool,
                          onWriting: @escaping @MainActor (Bool) -> Void) -> AnyView {
        discussionScreen(roomID: roomID, rootEventID: rootEventID, host: host, startPostInHeader: startPostInHeader)
    }
}

/// The conversation views the app uses: Element X's only. A stored "Eigen" from an earlier
/// TestFlight build is ignored. Our own views (#two) live on the branch `two` (docs/two.md).
@MainActor
enum ChatScreens {
    static let element: ChatScreenProviding = ElementXChatScreens()

    static var all: [ChatScreenProviding] { [element] }
    static var current: ChatScreenProviding { element }
    static func provider(for tab: Router.Tab) -> ChatScreenProviding { element }
}
