//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **What is new and what is read** (ios#551): one rule for posts, threads, rooms and "Threads",
// the same as the web chat's. Pure: values in, answers out, no SDK, no clock, no storage. The case
// numbers in the tests (ChatNewsTests, ChatNewsStepsTests) are the shared case table's.

import Foundation

public nonisolated struct ChatNews: Sendable {
    // MARK: What goes in

    public nonisolated struct Account: Equatable, Sendable {
        public var userID: String
        /// People this account ignores: their posts are never new.
        public var ignored: Set<String>
        /// The start line for threads never opened (`de.iphoneblog.read_base`).
        public var readBase: Date?
        /// The switch "Erwähnungen und Antworten". Off: a post that means me is one like any other.
        public var mentionsOn: Bool

        public init(userID: String, ignored: Set<String> = [], readBase: Date? = nil, mentionsOn: Bool = true) {
            self.userID = userID
            self.ignored = ignored
            self.readBase = readBase
            self.mentionsOn = mentionsOn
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
        /// It means me: a mention, a reply to me, "@alle".
        public var mentionsMe: Bool
        /// It does so with "@alle" alone.
        public var isToAll: Bool

        public init(id: String, sender: String, date: Date, root: String? = nil, kind: Kind = .message,
                    isImported: Bool = false, isDeleted: Bool = false, mentionsMe: Bool = false, isToAll: Bool = false) {
            self.id = id
            self.sender = sender
            self.date = date
            self.root = root
            self.kind = kind
            self.isImported = isImported
            self.isDeleted = isDeleted
            self.mentionsMe = mentionsMe
            self.isToAll = isToAll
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
        /// When it was sent, where `time` is not known: what was written later it does not reach.
        public var sent: Date?

        public init(_ scope: Scope, eventID: String, time: Date?, sent: Date? = nil) {
            self.scope = scope
            self.eventID = eventID
            self.time = time
            self.sent = sent
        }
    }

    public nonisolated struct Thread: Equatable, Sendable {
        public var root: String
        /// The replies known, oldest first.
        public var replies: [Post]
        public var isMarkedUnread: Bool
        /// The step that counts, its room's included.
        public var step: ChatSteps.ThreadStep
        /// The step it has by itself, whatever its room is on.
        public var own: ChatStep
        /// The server's count of its notifications. Nil: not known yet.
        public var serverCount: Int?
        /// Replies may be missing among those not read: only the newest is known, from the list of
        /// threads. It settles the dot; not the number, nor where the thread opens.
        public var isPartial: Bool
        /// What the server's list of threads said of it last.
        public var counted: Counted?

        public nonisolated struct Counted: Equatable, Sendable {
            /// All its replies, and when the newest of them was written.
            public var replies: Int
            public var latest: Date
            /// More came since the list before than the replies known here: some are missing for certain,
            /// where `isPartial` says that they may be.
            public var isShort: Bool

            public init(replies: Int, latest: Date, isShort: Bool = false) {
                self.replies = replies
                self.latest = latest
                self.isShort = isShort
            }
        }

        public init(root: String, replies: [Post], isMarkedUnread: Bool = false,
                    step: ChatSteps.ThreadStep = .init(step: .normal, throughRoom: false), own: ChatStep = .normal,
                    serverCount: Int? = nil, isPartial: Bool = false, counted: Counted? = nil) {
            self.root = root
            self.replies = replies
            self.isMarkedUnread = isMarkedUnread
            self.step = step
            self.own = own
            self.serverCount = serverCount
            self.isPartial = isPartial
            self.counted = counted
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
        /// The join's event, and whether an invitation came before it (ios#571). Nil: the server has
        /// not said. It does for an event of the timeline, not for one of the room's state.
        public var joinEvent: String?
        public var wasInvited: Bool? = false
        public var isMarkedUnread: Bool
        public var step: ChatStep
        /// The server's count of its own posts' notifications, without its threads'. Nil: not known yet.
        public var serverCount: Int?
        public var isMember: Bool
        /// The room's own posts are all here from this moment on; some before it may be missing. Nil:
        /// none is. The newest settles the dot; not the number, nor where the room opens.
        public var missingBefore: Date?

        public init(id: String, posts: [Post] = [], threads: [Thread] = [], receipts: [Receipt] = [], joined: Date?,
                    isMarkedUnread: Bool = false, step: ChatStep = .normal, serverCount: Int? = nil, isMember: Bool = true,
                    missingBefore: Date? = nil) {
            self.id = id
            self.posts = posts
            self.threads = threads
            self.receipts = receipts
            self.joined = joined
            self.isMarkedUnread = isMarkedUnread
            self.step = step
            self.serverCount = serverCount
            self.isMember = isMember
            self.missingBefore = missingBefore
        }
    }

    // MARK: What comes out

    public nonisolated enum State: Equatable, Sendable { case new, read, unknown }

    public nonisolated enum Mark: Equatable, Sendable {
        case none
        /// The red dot.
        case dot
        /// The red pill with its number: the new posts that mean me, and every one the server counts
        /// in a place on Folgen. `others`: not all of them mean me.
        case mentions(Int, others: Bool = false)

        /// Where it stands in a list: a number above a dot, a dot above nothing.
        public var rank: Int {
            switch self {
            case .mentions: 0
            case .dot: 1
            case .none: 2
            }
        }

        /// What VoiceOver reads after the name; nil without a mark (C52).
        public var spoken: String? {
            switch self {
            case .none: nil
            case .dot: "neu"
            case .mentions(1, others: false): "1 Erwähnung"
            case .mentions(let count, others: false): "\(count) Erwähnungen"
            case .mentions(1, others: true): "1 neuer Beitrag"
            case .mentions(let count, others: true): "\(count) neue Beiträge"
            }
        }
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
        /// Marked read by hand up to this post ("Gelesen" on a card in Aufholen, C56): the
        /// receipts of `seen`, the failure of a marking (C41).
        case marked(String, root: String?)
        /// The thread was marked read.
        case thread(String)
        /// The room was marked read, or "Alles gelesen" for the rooms.
        case room
        /// "Alles gelesen" for "Threads".
        case threads
        /// The room (`root` nil) or a thread is taken off Stumm (C61). Asked while it is still on it.
        case offStumm(root: String?)
    }

    /// What a reading writes. The same value goes to the server and into the marks here.
    public nonisolated struct Changes: Equatable, Sendable {
        public var receipts: [Receipt]
        public var clearsRoomMark: Bool
        /// Threads whose "ungelesen" goes.
        public var clearsThreadMarks: Set<String>
        /// A thread's first post was seen, and whether an older new post stands before it in the room is
        /// not known yet: nothing is read, and the same reading is asked for again (ios#668).
        public var waits: Bool

        public init(receipts: [Receipt] = [], clearsRoomMark: Bool = false, clearsThreadMarks: Set<String> = [], waits: Bool = false) {
            self.receipts = receipts
            self.clearsRoomMark = clearsRoomMark
            self.clearsThreadMarks = clearsThreadMarks
            self.waits = waits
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

    /// The clients look for threads with news back to this long before the start line; a thread
    /// with nothing newer counts as read.
    public static let lookBack: TimeInterval = 30 * 86_400

    public func state(of post: Post, in room: Room) -> State {
        let thread = post.root.flatMap { root in room.threads.first { $0.root == root } }
        return state(of: post, line: line(root: post.root, posts: thread?.replies ?? room.posts, in: room))
    }

    public func mark(of thread: Thread, in room: Room) -> Mark {
        room.isMember ? tally(thread, step: thread.step.step, in: room).mark : .none
    }

    /// The sum of its own posts and its threads. A room on Stumm takes from every thread, one let back
    /// in too, only what means me and a mark by hand (C100).
    public func mark(of room: Room) -> Mark {
        guard room.isMember else { return .none }
        var all = tally(nil, step: room.step, in: room)
        for thread in room.threads { all.add(tally(thread, step: room.step == .muted ? .muted : thread.step.step, in: room)) }
        return all.mark
    }

    /// The mark on "Threads".
    public func threadsMark(_ rooms: [Room]) -> Mark {
        var all = Tally()
        for room in rooms where room.isMember {
            for thread in room.threads { all.add(tally(thread, step: thread.step.step, in: room)) }
        }
        return all.mark
    }

    /// The new posts in its places on Folgen, whose number comes from the server.
    public func followedNews(in room: Room) -> [String] {
        guard room.isMember else { return [] }
        let own = room.step == .followed ? newPosts(root: nil, room.posts, in: room) : []
        return (own + room.threads.filter { $0.step.step == .followed }.flatMap { newPosts(of: $0, in: room) }).map(\.id)
    }

    /// The room's threads with news, the newest reply first: "1 Thread mit Neuem".
    public func threadsWithNews(in room: Room) -> [String] {
        room.threads.filter { mark(of: $0, in: room) != .none }
            .sorted { Self.lastReply($0) > Self.lastReply($1) }
            .map(\.root)
    }

    /// The new posts that mean me, as the marks count them (`tally`'s `mine`): none while
    /// "Erwähnungen und Antworten" is off or the member is not in the room. On Stumm they are all
    /// that counts (C59); "Aufholen" shows a muted place by them (hub#202).
    public func newMine(in room: Room, root: String? = nil) -> [Post] {
        guard room.isMember else { return [] }
        let thread = root.flatMap { root in room.threads.first { $0.root == root } }
        return meansMe(newPosts(root: root, posts(root, in: room), in: room), thread: thread, in: room)
    }

    /// Of these new posts, those that mean me: the one rule for the numbers (`tally`) and for
    /// "Aufholen" (`newMine`). None while "Erwähnungen und Antworten" is off; "@alle" is ordinary
    /// news on Folgen in a thread let back in (C100).
    private func meansMe(_ new: [Post], thread: Thread?, in room: Room) -> [Post] {
        guard account.mentionsOn else { return [] }
        let isAlleOrdinary = room.step == .muted && thread?.step.step == .followed
        return new.filter { $0.mentionsMe && !($0.isToAll && isAlleOrdinary) }
    }

    /// The number on "Zum Ende springen".
    public func newCount(in room: Room, root: String? = nil) -> Int {
        room.isMember ? newPosts(root: root, posts(root, in: room), in: room).count : 0
    }

    public func opening(_ room: Room, root: String? = nil, loaded: Loaded = .toReadPosition) -> Opening {
        let posts = posts(root, in: room), line = line(root: root, posts: posts, in: room)
        if loaded == .toReadPosition, isMissing(root, in: room) { return .loading }
        guard let first = posts.first(where: { state(of: $0, line: line) != .read }) else { return .end }
        switch loaded {
        case .notYet: return .loading
        case .failed: return .endReadingNothing
        case .toReadPosition: return state(of: first, line: line) == .new ? .firstNew(first.id) : .endReadingNothing
        }
    }

    // MARK: How far it is read

    /// The room's own timeline (`root` nil) or a thread is read up to here, as far as is known.
    public func readDate(root: String?, in room: Room) -> Date { line(root: root, posts: posts(root, in: room), in: room).date }

    /// Not every new post of the room itself (`root` nil) or of the thread is here: no number, and
    /// no place to open at yet.
    public func isMissing(_ root: String?, in room: Room) -> Bool {
        guard let root else { return room.missingBefore.map { $0 > readDate(root: nil, in: room) } ?? false }
        guard let thread = room.threads.first(where: { $0.root == root }), thread.isPartial else { return false }
        let read = readDate(root: root, in: room)
        return thread.replies.contains { $0.date > read }
    }

    /// What settled the dot is gone (the newest reply deleted, its author ignored) and those before
    /// it are not here yet: the dot stays until they are, not known is not read.
    private func isUndecided(_ thread: Thread, in room: Room) -> Bool {
        isMissing(thread.root, in: room) && newPosts(of: thread, in: room).isEmpty
    }

    /// The same for the room's own posts. A post by somebody else after the read position settled the
    /// dot before; a gap alone makes none.
    private func isUndecided(_ room: Room) -> Bool {
        guard isMissing(nil, in: room), newPosts(root: nil, room.posts, in: room).isEmpty else { return false }
        let read = readDate(root: nil, in: room)
        return room.posts.contains { $0.kind == .message && !$0.isImported && $0.sender != account.userID && $0.date > read }
    }

    /// Everything up to `date` is read. Something that reads further, up to `unsure`, may exist and
    /// is not known: what lies between is unknown, not new.
    private struct Line {
        var date = Date.distantPast
        var unsure = Date.distantPast

        mutating func reach(_ other: Date?, sent: Date? = nil) {
            guard let other else { unsure = max(unsure, sent ?? .distantFuture); return }
            date = max(date, other)
        }
    }

    private func line(root: String?, posts: [Post], in room: Room) -> Line {
        let own = root.map(Scope.thread) ?? .main
        var line = Line()
        line.reach(room.joined)
        for receipt in room.receipts where receipt.scope == own || receipt.scope == .unthreaded { line.reach(receipt.time, sent: receipt.sent) }
        if let mine = posts.filter({ $0.sender == account.userID && $0.kind == .message }).map(\.date).max() { line.reach(mine) }
        if root != nil, let base = account.readBase {
            if !room.receipts.contains(where: { $0.scope == own }) { line.reach(base) }
            if let last = posts.map(\.date).max(), last <= base - Self.lookBack { line.reach(last) }
        }
        return line
    }

    /// A post that is new to someone who has not seen it.
    private func canBeNew(_ post: Post) -> Bool {
        post.kind == .message && !post.isImported && !post.isDeleted && post.sender != account.userID && !account.ignored.contains(post.sender)
    }

    private func state(of post: Post, line: Line) -> State {
        guard canBeNew(post), post.date > line.date else { return .read }
        return post.date > line.unsure ? .new : .unknown
    }

    private func posts(_ root: String?, in room: Room) -> [Post] {
        guard let root else { return room.posts }
        return room.threads.first { $0.root == root }?.replies ?? []
    }

    private func newPosts(root: String?, _ posts: [Post], in room: Room) -> [Post] {
        let line = line(root: root, posts: posts, in: room)
        return posts.filter { state(of: $0, line: line) == .new }
    }

    private func newPosts(of thread: Thread, in room: Room) -> [Post] { newPosts(root: thread.root, thread.replies, in: room) }

    /// What one place shows, or several together: a number wins over the dot.
    private struct Tally {
        var number = 0
        /// How many of the number mean me.
        var mine = 0
        var isMarked = false

        var mark: Mark { number > 0 ? .mentions(number, others: number > mine) : isMarked ? .dot : .none }

        mutating func add(_ other: Tally) {
            number += other.number
            mine += other.mine
            isMarked = isMarked || other.isMarked
        }
    }

    /// The room's own posts (`thread` nil) or a thread's, each post once, as this step shows them.
    private func tally(_ thread: Thread?, step: ChatStep, in room: Room) -> Tally {
        let root = thread?.root, posts = thread?.replies ?? room.posts
        let new = newPosts(root: root, posts, in: room)
        let mine = meansMe(new, thread: thread, in: room).count
        var number = mine
        // What this device knows goes first: nothing new here is no mark (C107).
        if step == .followed, !new.isEmpty, let server = thread == nil ? room.serverCount : thread?.serverCount {
            let line = line(root: root, posts: posts, in: room)
            let most = isMissing(root, in: room) ? server : posts.count(where: { state(of: $0, line: line) != .read })
            number = max(number, min(server, most))
        }
        if thread?.isMarkedUnread ?? room.isMarkedUnread { return Tally(number: number, mine: mine, isMarked: true) }
        guard step != .muted else { return Tally(number: number, mine: mine) }
        let isOpen = thread.map { isUndecided($0, in: room) } ?? isUndecided(room)
        return Tally(number: number, mine: mine, isMarked: !new.isEmpty || isOpen)
    }

    private static func lastReply(_ thread: Thread) -> Date { thread.replies.map(\.date).max() ?? .distantPast }

    // MARK: Reading

    /// `date`: the time of the post seen, which the room may not have yet.
    public func changes(for reading: Reading, in room: Room, date: Date? = nil) -> Changes {
        switch reading {
        case .seen(let id, let root), .marked(let id, let root):
            // A thread's first post belongs to the room.
            if let root, root != id { return seen(id, root: root, in: room) }
            return root == nil ? seen(id, root: nil, in: room) : seenStart(id, date: date, in: room)

        case .thread(let root):
            var changes = Changes()
            changes.receipts = [receipt(.thread(root), on: posts(root, in: room).last, in: room)].compactMap(\.self)
            if room.threads.contains(where: { $0.root == root && $0.isMarkedUnread }) { changes.clearsThreadMarks = [root] }
            return changes

        case .room:
            var changes = Changes(clearsRoomMark: room.isMarkedUnread,
                                  clearsThreadMarks: Set(room.threads.filter(\.isMarkedUnread).map(\.root)))
            guard let newest = (room.posts + room.threads.flatMap(\.replies)).max(by: { $0.date < $1.date }),
                  let all = receipt(.unthreaded, on: newest, in: room) else { return changes }
            changes.receipts = [all]
            // A sync hands out one receipt per person and event: where one of mine is on that event
            // already, a client can miss the unthreaded one. What is new then gets its own as well.
            if room.receipts.contains(where: { $0.eventID == newest.id && $0.scope != .unthreaded }) {
                changes.receipts += [ownReceipt(root: nil, room.posts, in: room)].compactMap(\.self)
                changes.receipts += room.threads.compactMap { ownReceipt(root: $0.root, $0.replies, in: room) }
            }
            return changes

        case .threads:
            return Changes(receipts: room.threads.compactMap { ownReceipt(root: $0.root, $0.replies, in: room) },
                           clearsThreadMarks: Set(room.threads.filter(\.isMarkedUnread).map(\.root)))

        case .offStumm(let root):
            let own = root == nil && room.step == .muted ? receiptBeforeMention(root: nil, room.posts, in: room) : nil
            let threads = room.threads.filter { thread in
                guard thread.step.step == .muted else { return false }
                // With its room, not one that stays on Stumm by itself.
                return root.map { $0 == thread.root } ?? (thread.step.throughRoom && thread.own != .muted)
            }
            return Changes(receipts: ([own] + threads.map { receiptBeforeMention(root: $0.root, $0.replies, in: room) }).compactMap(\.self))
        }
    }

    /// The newest post seen, or the newest event behind it when nothing after it can be new: with
    /// the receipt on that one the server's own counts fall to 0 too.
    private func seen(_ id: String, root: String?, in room: Room) -> Changes {
        var changes = Changes()
        if let root {
            if room.threads.contains(where: { $0.root == root && $0.isMarkedUnread }) { changes.clearsThreadMarks = [root] }
        } else {
            changes.clearsRoomMark = room.isMarkedUnread
        }
        let scope = root.map(Scope.thread) ?? .main, posts = posts(root, in: room)
        guard let index = posts.firstIndex(where: { $0.id == id }) else {
            changes.receipts = [Receipt(scope, eventID: id, time: nil)]
            return changes
        }
        // Behind the post something may be missing that is not read.
        let isWhole = root == nil ? room.missingBefore.map { posts[index].date >= $0 } ?? true : !isMissing(root, in: room)
        let rest = posts[index...].dropFirst()
        let target = !isWhole || rest.contains(where: canBeNew) ? posts[index] : rest.last ?? posts[index]
        changes.receipts = [receipt(scope, on: target, in: room)].compactMap(\.self)
        return changes
    }

    /// A thread's first post, seen inside its thread. That says nothing about the posts before it in the
    /// room, and a receipt reads those too: only the room's first new post gets one. While some are
    /// missing, or it is not known how far the room is read, nothing is certain and it waits.
    private func seenStart(_ id: String, date: Date?, in room: Room) -> Changes {
        let index = room.posts.firstIndex { $0.id == id }, isWhole = !isMissing(nil, in: room)
        guard let date = index.map({ room.posts[$0].date }) ?? date else { return Changes(waits: !isWhole) }
        let line = line(root: nil, posts: room.posts, in: room)
        // Read already. The timeline gives whole seconds: until the room knows the post, it can be up to one later.
        guard line.date < (index == nil ? date + 1 : date) else { return Changes() }
        let before = (index.map { Array(room.posts[..<$0]) } ?? room.posts.filter { $0.date <= date }).map { state(of: $0, line: line) }
        // An older new post is certain: only the room itself can read this one now.
        if before.contains(.new) { return Changes() }
        guard isWhole, let index, !before.contains(.unknown) else { return Changes(waits: true) }
        return switch state(of: room.posts[index], line: line) {
        case .new: Changes(receipts: seen(id, root: nil, in: room).receipts)
        case .unknown: Changes(waits: true)
        case .read: Changes() // never new
        }
    }

    /// Nil when a receipt covers the post already. Not only to save a request: a second receipt on
    /// the same event can hide the first one from a client that starts later.
    private func receipt(_ scope: Scope, on post: Post?, in room: Room) -> Receipt? {
        guard let post else { return nil }
        let isCovered = room.receipts.contains { ($0.scope == scope || $0.scope == .unthreaded) && $0.time.map { $0 >= post.date } == true }
        return isCovered ? nil : Receipt(scope, eventID: post.id, time: post.date)
    }

    /// The room's or a thread's own receipt on its newest event, when something in it is not read.
    private func ownReceipt(root: String?, _ posts: [Post], in room: Room) -> Receipt? {
        let line = line(root: root, posts: posts, in: room)
        guard posts.contains(where: { state(of: $0, line: line) != .read }) else { return nil }
        return receipt(root.map(Scope.thread) ?? .main, on: posts.last, in: room)
    }

    /// The room's or a thread's own receipt up to just before the first post not read that means me.
    /// Nil while older posts are missing: one of them may mean me.
    private func receiptBeforeMention(root: String?, _ posts: [Post], in room: Room) -> Receipt? {
        guard !isMissing(root, in: room) else { return nil }
        let line = line(root: root, posts: posts, in: room)
        let open = posts.filter { state(of: $0, line: line) != .read }
        guard let oldest = open.first else { return nil }
        let scope = root.map(Scope.thread) ?? .main
        guard account.mentionsOn, let mention = open.first(where: \.mentionsMe) else { return receipt(scope, on: posts.last, in: room) }
        guard oldest.date < mention.date else { return nil }
        return receipt(scope, on: posts.last { $0.date < mention.date }, in: room)
    }

    public func applying(_ changes: Changes, to room: Room) -> Room {
        var room = room
        room.receipts += changes.receipts
        if changes.clearsRoomMark { room.isMarkedUnread = false }
        for index in room.threads.indices where changes.clearsThreadMarks.contains(room.threads[index].root) {
            room.threads[index].isMarkedUnread = false
        }
        return room
    }

    /// `refused`: the server answered and said no (a 400); false when it was not reached.
    public static func afterFailure(of reading: Reading, refused: Bool) -> Failure {
        // Asked for by hand: the reader is told. Seen in passing: no notice, and a receipt the
        // server refuses would be refused again.
        guard case .seen = reading else { return .putBack(notice: true) }
        return refused ? .putBack(notice: false) : .sendLater
    }

    // MARK: Seen

    /// A post is seen when its bottom edge is on screen, its timeline is in front, the app is
    /// active and the list is at rest. `bottom` and `screen` in the same coordinates, growing downwards.
    public static func isSeen(bottom: CGFloat, screen: ClosedRange<CGFloat>, isInFront: Bool, isActive: Bool, isAtRest: Bool) -> Bool {
        isInFront && isActive && isAtRest && screen.contains(bottom)
    }

    /// Whether what is seen now counts as read, or the reader only came past. `isAtEnd`: the newest
    /// post is on screen. `hasScrolled`: the reader has moved the list since arriving.
    public static func reads(after arrival: Arrival, isAtEnd: Bool, hasScrolled: Bool) -> Bool {
        // Never merge: the counter-check of iphoneblog#220 takes the reading of the end out.
        if isAtEnd, ProcessInfo.processInfo.environment["IPHONEBLOG_END_READS_NOTHING"] == "1" { return false }
        return switch arrival {
        case .readPosition, .notification: true
        case .loading: false
        case .fallback: isAtEnd && hasScrolled
        case .search: isAtEnd
        }
    }

    // MARK: The start line

    /// The start line from the account data `de.iphoneblog.read_base`, and what to write: nil when
    /// the account data has one already.
    public static func readBase(stored: [String: Any]?, now: Date) -> (base: Date, write: [String: Any]?) {
        if let ts = stored?["ts"] as? NSNumber { return (Date(timeIntervalSince1970: ts.doubleValue / 1000), nil) }
        return (now, ["ts": Int64((now.timeIntervalSince1970 * 1000).rounded())])
    }
}

/// Reads the start line, and writes it when this is the first client to look (C53).
public nonisolated enum ChatReadBase {
    /// `load`: the account data, nil when the server has none. `newestEvent`: the newest event's
    /// server time from the first sync; `clock`, the device's, only without one. Nil when the start
    /// line is not known: the server was not reached.
    public nonisolated(nonsending) static func settle(newestEvent: Date?, clock: Date, load: () async throws -> [String: Any]?,
                              save: ([String: Any]) async throws -> Void) async -> Date? {
        do {
            let line = ChatNews.readBase(stored: try await load(), now: newestEvent ?? clock)
            if let write = line.write { try await save(write) }
            return line.base
        } catch {
            return nil
        }
    }
}

/// Which posts light up: each new one once per visit (C21). A visit is one opening of a screen.
public nonisolated struct ChatNewsFlash: Sendable {
    private var lit: Set<String> = []

    public init() { }

    /// The posts of `seen` that light up now.
    public mutating func lights(seen: [String], new: Set<String>) -> [String] {
        seen.filter { new.contains($0) && lit.insert($0).inserted }
    }
}

/// Receipts of what was read without a network, kept until the server has them (C45).
public nonisolated struct ChatReceiptQueue: Equatable, Sendable {
    public nonisolated struct Entry: Equatable, Sendable {
        public let roomID: String
        public let receipt: ChatNews.Receipt
        public let isPrivate: Bool

        public init(roomID: String, receipt: ChatNews.Receipt, isPrivate: Bool = false) {
            self.roomID = roomID
            self.receipt = receipt
            self.isPrivate = isPrivate
        }
    }

    /// One per room and scope, the furthest.
    public private(set) var waiting: [Entry] = []

    public init() { }

    /// Reads back what `stored` wrote, after a restart.
    public init(stored: Data) {
        waiting = ((try? JSONDecoder().decode([Stored].self, from: stored)) ?? []).map(\.entry)
    }

    public var stored: Data { (try? JSONEncoder().encode(waiting.map(Stored.init))) ?? Data() }

    public mutating func add(_ entry: Entry) {
        guard let index = index(of: entry) else { return waiting.append(entry) }
        if let old = waiting[index].receipt.time, let new = entry.receipt.time, new <= old { return }
        waiting[index] = entry
    }

    /// The server took it (or a further one of the same room and scope).
    public mutating func sent(_ entry: Entry) {
        guard let index = index(of: entry) else { return }
        let old = waiting[index].receipt
        guard old.eventID == entry.receipt.eventID || old.time.flatMap({ old in entry.receipt.time.map { $0 >= old } }) == true else { return }
        waiting.remove(at: index)
    }

    private func index(of entry: Entry) -> Int? {
        waiting.firstIndex { $0.roomID == entry.roomID && $0.receipt.scope == entry.receipt.scope }
    }

    /// `thread`: as Matrix writes it, "main" or a root; nil without a thread.
    private nonisolated struct Stored: Codable {
        let room: String, thread: String?, event: String, time: Date?, isPrivate: Bool?

        init(_ entry: Entry) {
            room = entry.roomID
            event = entry.receipt.eventID
            time = entry.receipt.time
            isPrivate = entry.isPrivate
            thread = switch entry.receipt.scope {
            case .main: "main"
            case .thread(let root): root
            case .unthreaded: nil
            }
        }

        var entry: Entry {
            let scope: ChatNews.Scope = thread.map { $0 == "main" ? .main : .thread($0) } ?? .unthreaded
            return Entry(roomID: room, receipt: .init(scope, eventID: event, time: time), isPrivate: isPrivate ?? false)
        }
    }
}
