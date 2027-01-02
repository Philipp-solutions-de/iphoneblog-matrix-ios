//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **The marks every screen shows** (ios#551): one answer for room tiles, the room bar, the Foyer,
// "Threads", the thread rows and the ends of a room. What the server said (ChatNewsFeed) with this
// device's own state on top: receipts it sent or found in the SDK's store, "ungelesen" flags, the
// steps and the server's counts. The rule is ChatNews; nothing here decides what is new.

import Combine
import Foundation

@MainActor
public final class ChatNewsStore: ObservableObject {
    public static let shared = ChatNewsStore(around: .init())

    /// This device's own state. The app sets it at sign-in.
    public struct Around {
        /// How far one receipt reads, and its event where known.
        public var readUpTo: (_ roomID: String, _ scope: ChatNews.Scope) -> (date: Date, event: String?)?
        /// Stumm, Normal, Folgen. Nil until they are read: `isMuted` and `isHidden` stand for Stumm then.
        public var steps: () -> ChatSteps.Settings?
        /// The server's count of notifications in the room itself (`root` nil) or in a thread; nil
        /// while it has not said.
        public var serverCount: (_ roomID: String, _ root: String?) -> Int?
        public var isMuted: (_ roomID: String) -> Bool
        public var isRoomMarked: (_ roomID: String) -> Bool
        /// The roots of the room's threads marked "ungelesen".
        public var markedThreads: (_ roomID: String) -> Set<String>
        public var isHidden: (_ roomID: String, _ root: String) -> Bool
        /// The app's one list of blocked people (ios#609), which every list leaves out; nil until it is
        /// said. Then the sync's own counts.
        public var blocked: () -> Set<String>?

        public init(readUpTo: @escaping (String, ChatNews.Scope) -> (date: Date, event: String?)? = { _, _ in nil },
                    steps: @escaping () -> ChatSteps.Settings? = { nil },
                    serverCount: @escaping (String, String?) -> Int? = { _, _ in nil },
                    isMuted: @escaping (String) -> Bool = { _ in false },
                    isRoomMarked: @escaping (String) -> Bool = { _ in false },
                    markedThreads: @escaping (String) -> Set<String> = { _ in [] },
                    isHidden: @escaping (String, String) -> Bool = { _, _ in false },
                    blocked: @escaping () -> Set<String>? = { nil }) {
            self.readUpTo = readUpTo
            self.steps = steps
            self.serverCount = serverCount
            self.isMuted = isMuted
            self.isRoomMarked = isRoomMarked
            self.markedThreads = markedThreads
            self.isHidden = isHidden
            self.blocked = blocked
        }
    }

    /// A room's own timeline (`root` nil) or a thread.
    public struct Place: Hashable, Sendable {
        public let roomID: String
        public let root: String?

        public init(roomID: String, root: String?) {
            self.roomID = roomID
            self.root = root
        }
    }

    public var around: Around { didSet { refresh() } }
    /// The rooms as they stand, this device's state included.
    @Published public private(set) var rooms: [String: ChatNews.Room] = [:]
    /// The newest edit of each post, as far as the sync told (`ChatNewsFeed.edits`).
    @Published private(set) var edits: [String: ChatNewsFeed.Edit] = [:]

    /// The app was away, or without a network, and has not been answered since.
    public var isBehind = false {
        didSet {
            guard isBehind else { return }
            timesBehind += 1
            isCurrent([])
            answered(everything: false)
            fellBehind.send()
        }
    }

    /// How often the app or the network was away: to be kept before asking, for `caughtUp`.
    public private(set) var timesBehind = 0

    /// An answer is here. One asked for before the app was away says nothing about what came since.
    /// - Returns: whether nothing is missing any more; false: ask again.
    public func caughtUp(asked: Int) -> Bool {
        guard asked == timesBehind else { return false }
        isBehind = false
        return true
    }

    /// The last answer left nothing open: a room without a mark has nothing new, it is not only that
    /// nobody could say yet. False at the start, when an answer is missing, and after being away.
    @Published public private(set) var knowsAll = false

    /// What the last asking brought: everything, or not yet.
    public func answered(everything: Bool) {
        if knowsAll != everything { knowsAll = everything }
    }

    /// The rooms the server has answered for since the app was last away. In the others, or after a request
    /// that failed, "nothing new" can be old (ios#630).
    @Published private var current: Set<String> = []

    /// The server could be asked for these rooms, and for no others.
    public func isCurrent(_ rooms: Set<String>) {
        if current != rooms { current = rooms }
    }

    /// For an open thread, which then asks for its replies again (ChatMissingReplies).
    let fellBehind = PassthroughSubject<Void, Never>()

    /// Asked for all new posts of a room or a thread when only the newest are known (ChatNewsLoader).
    public var wants: ((Place) -> Void)?
    /// The same by the reader's tap, also when it failed before. Back once it was asked for.
    public var asksAgain: ((Place) async -> Void)?

    /// The people this account has blocked: the app's one list, before it said it the sync's own.
    var ignored: Set<String> { around.blocked() ?? feed?.account.ignored ?? [] }

    private var feed: ChatNewsFeed?
    private var answered: Set<String> = []
    private var news = ChatNews(account: .init(userID: ""))
    private var marks: [Place: ChatNews.Mark] = [:]

    public init(around: Around) { self.around = around }

    // MARK: What came in

    /// The server's side after an answer. `rooms`: those loaded far enough to say what is new; for
    /// the others there is no answer yet. `current`: those the last answer was in time for; nil: all of them.
    public func show(_ feed: ChatNewsFeed, rooms: Set<String>, current: Set<String>? = nil) {
        self.feed = feed
        answered = rooms
        if edits != feed.edits { edits = feed.edits }
        isCurrent(current ?? rooms)
        refresh()
    }

    /// This device's state moved: a receipt, a flag, a setting.
    public func refresh() {
        guard let feed else { return }
        var account = feed.account
        account.mentionsOn = around.steps()?.mentionsOn ?? true
        account.ignored = ignored
        // The switch and a block move the marks and no room.
        let isSwitched = account.mentionsOn != news.account.mentionsOn || account.ignored != news.account.ignored
        news = ChatNews(account: account)
        let current = feed.rooms.filter { answered.contains($0.key) }.mapValues(withOwnState)
        guard current != rooms || isSwitched else { return }
        marks = [:]
        for (id, room) in current {
            marks[.init(roomID: id, root: nil)] = news.mark(of: room)
            for thread in room.threads { marks[.init(roomID: id, root: thread.root)] = news.mark(of: thread, in: room) }
        }
        rooms = current
    }

    /// Sign-out.
    public func forget() {
        feed = nil
        isBehind = false
        isCurrent([])
        answered(everything: false)
        wants = nil
        asksAgain = nil
        answered = []
        marks = [:]
        around = .init()
        rooms = [:]
        edits = [:]
    }

    private func withOwnState(_ room: ChatNews.Room) -> ChatNews.Room {
        var room = room
        func read(_ scope: ChatNews.Scope) {
            guard let own = around.readUpTo(room.id, scope) else { return }
            room.receipts.append(.init(scope, eventID: own.event ?? "", time: own.date))
        }
        read(.main)
        read(.unthreaded)
        room.isMarkedUnread = around.isRoomMarked(room.id)
        let marked = around.markedThreads(room.id)
        for root in marked where !room.threads.contains(where: { $0.root == root }) { room.threads.append(.init(root: root, replies: [])) }
        let steps = steps(for: room)
        room.step = steps.room(room.id)
        room.serverCount = around.serverCount(room.id, nil)
        for index in room.threads.indices {
            let thread = room.threads[index]
            room.threads[index].isMarkedUnread = marked.contains(thread.root)
            // A receipt only ever takes something away: where nothing is new there is none to look up.
            if news.mark(of: thread, in: room) != .none { read(.thread(thread.root)) }
            room.threads[index].step = steps.thread(roomID: room.id, root: thread.root)
            room.threads[index].own = steps.threads[ChatSteps.key(room.id, thread.root)] ?? .normal
            room.threads[index].serverCount = around.serverCount(room.id, thread.root)
        }
        return room
    }

    private func steps(for room: ChatNews.Room) -> ChatSteps.Settings {
        if let steps = around.steps() { return steps }
        var steps = ChatSteps.Settings()
        if around.isMuted(room.id) { steps.rooms[room.id] = .muted }
        for thread in room.threads where around.isHidden(room.id, thread.root) { steps.threads[ChatSteps.key(room.id, thread.root)] = .muted }
        return steps
    }

    // MARK: Asking. Nil: not known yet; the caller's own count stands.

    public func mark(roomID: String) -> ChatNews.Mark? { marks[.init(roomID: roomID, root: nil)] }

    /// A thread nobody answered in and nobody marked has nothing new.
    public func mark(roomID: String, root: String) -> ChatNews.Mark? {
        rooms[roomID] == nil ? nil : marks[.init(roomID: roomID, root: root)] ?? ChatNews.Mark.none
    }

    /// The new posts of the room itself (`root` nil) or of a thread. Nil too where there is news but
    /// not all of it is loaded.
    public func newCount(roomID: String, root: String?) -> Int? {
        guard let room = rooms[roomID] else { return nil }
        return news.isMissing(root, in: room) ? nil : news.newCount(in: room, root: root)
    }

    /// The new posts that mean me in a room's own posts (`root` nil) or a thread (ChatNews.newMine).
    public func newMine(roomID: String, root: String?) -> [ChatNews.Post] {
        rooms[roomID].map { news.newMine(in: $0, root: root) } ?? []
    }

    /// The threads with something new, newest first; "ungelesen" ones too.
    public func threadsWithNews(roomID: String) -> [String] { rooms[roomID].map(news.threadsWithNews) ?? [] }

    /// When a reply was written, where it is known here.
    func date(roomID: String, root: String, reply: String) -> Date? {
        rooms[roomID]?.threads.first { $0.root == root }?.replies.first { $0.id == reply }?.date
    }

    func deletedReplies(roomID: String) -> Set<String> { rooms[roomID].map(Self.deletedReplies) ?? [] }

    static func deletedReplies(_ room: ChatNews.Room) -> Set<String> {
        Set(room.threads.lazy.flatMap(\.replies).filter(\.isDeleted).map(\.id))
    }

    /// "Threads" over these rooms.
    public func threadsMark(in roomIDs: Set<String>) -> ChatNews.Mark? {
        let known = rooms.values.filter { roomIDs.contains($0.id) }
        return known.isEmpty ? nil : news.threadsMark(known)
    }

    /// Where reading on another device could take a dot away. A flag alone is not among them: no
    /// receipt clears it.
    public var placesWithNews: [Place] {
        rooms.values.flatMap { room in
            ([nil] + room.threads.map(\.root)).filter { news.newCount(in: room, root: $0) > 0 }.map { Place(roomID: room.id, root: $0) }
        }
    }

    /// The new posts in places on Folgen: their number is the server's.
    public var followedNews: Set<String> { Set(rooms.values.flatMap(news.followedNews)) }

    /// Where the room or thread opens.
    public func opening(roomID: String, root: String?, loaded: ChatNews.Loaded = .toReadPosition) -> ChatNews.Opening? {
        rooms[roomID].map { news.opening($0, root: root, loaded: loaded) }
    }

    /// The same, for whoever reads by it: "nothing new" counts only while it is up to date (ios#630). A first
    /// new post stays the first, whatever came after it.
    public func sureOpening(roomID: String, root: String?) -> ChatNews.Opening? {
        let opening = opening(roomID: roomID, root: root)
        return opening == .end && !current.contains(roomID) ? nil : opening
    }

    /// The room or thread is about to open: its new posts are needed now, or as soon as there is an
    /// answer for the room.
    public func complete(_ place: Place) {
        if let room = rooms[place.roomID], !news.isMissing(place.root, in: room) { return }
        wants?(place)
    }

    /// "Zum ersten Neuen" (ios#626): nothing is asked where nothing is missing.
    func askAgain(_ place: Place) async {
        if let room = rooms[place.roomID], !news.isMissing(place.root, in: room) { return }
        await asksAgain?(place)
    }

    /// The same before the room (`root` nil) or a thread comes off Stumm (C61), with the threads that
    /// come off with it, and waits for the answer: at most `limit`, the reader has tapped already.
    public func completeForLeavingStumm(roomID: String, root: String?, within limit: Duration = .seconds(2)) async {
        func missing() -> [Place] {
            let place = Place(roomID: roomID, root: root)
            guard let room = rooms[roomID] else { return [place] }
            let through = root == nil ? room.threads.filter(\.step.throughRoom).map { Place(roomID: roomID, root: $0.root) } : []
            return ([place] + through).filter { news.isMissing($0.root, in: room) }
        }
        missing().forEach(complete)
        let end = ContinuousClock.now + limit
        while !missing().isEmpty, ContinuousClock.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    }

    public func newestPost(in place: Place) -> String? {
        guard let room = rooms[place.roomID] else { return nil }
        let posts = place.root.map { root in room.threads.first { $0.root == root }?.replies ?? [] } ?? room.posts
        return posts.max { $0.date < $1.date }?.id
    }

    /// Read up to here, as far as is known.
    public func readDate(roomID: String, root: String?) -> Date? { rooms[roomID].map { news.readDate(root: root, in: $0) } }

    /// Whether a post on screen is new. It can be there before its answer is, so what the row
    /// shows decides; nil where nothing is known about the room.
    public func isNew(_ post: ChatNews.Post, roomID: String) -> Bool? {
        guard let room = rooms[roomID] else { return nil }
        let known = post.root.map { root in room.threads.first { $0.root == root }?.replies ?? [] } ?? room.posts
        return news.state(of: known.first { $0.id == post.id } ?? post, in: room) == .new
    }

    /// The oldest new reply that mentions me: the post Für dich lists the thread for (C27).
    /// `listed`: that post as Für dich's list has it. It counts while the thread's replies are not
    /// all known, as right after the start; once they are, their marks decide.
    public func newMention(roomID: String, root: String, listed: String? = nil) -> String? {
        guard let room = rooms[roomID], let thread = room.threads.first(where: { $0.root == root }),
              !thread.isPartial || listed == nil else { return listed }
        return thread.replies.first { $0.mentionsMe && news.state(of: $0, in: room) == .new }?.id
    }

    /// What a reading writes. `date`: the time of the post seen, which may be on screen before its
    /// answer is here. `newest`: a thread's latest reply as the caller's list has it, which can be
    /// ahead of the answers too.
    public func changes(for reading: ChatNews.Reading, roomID: String, date: Date? = nil,
                        newest: (eventID: String, date: Date)? = nil) -> ChatNews.Changes {
        // Before the first answer the marks set on this device or read by it still count, and every post is missing.
        let room = rooms[roomID] ?? withOwnState(.init(id: roomID, joined: nil, missingBefore: .distantFuture))
        var changes = news.changes(for: reading, in: room, date: date)
        if case .thread(let root) = reading, let newest,
           newest.date > room.threads.first(where: { $0.root == root })?.replies.last?.date ?? .distantPast {
            changes.receipts = [.init(.thread(root), eventID: newest.eventID, time: newest.date)]
        }
        if case .seen(let id, _) = reading { changes.receipts.fill(id, date: date) }
        if case .marked(let id, _) = reading { changes.receipts.fill(id, date: date) }
        return changes
    }
}

private extension [ChatNews.Receipt] {
    /// The post's time where its receipt has none yet.
    mutating func fill(_ id: String, date: Date?) {
        for index in indices where self[index].eventID == id && self[index].time == nil {
            self[index].time = date
        }
    }
}
