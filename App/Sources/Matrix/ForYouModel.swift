import Combine
import Foundation

/// "Für dich" (Thorsten, 2026-11-17): what concerns me, in one list, newest first. Mentions of me
/// (@me, @room; a reply to my message carries one), new replies in threads I take part in (#one
/// and the Blog's discussions), and the #one rooms with unread messages. The tab's badge counts
/// unread mentions and threads with new replies; unread room messages show on the #one tab.
@MainActor
final class ForYouModel: ObservableObject {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "Alles"
        case mentions = "Erwähnungen"
        case threads = "Threads"
        var id: String { rawValue }
    }

    enum Item: Identifiable, Equatable {
        case mention(MentionsModel.Mention)
        case thread(InvolvedThread)

        var id: String {
            switch self {
            case .mention(let mention): "m:" + mention.id
            case .thread(let thread): "t:" + thread.id
            }
        }

        var date: Date {
            switch self {
            case .mention(let mention): mention.date
            case .thread(let thread): thread.lastActivity
            }
        }

        var isUnread: Bool {
            switch self {
            case .mention(let mention): mention.unread
            case .thread(let thread): thread.isUnread
            }
        }
    }

    /// A #one room with unread messages, for "Alles".
    struct RoomNews: Identifiable, Equatable {
        let id: String
        let name: String
        let unread: Int
        let mentions: Int
        /// The newest message, for the room's entry in "Alles".
        var date: Date? = nil
        var lastSender: String? = nil
        var lastLine: String? = nil
    }

    @Published private(set) var threads: [InvolvedThread] = []
    @Published private(set) var rooms: [RoomNews] = []
    @Published private(set) var mentionItems: [MentionsModel.Mention] = []
    /// Thread names by `roomID|root` (ThreadNames).
    @Published private(set) var threadNames: [String: String] = [:]
    /// Threads marked "ungelesen" by `roomID|root` (ThreadMarks), here or on the web.
    @Published private(set) var markedThreads: Set<String> = []
    /// Rooms marked "ungelesen" (m.marked_unread), for a room's own messages.
    @Published private(set) var markedRooms: Set<String> = []

    private weak var session: ChatSession?
    private var watches = Set<AnyCancellable>()

    func attach(to session: ChatSession) {
        self.session = session
        session.mentions.$items
            .sink { [weak self, weak session] items in
                self?.mentionItems = items
                session?.threadMarks.watch(Set(items.map(\.roomID)))
                var seen = Set<String>()
                var roots: [(roomID: String, rootEventID: String, creator: String?)] = []
                for item in items {
                    guard let root = item.threadRoot, seen.insert(ThreadNames.key(item.roomID, root)).inserted else { continue }
                    roots.append((item.roomID, root, nil))
                }
                Task { await session?.threadNames.load(roots) }
            }
            .store(in: &watches)
        // Element's thread lists feed Für dich until our own views bring theirs (two-threads).
        ChatScreens.element.involvedThreads()
            .receive(on: RunLoop.main)
            .sink { [weak self, weak session] threads in
                self?.threads = threads
                session?.threadMarks.watch(Set(threads.map(\.roomID)))
                // The names of these threads, for "Für dich" and the Threads list.
                Task { await session?.threadNames.load(threads.map { ($0.roomID, $0.rootEventID, $0.rootSenderID) }) }
            }
            .store(in: &watches)
        // Every named thread of #one's rooms, for the Threads list (Thorsten, 2026-12-04).
        session.$oneRooms
            .map { $0.map(\.id) }
            .removeDuplicates()
            .filter { !$0.isEmpty }
            .sink { [weak session] ids in
                // Only #one's threads can be pinned (pinned threads, agreed with the web).
                ChatScreens.element.setPinnableRooms(Set(ids))
                // Every #one thread can carry an "ungelesen" flag (the Threads list shows them all).
                session?.threadMarks.watch(Set(ids))
                Task { await session?.threadNames.discover(roomIDs: ids) }
            }
            .store(in: &watches)
        // The thread cards in a channel ask for their names here (design C+).
        for screens in ChatScreens.all {
            screens.setThreadNameLoader { [weak session] roomID, rootEventID in
                Task { @MainActor in await session?.threadNames.load(roomID: roomID, rootEventID: rootEventID) }
            }
        }
        session.threadNames.$names
            .sink { [weak self] in
                self?.threadNames = $0
                for screens in ChatScreens.all { screens.setThreadNames($0) }
            }
            .store(in: &watches)
        session.threadMarks.$marked
            .sink { [weak self] in self?.markedThreads = $0 }
            .store(in: &watches)
        session.rooms.$rooms
            .map { Set($0.filter(\.isMarkedUnread).map(\.id)) }
            .removeDuplicates()
            .sink { [weak self] in self?.markedRooms = $0 }
            .store(in: &watches)
        session.rooms.$rooms.combineLatest(session.rooms.$channelIDs)
            .map { rooms, channels in
                rooms.filter { channels.contains($0.id) && $0.unreadMessages > 0 }
                    .map { RoomNews(id: $0.id, name: $0.name, unread: $0.unreadMessages, mentions: $0.unreadMentions,
                                    date: $0.lastActivity.map { Date(timeIntervalSince1970: Double($0) / 1000) },
                                    lastSender: $0.lastSender, lastLine: $0.lastLine) }
            }
            .removeDuplicates()
            .sink { [weak self] in self?.rooms = $0 }
            .store(in: &watches)
    }

    /// The list under a filter, newest first. Threads show only when they have news or once
    /// had; a thread with no new replies stays out of "Alles" to keep it about what is new.
    func items(_ filter: Filter) -> [Item] {
        let mentions = mentionItems.map(Item.mention)
        let threads = self.threads.map(Item.thread)
        let all: [Item] = switch filter {
        case .all: mentions + threads.filter(isUnread)
        case .mentions: mentions
        case .threads: threads
        }
        return all.sorted { $0.date > $1.date }
    }

    /// One entry per conversation (variant B, "Worum es geht"; Thorsten, phlp and Alex,
    /// 2026-12-02): a thread, or a room's messages outside threads. Mentions, a thread you are
    /// in and a room's unread messages that belong together become one entry.
    struct Conversation: Identifiable, Equatable {
        struct Person: Equatable { let id: String; let name: String }
        enum Reason { case mention, thread, room }
        let id: String
        let roomID: String
        /// The thread's root, nil for a room's messages outside threads.
        let threadRoot: String?
        /// The bold line: the thread's start, an article's title or "#room".
        let topic: String
        /// The topic is the thread's name or an article's title (bold, with the thread mark),
        /// not its first line (regular, no placeholder; design A2, 2026-12-06).
        var named = false
        /// "#bugs", "Diskussion", a room's name.
        let place: String
        let reason: Reason
        /// Who took part, newest first, without me; up to two show as avatars.
        let people: [Person]
        /// I am in the thread (started it, answered, was mentioned).
        let withMe: Bool
        /// The newest message: who and what. Nil for a room with news but no mention.
        let latest: (name: String, text: String)?
        let date: Date
        /// What is new here: unread mentions, a thread with new replies, a room's unread messages.
        let unread: Int
        /// A thread's replies, for VoiceOver ("6 Antworten").
        let replies: Int?
        /// What a tap opens: the thread, the newest mention's place, or the room.
        let open: Open

        enum Open: Equatable {
            case thread(roomID: String, root: String)
            case mention(MentionsModel.Mention)
            case room(String)
        }

        static func == (a: Self, b: Self) -> Bool {
            a.id == b.id && a.topic == b.topic && a.unread == b.unread && a.date == b.date
                && a.latest?.text == b.latest?.text && a.people == b.people
        }
    }

    /// The conversations under a filter, newest first. "Alles": every conversation with a
    /// mention, a thread with new replies, a room with news. "Erwähnungen": those with a
    /// mention. "Threads": every thread you are in.
    func conversations(_ filter: Filter, me: String) -> [Conversation] {
        var mentionsBy: [String: [MentionsModel.Mention]] = [:]
        if filter != .threads {
            for mention in mentionItems {
                mentionsBy[Self.key(mention.roomID, mention.threadRoot), default: []].append(mention)
            }
        }
        var threadsBy: [String: InvolvedThread] = [:]
        if filter != .mentions {
            for thread in threads where filter == .threads || isUnread(thread) || mentionsBy[Self.key(thread.roomID, thread.rootEventID)] != nil {
                threadsBy[Self.key(thread.roomID, thread.rootEventID)] = thread
            }
        }
        var roomsBy: [String: RoomNews] = [:]
        // Keyed like a mention in the room's own timeline, so the two become one entry.
        if filter == .all { for room in rooms { roomsBy[Self.key(room.id, nil)] = room } }

        // What the mentions and threads already show, by room: a room's newest line is often a
        // thread reply or a mention that has its own entry, and must not show twice.
        var shown: [String: Set<String>] = [:]
        for mention in mentionsBy.values.joined() { shown[mention.roomID, default: []].insert(mention.body) }
        for thread in threadsBy.values {
            shown[thread.roomID, default: []].formUnion([thread.rootText, thread.latestText].compactMap { $0 })
        }

        let keys = Set(mentionsBy.keys).union(threadsBy.keys).union(roomsBy.keys)
        return keys.compactMap { key in
            Self.conversation(key: key, mentions: (mentionsBy[key] ?? []).sorted { $0.date > $1.date },
                              thread: threadsBy[key], room: roomsBy[key], name: threadNames[key], me: me,
                              shownElsewhere: roomsBy[key].flatMap { shown[$0.id] } ?? [],
                              marked: isMarked(key))
        }
        .sorted { $0.date > $1.date }
    }

    static func key(_ roomID: String, _ root: String?) -> String { roomID + "|" + (root ?? "") }

    /// A thread with new replies, or marked "ungelesen".
    func isUnread(_ thread: InvolvedThread) -> Bool {
        thread.isUnread || markedThreads.contains(Self.key(thread.roomID, thread.rootEventID))
    }

    private func isUnread(_ item: Item) -> Bool {
        switch item {
        case .mention(let mention): mention.unread
        case .thread(let thread): isUnread(thread)
        }
    }

    /// The conversation `roomID|root` carries an "ungelesen" flag: the thread's (ThreadMarks), or
    /// for a room's own messages the room's (m.marked_unread).
    private func isMarked(_ key: String) -> Bool {
        guard let bar = key.firstIndex(of: "|") else { return false }
        return key[key.index(after: bar)...].isEmpty ? markedRooms.contains(String(key[..<bar])) : markedThreads.contains(key)
    }

    private static func conversation(key: String, mentions: [MentionsModel.Mention], thread: InvolvedThread?,
                                     room: RoomNews?, name: String? = nil, me: String,
                                     shownElsewhere: Set<String> = [], marked: Bool = false) -> Conversation? {
        let newest = mentions.first
        guard let roomID = newest?.roomID ?? thread?.roomID ?? room?.id else { return nil }
        let root = newest?.threadRoot ?? thread?.rootEventID

        var place = room.map { "#" + $0.name } ?? ""
        var title: String?
        if let newest {
            switch newest.place {
            case .channel(_, _, let name): place = "#" + (name ?? "")
            case .discussion(_, let articleTitle): place = "Diskussion"; title = articleTitle
            case .room(_, let name): place = name ?? ""
            }
        }
        if let thread { place = "#" + thread.roomName }
        // A thread's name comes first (ThreadNames), then its first line.
        let topic = (root == nil ? nil : name) ?? Self.firstLine(thread?.rootText) ?? title ?? (root == nil ? place : "Thread in " + place)

        var people: [Conversation.Person] = []
        func add(_ id: String?, _ name: String?) {
            guard let id, id != me, !people.contains(where: { $0.id == id }) else { return }
            people.append(.init(id: id, name: name ?? MentionsModel.localpart(id)))
        }
        // The newest speaker first.
        let threadIsNewer = (thread?.lastActivity ?? .distantPast) >= (newest?.date ?? .distantPast)
        if threadIsNewer { add(thread?.latestSenderID, thread?.latestSenderName) }
        for mention in mentions { add(mention.senderID, mention.senderName) }
        add(thread?.latestSenderID, thread?.latestSenderName)
        add(thread?.rootSenderID, thread?.rootSenderName)

        let latest: (name: String, text: String)?
        if threadIsNewer, let thread, let text = thread.latestText {
            latest = (thread.latestSenderName ?? MentionsModel.localpart(thread.latestSenderID ?? ""), text)
        } else if let newest {
            latest = (newest.senderName, newest.body)
        } else if let thread {
            latest = (thread.rootSenderName ?? MentionsModel.localpart(thread.rootSenderID), thread.rootText)
        } else if let room, let line = room.lastLine, !shownElsewhere.contains(line) {
            latest = (room.lastSender ?? "", line)
        } else {
            latest = nil
        }

        let unreadMentions = mentions.filter(\.unread).count
        // With a mention here, the mention decides: read it, and the row is read, even when the
        // room still counts other messages (ReadStateUITests; the room's count can lag behind an
        // unthreaded receipt). Without one, the room's unread messages count.
        // Marked "ungelesen" (ThreadMarks, m.marked_unread): unread, though everything is read.
        let unread = max(mentions.isEmpty
            ? max(thread?.isUnread == true ? 1 : 0, room?.unread ?? 0)
            : max(unreadMentions, thread?.isUnread == true ? 1 : 0), marked ? 1 : 0)
        let date = [newest?.date, thread?.lastActivity, room?.date].compactMap { $0 }.max() ?? .distantPast
        let open: Conversation.Open = if let root, thread != nil || newest == nil {
            .thread(roomID: roomID, root: root)
        } else if let newest {
            .mention(newest)
        } else {
            .room(roomID)
        }
        return Conversation(id: key, roomID: roomID, threadRoot: root, topic: topic,
                            named: (root != nil && name != nil) || (Self.firstLine(thread?.rootText) == nil && title != nil),
                            place: place,
                            reason: !mentions.isEmpty ? .mention : thread != nil ? .thread : .room,
                            people: people, withMe: thread != nil, latest: latest,
                            date: date,
                            unread: unread, replies: thread?.replies, open: open)
    }

    /// A thread's start as a title: its first line, without surrounding blanks.
    private static func firstLine(_ text: String?) -> String? {
        guard let line = text?.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces), !line.isEmpty else { return nil }
        return line
    }

    func unreadCount(_ filter: Filter) -> Int {
        items(filter).filter(isUnread).count + (filter == .all ? rooms.count : 0)
            + (filter == .all ? markedRooms.intersection(mentionItems.filter { $0.threadRoot == nil }.map(\.roomID)).count : 0)
    }

    /// The tab's badge: unread mentions and threads with new replies.
    var badge: Int { Self.badge(mentions: mentionItems, threads: threads, marked: markedThreads) }

    /// Unread mentions, threads with new replies, and the threads marked "ungelesen" that Für
    /// dich shows (one you are in, or with a mention) and that count nowhere else yet.
    static func badge(mentions: [MentionsModel.Mention], threads: [InvolvedThread], marked: Set<String>) -> Int {
        let unreadMentions = mentions.filter(\.unread)
        var counted = Set(unreadMentions.map { key($0.roomID, $0.threadRoot) })
        var shown = Set(mentions.compactMap { mention in mention.threadRoot.map { key(mention.roomID, $0) } })
        var count = unreadMentions.count
        for thread in threads {
            let id = key(thread.roomID, thread.rootEventID)
            shown.insert(id)
            if thread.isUnread { count += 1; counted.insert(id) }
        }
        return count + marked.intersection(shown).subtracting(counted).count
    }

    // MARK: Read and unread

    /// "Als gelesen markieren" on one entry (the web's readRow): its unread mentions get their
    /// receipts, its thread counts as seen, its "ungelesen" flag goes; a room's own messages are
    /// read up to the newest.
    func markRead(_ conversation: Conversation) async {
        guard let session else { return }
        let unread = mentionItems.filter { $0.unread && Self.key($0.roomID, $0.threadRoot) == conversation.id }
        if !unread.isEmpty { await session.mentions.markRead(unread) }
        if let root = conversation.threadRoot {
            let seen = threads.filter { $0.roomID == conversation.roomID && $0.rootEventID == root }
            if !seen.isEmpty { ChatScreens.element.markThreadsSeen(seen) }
            await session.threadMarks.set(roomID: conversation.roomID, root: root, marked: false)
        } else {
            let room = try? session.client.getRoom(roomId: conversation.roomID)
            if conversation.reason == .room { try? await room?.markAsRead(receiptType: .read) }
            if markedRooms.contains(conversation.roomID) { try? await room?.setUnreadFlag(newValue: false) }
        }
    }

    /// "Als ungelesen markieren": the thread's flag (ThreadMarks), or for a room's own messages the
    /// room's (m.marked_unread), as the web sets them.
    func markUnread(_ conversation: Conversation) async {
        guard let session else { return }
        if let root = conversation.threadRoot {
            await session.threadMarks.set(roomID: conversation.roomID, root: root, marked: true)
        } else {
            do {
                try await session.client.getRoom(roomId: conversation.roomID)?.setUnreadFlag(newValue: true)
            } catch {
                session.router.notice = "Das ließ sich gerade nicht als ungelesen markieren."
            }
        }
    }

    /// "Alle gelesen" for exactly what the filter shows: mentions through their receipts,
    /// threads as seen, and under "Alles" the rooms up to their newest message too.
    func markAllRead(_ filter: Filter) async {
        guard let session else { return }
        if filter != .threads { await session.mentions.markAllRead() }
        if filter != .mentions {
            let unread = threads.filter(\.isUnread)
            if !unread.isEmpty { ChatScreens.element.markThreadsSeen(unread) }
        }
        // The "ungelesen" flags of what the filter shows go too (the web's markAll).
        for conversation in conversations(filter, me: session.userID) {
            if let root = conversation.threadRoot, markedThreads.contains(conversation.id) {
                await session.threadMarks.set(roomID: conversation.roomID, root: root, marked: false)
            } else if conversation.threadRoot == nil, markedRooms.contains(conversation.roomID) {
                try? await session.client.getRoom(roomId: conversation.roomID)?.setUnreadFlag(newValue: false)
            }
        }
        if filter == .all {
            for room in rooms {
                try? await session.client.getRoom(roomId: room.id)?.markAsRead(receiptType: .read)
            }
        }
    }
}
