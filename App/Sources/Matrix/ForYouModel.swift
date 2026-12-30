import Combine
import Foundation
import IBChatKit

/// "Für dich", the notification centre (ios#413; rules v2, Thorsten 2026-12-15): the server's
/// notifications under the account's push rules (MentionsModel), one row per conversation, newest
/// first. Its list, its tab badge and the app icon show one number: the unread notifications, in
/// messages (a thread with three mentions counts 3), the same on every device. What is only new
/// since I was there (Neu: a thread I am in, a room's messages, a mark "ungelesen") shows on the
/// tiles in #one and Threads, never here.
@MainActor
final class ForYouModel: ObservableObject {
    @Published private(set) var threads: [InvolvedThread] = []
    @Published private(set) var mentionItems: [MentionsModel.Mention] = []
    /// Thread names by `roomID|root` (ThreadNames).
    @Published private(set) var threadNames: [String: String] = [:]
    /// Threads marked "ungelesen" by `roomID|root` (ThreadMarks), here or on the web.
    @Published private(set) var markedThreads: Set<String> = []
    /// Rooms marked "ungelesen" (m.marked_unread), for a room's own messages.
    @Published private(set) var markedRooms: Set<String> = []
    /// The tab's number per timeline (ForYouBadge.perTimeline), nil before the server's counts:
    /// the rows follow it (hub#205), and a room the server does not name has none (ios#556).
    @Published private(set) var counted: [ReadPushCounts.Timeline: Int]?
    /// The rooms' names, for a row the server's count makes.
    @Published private(set) var roomNames: [String: String] = [:]
    /// The other one in each conversation of two (hub#234), by room.
    @Published private(set) var partners: [String: Conversation.Person] = [:]
    /// The newest message of each conversation "Für dich" may show as read (ios#686).
    @Published private(set) var talks: [String: Talk] = [:]

    /// The badge's numbers came (ChatSession.showBadge).
    func setCounted(_ counted: [ReadPushCounts.Timeline: Int]?) {
        if self.counted != counted { self.counted = counted }
    }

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
        // The thread cards in a channel ask for their names through the session
        // (ChatHost.loadThreadName, design C+); the names go back to every view here.
        session.threadNames.$names
            .sink { [weak self] in
                self?.threadNames = $0
                for screens in ChatScreens.all { screens.setThreadNames($0) }
            }
            .store(in: &watches)
        session.threadNames.$lines
            .sink { for screens in ChatScreens.all { screens.setThreadRenames($0) } }
            .store(in: &watches)
        session.threadMarks.$marked
            .sink { [weak self] in self?.markedThreads = $0 }
            .store(in: &watches)
        session.rooms.$rooms
            .map { Dictionary($0.map { ($0.id, $0.name) }) { first, _ in first } }
            .removeDuplicates()
            .sink { [weak self] in self?.roomNames = $0 }
            .store(in: &watches)
        // @Published tells before the new value is in place; the next turn has it.
        session.directMessages.objectWillChange.map { _ in () }.merge(with: session.rooms.$rooms.map { _ in () })
            .receive(on: RunLoop.main)
            .compactMap { [weak session] in session?.partners }
            .removeDuplicates()
            .sink { [weak self] in self?.partners = $0 }
            .store(in: &watches)
        // A step or a block changes which ones there are.
        Publishers.MergeMany(session.directMessages.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                             session.rooms.$rooms.map { _ in () }.eraseToAnyPublisher(),
                             session.mentions.$blocked.map { _ in () }.eraseToAnyPublisher(),
                             ChatSteps.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher())
            .receive(on: RunLoop.main)
            .sink { [weak self, weak session] in
                guard let self, let session else { return }
                let talks = session.talks(known: self.talks)
                if talks != self.talks { self.talks = talks }
            }
            .store(in: &watches)
        session.rooms.$rooms
            .map { Set($0.filter(\.isMarkedUnread).map(\.id)) }
            .removeDuplicates()
            .sink { [weak self] in self?.markedRooms = $0 }
            .store(in: &watches)
    }

    /// One row per conversation (variant B, "Worum es geht"; Thorsten, phlp and Alex,
    /// 2026-12-02): a thread, an article, or a room's messages outside threads. Only
    /// notifications make a row; a thread I am in lends its start, name and people to its row.
    struct Conversation: Identifiable, Equatable {
        struct Person: Equatable { let id: String; let name: String }
        enum Reason { case mention, thread, room, article, direct }
        let id: String
        let roomID: String
        /// The thread's root, nil for a room's own messages and an article.
        let threadRoot: String?
        /// The bold line: the thread's name or start, an article's title or "#room".
        let topic: String
        /// The topic is the thread's name or an article's title (bold, with the thread mark),
        /// not its first line (regular, no placeholder; design A2, 2026-12-06).
        var named = false
        /// "#bugs", "Diskussion", "Blog", a room's name.
        let place: String
        let reason: Reason
        /// Who took part, newest first, without me; up to two show as avatars.
        let people: [Person]
        /// I am in the thread (started it, answered, was mentioned).
        let withMe: Bool
        /// The newest message: who and what.
        let latest: (name: String, text: String)?
        let date: Date
        /// Its unread notifications, in messages: what it adds to the badge.
        var unread: Int
        /// Of those, the ones the server counts and the list holds no entry for (hub#205): read
        /// by a receipt on the conversation's newest message.
        var uncovered = 0
        /// A thread's replies, for VoiceOver ("6 Antworten").
        let replies: Int?
        /// The oldest unread mention of me in the thread: where it opens (C27).
        var mention: String?
        /// What a tap opens: the thread, or the newest notification's place.
        let open: Open

        enum Open: Equatable {
            case thread(roomID: String, root: String)
            /// A room's own messages, where the list holds none of them (hub#205).
            case room(String)
            case mention(MentionsModel.Mention)
        }

        static func == (a: Self, b: Self) -> Bool {
            a.id == b.id && a.topic == b.topic && a.unread == b.unread && a.date == b.date
                && a.latest?.text == b.latest?.text && a.people == b.people && a.mention == b.mention
        }
    }

    /// A conversation's newest message, the reader's own included.
    struct Talk: Equatable {
        let partner: Conversation.Person
        let line: String
        let date: Date
    }

    /// The rows, newest first.
    func conversations(me: String) -> [Conversation] {
        Self.conversations(mentionItems, threads: threads, names: threadNames, me: me, counted: counted, roomNames: roomNames,
                           partners: partners, talks: talks, dates: Self.newestDate)
    }

    /// A timeline's newest post as the red dots know it (ChatNewsStore), nil where not loaded.
    private static func newestDate(_ timeline: ReadPushCounts.Timeline) -> Date? {
        guard let room = ChatNewsStore.shared.rooms[timeline.roomID] else { return nil }
        guard let root = timeline.root else { return room.posts.last?.date }
        return room.threads.first { $0.root == root }?.replies.last?.date
    }

    /// Für dich's number: the tab's and the app icon's, which the rows add up to (hub#205); before
    /// the server's counts, its unread notifications.
    var count: Int { Self.count(mentionItems, counted: counted) }

    nonisolated static func count(_ notifications: [MentionsModel.Mention]) -> Int {
        notifications.filter(\.unread).count
    }

    nonisolated static func count(_ notifications: [MentionsModel.Mention], counted: [ReadPushCounts.Timeline: Int]?) -> Int {
        counted.map { $0.values.reduce(0, +) } ?? count(notifications)
    }

    /// Without the rooms the member has left: those the server's counts do not name (ios#556).
    /// Before the first answer nothing is left out.
    nonisolated private static func inJoinedRooms(_ notifications: [MentionsModel.Mention],
                                                  _ counted: [ReadPushCounts.Timeline: Int]?) -> [MentionsModel.Mention] {
        guard let joined = counted.map({ Set($0.keys.map(\.roomID)) }) else { return notifications }
        return notifications.filter { joined.contains($0.roomID) }
    }

    /// What "Alle gelesen" reads: the unread notifications the rows show. One in a room the member has
    /// left is on no row, and gets no receipt (ios#556).
    func unread(of notifications: [MentionsModel.Mention]) -> [MentionsModel.Mention] {
        Self.inJoinedRooms(notifications, counted).filter(\.unread)
    }

    /// The rows for these notifications, newest first.
    /// `counted`: the tab's number per timeline (ForYouBadge.perTimeline). With it a room the
    /// server does not name, one the member has left, has no rows (ios#556), and each timeline's
    /// rows show what it counts there, a row of its own where the list holds nothing (hub#205).
    static func conversations(_ notifications: [MentionsModel.Mention], threads: [InvolvedThread],
                              names: [String: String], me: String, counted: [ReadPushCounts.Timeline: Int]? = nil,
                              roomNames: [String: String] = [:], partners: [String: Conversation.Person] = [:],
                              talks: [String: Talk] = [:], now: Date = .now,
                              dates: (ReadPushCounts.Timeline) -> Date? = { _ in nil }) -> [Conversation] {
        var grouped: [String: [MentionsModel.Mention]] = [:]
        for note in inJoinedRooms(notifications, counted) { grouped[key(note.roomID, note.conversationRoot), default: []].append(note) }
        var threadsBy: [String: InvolvedThread] = [:]
        for thread in threads { threadsBy[key(thread.roomID, thread.rootEventID)] = thread }
        var rows = grouped.compactMap { key, notes in
            conversation(key: key, notes: notes.sorted { $0.date > $1.date }, thread: threadsBy[key], name: names[key],
                         partner: notes.first.flatMap { partners[$0.roomID] }, me: me)
        }
        if let counted {
            cover(&rows, counted, names: names, roomNames: roomNames, partners: partners, dates: dates)
            keepRead(&rows, talks, counted, now: now)
        }
        return rows.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    /// What the server counts beyond the list's entries goes on the timeline's row, or on a row
    /// of its own with the room's or thread's name (never empty), at its newest post's time where
    /// the app knows it (`dates`), else at the list's end. An article's row keeps its own; the rest of the Blog room's goes on the room's.
    private static func cover(_ rows: inout [Conversation], _ counted: [ReadPushCounts.Timeline: Int],
                              names: [String: String], roomNames: [String: String], partners: [String: Conversation.Person],
                              dates: (ReadPushCounts.Timeline) -> Date?) {
        for (timeline, count) in counted where count > 0 {
            let listed = rows.filter { $0.roomID == timeline.roomID && $0.threadRoot == timeline.root }.reduce(0) { $0 + $1.unread }
            let missing = count - listed
            guard missing > 0 else { continue }
            let id = key(timeline.roomID, timeline.root)
            if let index = rows.firstIndex(where: { $0.id == id }) {
                rows[index].unread += missing
                rows[index].uncovered = missing
                continue
            }
            if let partner = partners[timeline.roomID] {
                var row = direct(partner, roomID: timeline.roomID, latest: nil, date: dates(timeline) ?? .distantPast, unread: missing)
                row.uncovered = missing
                rows.append(row)
                continue
            }
            let room = roomNames[timeline.roomID].flatMap { $0.isEmpty ? nil : $0 }
            let place = room.map { "#" + $0 } ?? "Raum"
            let name = timeline.root == nil ? nil : names[id]
            let topic = name ?? (timeline.root == nil ? place : "Thread in " + place)
            var row = Conversation(id: id, roomID: timeline.roomID, threadRoot: timeline.root, topic: topic, named: name != nil,
                                   place: place, reason: timeline.root == nil ? .room : .thread, people: [], withMe: false,
                                   latest: nil, date: dates(timeline) ?? .distantPast, unread: missing, replies: nil, mention: nil,
                                   open: timeline.root.map { .thread(roomID: timeline.roomID, root: $0) } ?? .room(timeline.roomID))
            row.uncovered = missing
            rows.append(row)
        }
    }

    /// So long a read conversation stays in "Für dich" after its newest message.
    static let talkStays: TimeInterval = 30 * 24 * 3600

    /// The server drops a notification that is no mention soon after it was read, so a read
    /// conversation comes from the app's own list (ios#686). Also while the server still has it, so
    /// that nothing moves when it goes. It adds to no number. Only conversations: rooms, threads and
    /// articles are as the server lists them.
    private static func keepRead(_ rows: inout [Conversation], _ talks: [String: Talk], _ counted: [ReadPushCounts.Timeline: Int], now: Date) {
        for (room, talk) in talks where counted[.init(roomID: room, root: nil)] == 0 && now.timeIntervalSince(talk.date) <= talkStays {
            let row = direct(talk.partner, roomID: room, latest: talk.line.isEmpty ? nil : ("", talk.line), date: talk.date, unread: 0)
            guard let index = rows.firstIndex(where: { $0.id == row.id }) else { rows.append(row); continue }
            if rows[index].unread == 0, rows[index].date <= row.date { rows[index] = row }
        }
    }

    static func key(_ roomID: String, _ root: String?) -> String { roomID + "|" + (root ?? "") }

    /// A conversation of two: one row, named after the other one, also when only the server counts it.
    private static func direct(_ partner: Conversation.Person, roomID: String, latest: (name: String, text: String)?, date: Date,
                               unread: Int) -> Conversation {
        Conversation(id: key(roomID, nil), roomID: roomID, threadRoot: nil, topic: partner.name, named: true, place: DirectMessagesTexts.title,
                     reason: .direct, people: [partner], withMe: true, latest: latest, date: date, unread: unread, replies: nil,
                     open: .room(roomID))
    }

    /// The number on a conversation's row under "Direkt": the one its row in "Für dich" has.
    func unread(inConversation roomID: String) -> Int {
        counted?[.init(roomID: roomID, root: nil)] ?? mentionItems.filter { $0.unread && $0.roomID == roomID }.count
    }

    /// A thread with new replies, or marked "ungelesen": Neu, for the Threads tile.
    func isUnread(_ thread: InvolvedThread) -> Bool {
        thread.isUnread || markedThreads.contains(Self.key(thread.roomID, thread.rootEventID))
    }

    private static func conversation(key: String, notes: [MentionsModel.Mention], thread: InvolvedThread?,
                                     name: String?, partner: Conversation.Person?, me: String) -> Conversation? {
        guard let newest = notes.first else { return nil }
        let roomID = newest.roomID
        if let partner {
            return direct(partner, roomID: roomID, latest: (newest.senderName, newest.body), date: newest.date, unread: Self.count(notes))
        }
        let root = newest.threadRoot

        var place: String
        var title: String?
        switch newest.place {
        case .channel(_, _, let name): place = "#" + (name ?? "")
        case .discussion(_, let articleTitle): place = newest.isArticle ? "Blog" : "Kommentare"; title = articleTitle
        case .room(_, let name): place = name ?? ""
        }
        if let thread { place = "#" + thread.roomName }
        // A thread's name comes first (ThreadNames), then its first line.
        let topic: String = if newest.isArticle {
            title ?? newest.body
        } else {
            (root == nil ? nil : name) ?? Self.firstLine(thread?.rootText) ?? title ?? (root == nil ? place : "Thread in " + place)
        }

        var people: [Conversation.Person] = []
        func add(_ id: String?, _ name: String?) {
            guard let id, id != me, !people.contains(where: { $0.id == id }) else { return }
            people.append(.init(id: id, name: DeletedAccounts.shownName(id, given: name)))
        }
        for note in notes { add(note.senderID, note.senderName) }
        add(thread?.latestSenderID, thread?.latestSenderName)
        add(thread?.rootSenderID, thread?.rootSenderName)

        let reason: Conversation.Reason = if notes.contains(where: \.highlight) {
            .mention
        } else if newest.isArticle {
            .article
        } else if root != nil {
            .thread
        } else {
            .room
        }
        let open: Conversation.Open = if let root { .thread(roomID: roomID, root: root) } else { .mention(newest) }
        return Conversation(id: key, roomID: roomID, threadRoot: root, topic: topic,
                            named: (root != nil && name != nil) || (Self.firstLine(thread?.rootText) == nil && title != nil),
                            place: place, reason: reason, people: people, withMe: thread != nil,
                            latest: newest.isArticle ? nil : (newest.senderName, newest.body),
                            date: newest.date, unread: Self.count(notes), replies: thread?.replies,
                            mention: root == nil ? nil : notes.last { $0.highlight && $0.unread }?.id, open: open)
    }

    /// A thread's start as a title: its first line, without surrounding blanks.
    private static func firstLine(_ text: String?) -> String? {
        guard let line = text?.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces), !line.isEmpty else { return nil }
        return line
    }

    // MARK: Read and unread

    /// "Gelesen" on one row (the web's readRow): its unread notifications get their receipts, its
    /// "ungelesen" flag goes.
    func markRead(_ conversation: Conversation) async {
        guard let session else { return }
        let unread = mentionItems.filter { $0.unread && Self.key($0.roomID, $0.conversationRoot) == conversation.id }
        if !unread.isEmpty { await session.mentions.markRead(unread) }
        if conversation.uncovered > 0 {
            if await !readUncovered(conversation, session: session) {
                session.router.notice = "Das ließ sich gerade nicht als gelesen markieren."
            }
            session.countsAsk.moved()
        }
        await clearMark(conversation, session: session)
    }

    /// What only the server counts (hub#205): a receipt on the conversation's newest message,
    /// through the red dots' sender, as a thread or room marked read by hand. Nobody knows which
    /// message the server counts, so in a room on Normal this takes the dot off plain posts after
    /// it too. The caller asks for the server's counts again, so row, tab and icon go down together.
    /// - Returns: whether there was a message to put it on.
    private func readUncovered(_ conversation: Conversation, session: ChatSession) async -> Bool {
        await session.news.sender.readCounted(roomID: conversation.roomID, root: conversation.threadRoot) {
            await session.newestMessage(roomID: conversation.roomID, root: conversation.threadRoot)
        }
    }

    /// "Als ungelesen markieren": the thread's flag (ThreadMarks), or for a room's own messages the
    /// room's (m.marked_unread), as the web sets them. A mark is Neu (Thorsten, 2026-12-15, "Shows
    /// as Neu"): its tile shows it, Für dich and the badges do not.
    func markUnread(_ conversation: Conversation) async {
        guard let session else { return }
        if let root = conversation.threadRoot {
            await session.threadMarks.set(roomID: conversation.roomID, root: root, marked: true)
        } else {
            await setRoomMark(conversation.roomID, marked: true)
        }
    }

    /// Sets or clears the room's m.marked_unread, nothing else. A room as read is more than that:
    /// ChatSession.markRoom.
    func setRoomMark(_ roomID: String, marked: Bool) async {
        guard let session else { return }
        do {
            try await session.roomMarks.set(roomID, marked: marked)
        } catch {
            session.router.notice = marked ? "Das ließ sich gerade nicht als ungelesen markieren."
                                           : "Das ließ sich gerade nicht als gelesen markieren."
        }
    }

    /// The row is marked "ungelesen" (Neu): its menu offers "Als gelesen markieren".
    func isMarked(_ conversation: Conversation) -> Bool {
        if let root = conversation.threadRoot {
            return markedThreads.contains(Self.key(conversation.roomID, root))
        }
        return markedRooms.contains(conversation.roomID)
    }

    private func clearMark(_ conversation: Conversation, session: ChatSession) async {
        guard isMarked(conversation) else { return }
        if let root = conversation.threadRoot {
            await session.threadMarks.set(roomID: conversation.roomID, root: root, marked: false)
        } else {
            try? await session.roomMarks.set(conversation.roomID, marked: false)
        }
    }

    /// "Alle gelesen": every notification Für dich shows gets read (receipts up to each, one per
    /// timeline). Marks are Neu and stay.
    func markAllRead() async {
        guard let session else { return }
        // Taken once, before the first receipt moves them. Each is read as its own "Als gelesen"
        // reads it (hub#205); the list's entries only up to the newest of them.
        let uncovered = conversations(me: session.userID).filter { $0.uncovered > 0 }
        let isListRead = await session.mentions.markRead(unread(of: mentionItems))
        guard !uncovered.isEmpty else { return }
        var missed = false
        for conversation in uncovered where await !readUncovered(conversation, session: session) { missed = true }
        // One notice for all of them; the list's own failure has said so already.
        if missed, isListRead { session.router.notice = "Nicht alles ließ sich als gelesen markieren. Versuch es gleich noch einmal." }
        session.countsAsk.moved()
    }
}
