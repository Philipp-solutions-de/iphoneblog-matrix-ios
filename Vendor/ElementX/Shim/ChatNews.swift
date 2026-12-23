//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **What is new and what is read** (ios#551): one rule for posts, threads, rooms and "Threads",
// the same as the web chat's. Pure: values in, answers out, no SDK, no clock, no storage. The case
// numbers in the tests (ChatNewsTests, C1 to C55) are the shared case table's.
//
// STUB: the interface only. Every answer below is a fixed one, so the tests compile and fail on
// the result. Nothing in the app asks this type yet.

import Foundation

public nonisolated struct ChatNews: Sendable {
    // MARK: What goes in

    public nonisolated struct Account: Equatable, Sendable {
        public var userID: String
        /// People this account ignores: their posts are never new.
        public var ignored: Set<String>
        /// The start line for threads never opened (`de.iphoneblog.read_base`).
        public var readBase: Date?

        public init(userID: String, ignored: Set<String> = [], readBase: Date? = nil) {
            self.userID = userID
            self.ignored = ignored
            self.readBase = readBase
        }
    }

    public nonisolated struct Post: Equatable, Sendable {
        /// `other`: a reaction, an edit, a rename, a join, a pin. It is never new.
        public nonisolated enum Kind: Equatable, Sendable { case message, other }

        public var id: String
        public var sender: String
        /// The event's server time.
        public var date: Date
        /// The thread it is a reply in; nil for a post of the room itself, a thread's first post included.
        public var root: String?
        public var kind: Kind
        public var isImported: Bool
        public var isDeleted: Bool
        /// A mention of me, or a reply to me.
        public var mentionsMe: Bool

        public init(id: String, sender: String, date: Date, root: String? = nil, kind: Kind = .message,
                    isImported: Bool = false, isDeleted: Bool = false, mentionsMe: Bool = false) {
            self.id = id
            self.sender = sender
            self.date = date
            self.root = root
            self.kind = kind
            self.isImported = isImported
            self.isDeleted = isDeleted
            self.mentionsMe = mentionsMe
        }
    }

    /// What a receipt is for, as Matrix files it (`thread_id`).
    public nonisolated enum Scope: Hashable, Sendable {
        case main
        case thread(String)
        case unthreaded
    }

    public nonisolated struct Receipt: Equatable, Sendable {
        public var scope: Scope
        public var eventID: String
        /// How far it reads. Nil while that is not known: the answer is then `unknown`, not a guess.
        public var time: Date?

        public init(_ scope: Scope, eventID: String, time: Date?) {
            self.scope = scope
            self.eventID = eventID
            self.time = time
        }
    }

    public nonisolated struct Thread: Equatable, Sendable {
        public var root: String
        /// The replies known, oldest first.
        public var replies: [Post]
        public var isMarkedUnread: Bool
        public var isHidden: Bool

        public init(root: String, replies: [Post], isMarkedUnread: Bool = false, isHidden: Bool = false) {
            self.root = root
            self.replies = replies
            self.isMarkedUnread = isMarkedUnread
            self.isHidden = isHidden
        }
    }

    public nonisolated struct Room: Equatable, Sendable {
        public var id: String
        /// The room's own posts known, oldest first, without thread replies.
        public var posts: [Post]
        public var threads: [Thread]
        /// This account's receipts in the room, public and private, in any order.
        public var receipts: [Receipt]
        public var joined: Date?
        public var isMarkedUnread: Bool
        /// Set to "Aus".
        public var isMuted: Bool
        public var isMember: Bool

        public init(id: String, posts: [Post] = [], threads: [Thread] = [], receipts: [Receipt] = [], joined: Date?,
                    isMarkedUnread: Bool = false, isMuted: Bool = false, isMember: Bool = true) {
            self.id = id
            self.posts = posts
            self.threads = threads
            self.receipts = receipts
            self.joined = joined
            self.isMarkedUnread = isMarkedUnread
            self.isMuted = isMuted
            self.isMember = isMember
        }
    }

    // MARK: What comes out

    public nonisolated enum State: Equatable, Sendable { case new, read, unknown }

    public nonisolated enum Mark: Equatable, Sendable {
        case none
        /// The red dot.
        case dot
        /// The red pill with the number of new mentions.
        case mentions(Int)

        /// What VoiceOver reads after the name; nil without a mark (C52).
        public var spoken: String? { nil }
    }

    /// Where a room or a thread opens.
    public nonisolated enum Opening: Equatable, Sendable {
        /// The last read post on top, this one, the first new, below it.
        case firstNew(String)
        /// Nothing new.
        case end
        /// The first new post is not loaded yet: load on, and read nothing meanwhile.
        case loading
        /// The place cannot be found: at the end, reading nothing by itself, with "Zum ersten Neuen".
        case endReadingNothing
    }

    /// How far the timeline's loading got towards the read position.
    public nonisolated enum Loaded: Equatable, Sendable { case toReadPosition, notYet, failed }

    /// How the reader came to where the timeline stands.
    public nonisolated enum Arrival: Equatable, Sendable {
        /// Opened at the first new post, or at the end with nothing new.
        case readPosition
        /// Still loading towards the first new post (C22).
        case loading
        /// Put at the end because the place was not found (C23).
        case fallback
        /// A search hit or a link (C26).
        case search
        /// A notification or Für dich (C27).
        case notification
    }

    public nonisolated enum Reading: Equatable, Sendable {
        /// This post was the newest on screen, in the room (`root` nil) or in a thread.
        case seen(String, root: String?)
        /// The thread was marked read.
        case thread(String)
        /// The room was marked read, or "Alles gelesen" for the rooms.
        case room
        /// "Alles gelesen" for "Threads".
        case threads
    }

    /// What a reading writes. The same value goes to the server and into the marks here.
    public nonisolated struct Changes: Equatable, Sendable {
        public var receipts: [Receipt]
        public var clearsRoomMark: Bool
        /// Threads whose "ungelesen" goes.
        public var clearsThreadMarks: Set<String>

        public init(receipts: [Receipt] = [], clearsRoomMark: Bool = false, clearsThreadMarks: Set<String> = []) {
            self.receipts = receipts
            self.clearsRoomMark = clearsRoomMark
            self.clearsThreadMarks = clearsThreadMarks
        }
    }

    /// What follows when the server did not take a reading.
    public nonisolated enum Failure: Equatable, Sendable {
        /// Stays read here and goes out again when the network is back.
        case sendLater
        /// The dot comes back; `notice`: and the reader is told.
        case putBack(notice: Bool)
    }

    public let account: Account

    public init(account: Account) { self.account = account }

    // MARK: Asking

    public func state(of post: Post, in room: Room) -> State { .unknown }

    public func mark(of thread: Thread, in room: Room) -> Mark { .none }

    public func mark(of room: Room) -> Mark { .none }

    /// The mark on "Threads".
    public func threadsMark(_ rooms: [Room]) -> Mark { .none }

    /// The room's threads with news, the newest reply first: "1 Thread mit Neuem".
    public func threadsWithNews(in room: Room) -> [String] { [] }

    /// The roots of every thread in the order "Threads" lists them.
    public func threadOrder(_ rooms: [Room]) -> [String] { [] }

    /// The number on "Zum Ende springen".
    public func newCount(in room: Room, root: String? = nil) -> Int { 0 }

    public func opening(_ room: Room, root: String? = nil, loaded: Loaded = .toReadPosition) -> Opening { .end }

    // MARK: Reading

    /// STUB: as the app sends today, whatever thread the post is in.
    public func changes(for reading: Reading, in room: Room) -> Changes {
        guard case .seen(let id, let root) = reading else { return Changes() }
        let scope = root.map(Scope.thread) ?? .unthreaded
        return Changes(receipts: [Receipt(scope, eventID: id, time: nil)])
    }

    public func applying(_ changes: Changes, to room: Room) -> Room { room }

    /// `refused`: the server answered and said no (a 400); false when it was not reached.
    public static func afterFailure(of reading: Reading, refused: Bool) -> Failure { .putBack(notice: false) }

    // MARK: Seen

    /// A post is seen when its bottom edge is on screen, its timeline is in front, the app is
    /// active and the list is at rest. `bottom` and `screen` in the same coordinates, growing downwards.
    public static func isSeen(bottom: CGFloat, screen: ClosedRange<CGFloat>, isInFront: Bool, isActive: Bool, isAtRest: Bool) -> Bool { false }

    /// Whether what is seen now counts as read, or the reader only came past. `isAtEnd`: the newest
    /// post is on screen. `hasScrolled`: the reader has moved the list since arriving.
    public static func reads(after arrival: Arrival, isAtEnd: Bool, hasScrolled: Bool) -> Bool { true }

    // MARK: The start line

    /// The start line from the account data `de.iphoneblog.read_base`, and what to write: nil when
    /// the account data has one already.
    public static func readBase(stored: [String: Any]?, now: Date) -> (base: Date, write: [String: Any]?) { (.distantPast, nil) }
}

/// Reads the start line, and writes it when this is the first client to look (C53).
public nonisolated enum ChatReadBase {
    /// `load`: the account data, nil when the server has none. `newestEvent`: the newest event's
    /// server time from the first sync; `clock`, the device's, only without one. Nil when the start
    /// line is not known: the server was not reached.
    public static func settle(newestEvent: Date?, clock: Date, load: () async throws -> [String: Any]?,
                              save: ([String: Any]) async throws -> Void) async -> Date? { nil }
}

/// Which posts light up: each new one once per visit (C21). A visit is one opening of a screen.
public nonisolated struct ChatNewsFlash: Sendable {
    public init() { }

    /// The posts of `seen` that light up now.
    public mutating func lights(seen: [String], new: Set<String>) -> [String] { [] }
}

/// Receipts of what was read without a network, kept until the server has them (C45).
public nonisolated struct ChatReceiptQueue: Equatable, Sendable {
    public nonisolated struct Entry: Equatable, Sendable {
        public let roomID: String
        public let receipt: ChatNews.Receipt

        public init(roomID: String, receipt: ChatNews.Receipt) {
            self.roomID = roomID
            self.receipt = receipt
        }
    }

    /// One per room and scope, the furthest.
    public private(set) var waiting: [Entry] = []

    public init() { }

    /// Reads back what `stored` wrote, after a restart.
    public init(stored: Data) { }

    public var stored: Data { Data() }

    public mutating func add(_ entry: Entry) { }

    /// The server took it (or a further one of the same room and scope).
    public mutating func sent(_ entry: Entry) { }
}
