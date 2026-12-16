//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The Threads tab: every thread you take part in, across all channels, newest activity first,
// unread ones marked; a tap opens the thread (design proposal, "Threads"). Element X has a
// thread list per room only, so this one is ours: the SDK's per-room ThreadListService gives
// the threads and keeps them live, and the server's thread API (`include=participated`)
// says which of them you wrote in.

import Combine
import MatrixRustSDK
import SwiftUI

// MARK: - Model

/// What a message's thread row shows, for every thread in the joined rooms: the reply count,
/// the last reply's time, up to three repliers, and whether it is unread here. The threads
/// model fills it from the SDK's thread lists; the repliers come from the server's thread
/// relations, fetched once per new reply count.
@MainActor
final class ChatThreadActivity: ObservableObject {
    struct Thread: Equatable {
        var replies: Int
        var lastReply: Date?
        var latestIsOwn: Bool
        var repliers: [TimelineItemSender] = []
        /// The server's reply count, from the relations call; the SDK's counts can be off.
        var serverReplies: Int?
        /// The newest replies (at most 100), from the same relations call; the "N neu" count.
        var replyLog: [ChatThreadCount.Reply]?
        /// The newest message this account's read receipts (any device) cover in this thread.
        var receiptRead: Date?
    }

    /// The result of one relations fetch.
    struct Fetched {
        var senders: [TimelineItemSender]
        var count: Int
        var log: [ChatThreadCount.Reply]
        var readUpTo: Date?
    }

    static let shared = ChatThreadActivity()
    var ownUserID = ""

    @Published private(set) var threads: [String: Thread] = [:]
    /// Threads you take part in that have news for you; the Threads row's count.
    @Published private(set) var unreadInvolved = 0
    /// Fetches the newest repliers of one thread (room, root) from the server.
    /// Nil when the server did not answer: then nothing changes (a failed fetch once stored 0,
    /// and the row read "Noch keine Antworten" under three repliers, Thorsten 2026-11-17).
    var fetchRepliers: ((String, String) async -> Fetched?)?
    /// Where this account's read receipts stand in one thread (room, root); nil without one.
    var fetchReadMark: ((String, String) async -> Date?)?
    private var fetched: [String: Int] = [:]
    private var markChecked: [String: Date] = [:]
    /// The newest reply each thread's receipt was looked up for, for the badge (#275).
    private var markAskedFor: [String: Date] = [:]

    static func key(_ roomID: String, _ rootEventID: String) -> String { "\(roomID)|\(rootEventID)" }

    func thread(roomID: String, rootEventID: String) -> Thread? { threads[Self.key(roomID, rootEventID)] }

    func isUnread(roomID: String, rootEventID: String) -> Bool {
        guard let thread = thread(roomID: roomID, rootEventID: rootEventID), let last = thread.lastReply,
              !thread.latestIsOwn else { return false }
        return ChatThreadSeen.isUnread(key: Self.key(roomID, rootEventID), lastActivity: last, receipt: thread.receiptRead)
    }

    /// Where this account's read receipts stand in the thread `roomID|rootEventID`, once known.
    func receipt(key: String) -> Date? { threads[key]?.receiptRead }

    /// Signed out: nothing of the last account's threads stays in memory (ios#378).
    func reset() {
        ownUserID = ""
        threads = [:]
        unreadInvolved = 0
        fetched = [:]
        markChecked = [:]
        markAskedFor = [:]
        involved = [:]
        lastRecheck = .distantPast
        fetchRepliers = nil
        fetchReadMark = nil
    }

    /// The threads you take part in that could be unread (key → last activity), so opening one
    /// recounts the Threads row at once.
    private var involved: [String: Date] = [:]

    func update(_ new: [String: Thread], unreadInvolved: Int, involved: [String: Date] = [:]) {
        self.involved = involved
        var merged = new
        for (key, thread) in new {
            merged[key]?.repliers = threads[key]?.repliers ?? thread.repliers
            merged[key]?.serverReplies = threads[key]?.serverReplies
            merged[key]?.replyLog = threads[key]?.replyLog
            merged[key]?.receiptRead = threads[key]?.receiptRead
        }
        if merged != threads { threads = merged }
        if unreadInvolved != self.unreadInvolved { self.unreadInvolved = unreadInvolved }
    }

    /// Called by a visible thread row: loads its repliers when the count changed since last time.
    /// `hint` is the timeline's own count; a change in it means a new reply to fetch.
    func loadRepliers(roomID: String, rootEventID: String, hint: Int) {
        let key = Self.key(roomID, rootEventID)
        guard fetched[key] != hint, let fetchRepliers else {
            refreshReadMark(roomID: roomID, rootEventID: rootEventID)
            return
        }
        fetched[key] = hint
        markChecked[key] = .now
        Task {
            guard let result = await fetchRepliers(roomID, rootEventID) else {
                fetched[key] = nil // try again when the row next appears
                return
            }
            var thread = threads[key] ?? Thread(replies: result.count, lastReply: nil, latestIsOwn: false)
            if !result.senders.isEmpty { thread.repliers = result.senders }
            thread.serverReplies = result.count
            thread.replyLog = result.log
            thread.receiptRead = ChatThreadSeen.merge(key: key, thread.receiptRead, result.readUpTo)
            threads[key] = thread
        }
    }

    /// The web or another device may have read the thread since: its receipts again, at most
    /// every 20 seconds per thread (they come from the local store; an event's time may be fetched).
    private func refreshReadMark(roomID: String, rootEventID: String) {
        let key = Self.key(roomID, rootEventID)
        guard let fetchReadMark, threads[key]?.replyLog != nil,
              markChecked[key].map({ Date.now.timeIntervalSince($0) > 20 }) ?? true else { return }
        markChecked[key] = .now
        Task {
            let mark = await fetchReadMark(roomID, rootEventID)
            if var thread = threads[key] {
                let merged = ChatThreadSeen.merge(key: key, thread.receiptRead, mark)
                guard merged != thread.receiptRead else { return }
                thread.receiptRead = merged
                threads[key] = thread
                recountInvolved()
            }
        }
    }

    /// How many replies are new since you last read the thread: nil until its replies are fetched.
    /// `followed`: you started it or took part (a thread you never opened then counts all of
    /// others' replies).
    func newReplies(roomID: String, rootEventID: String, followed: Bool) -> Int? {
        let key = Self.key(roomID, rootEventID)
        guard let thread = threads[key], let log = thread.replyLog else { return nil }
        let readUpTo = ChatThreadSeen.readUpTo(key: key, receipt: thread.receiptRead)
        return ChatThreadCount.newReplies(log, ownUserID: ownUserID, readUpTo: readUpTo, followed: followed)
    }

    /// The oldest reply of others since the reader last read the thread (issue 240): its replies
    /// fetched fresh, so one that came in since the row loaded counts, else the ones known. The
    /// fetch gets two seconds; the thread should not wait longer to open.
    func firstNewReply(roomID: String, rootEventID: String) async -> String? {
        let key = Self.key(roomID, rootEventID)
        var log = threads[key]?.replyLog
        var receiptRead = threads[key]?.receiptRead
        if let fetchRepliers {
            let fetch = Task { await fetchRepliers(roomID, rootEventID) }
            let deadline = Task { try? await Task.sleep(for: .seconds(2)); fetch.cancel() }
            let result = await fetch.value
            deadline.cancel()
            if let result {
                log = result.log
                receiptRead = ChatThreadSeen.merge(key: key, receiptRead, result.readUpTo)
                var thread = threads[key] ?? Thread(replies: result.count, lastReply: nil, latestIsOwn: false)
                if !result.senders.isEmpty { thread.repliers = result.senders }
                thread.serverReplies = result.count
                thread.replyLog = result.log
                thread.receiptRead = receiptRead
                threads[key] = thread
            }
        }
        guard let log else { return nil }
        let readUpTo = ChatThreadSeen.readUpTo(key: key, receipt: receiptRead)
        // Opened from "Für dich": a thread you take part in, so one never read counts in full.
        return ChatThreadCount.firstNew(log, ownUserID: ownUserID, readUpTo: readUpTo, followed: true)
    }

    /// A thread was opened or marked read: an "ungelesen" flag goes (ChatThreadMarks), as on the
    /// web. Opening alone reads nothing: what the reader saw is read by the receipts the thread's
    /// timeline sends (noteReceipt), so the phone and the web agree (hub#54).
    func opened(roomID: String, rootEventID: String) {
        ChatThreadMarks.shared.clear(roomID: roomID, rootEventID: rootEventID)
        recountInvolved()
        objectWillChange.send()
    }

    /// This device sent a read receipt in the thread, up to a message of `upTo`: the thread reads
    /// as read up to there at once, before the receipt comes back through the sync.
    func noteReceipt(roomID: String, rootEventID: String, upTo: Date) {
        let key = Self.key(roomID, rootEventID)
        let merged = ChatThreadSeen.merge(key: key, threads[key]?.receiptRead, upTo)
        if var thread = threads[key], thread.receiptRead != merged {
            thread.receiptRead = merged
            threads[key] = thread
        }
        recountInvolved()
        objectWillChange.send()
    }

    /// The receipt this device sent did not reach the server ("Gelesen" with an expired token,
    /// ios#379): the thread reads as before again, so the phone does not show it read while
    /// the web and the other devices show it unread.
    func undoReceipt(roomID: String, rootEventID: String, to previous: Date?) {
        let key = Self.key(roomID, rootEventID)
        ChatThreadSeen.replace(key: key, previous)
        if var thread = threads[key] {
            thread.receiptRead = previous
            threads[key] = thread
        }
        recountInvolved()
        objectWillChange.send()
    }

    private func recountInvolved() {
        // A thread marked "ungelesen" (ChatThreadMarks) stays counted whatever its receipt says.
        let marked = ChatThreadMarks.shared.marked
        let count = involved.filter {
            marked.contains($0.key)
                || ChatThreadSeen.isUnread(key: $0.key, lastActivity: $0.value, receipt: threads[$0.key]?.receiptRead)
        }.count
        if count != unreadInvolved { unreadInvolved = count }
    }

    /// The tile badge, "Für dich" and the Threads row count threads that may never have been a
    /// row on screen, so their read receipts were never looked up, and a thread read on the web
    /// counted as new while its row looked read (#275). Looks up the receipt of each thread that
    /// looks unread, once per newest reply; the counts drop as the answers come in.
    func checkReadMarks(_ unread: [ChatThreadEntry]) {
        guard let fetchReadMark else { return }
        for entry in unread where markAskedFor[entry.id] != entry.lastActivity {
            let key = entry.id
            markAskedFor[key] = entry.lastActivity
            Task {
                guard let mark = await fetchReadMark(entry.roomID, entry.rootEventID) else { return }
                setReceipt(mark, key: key, entry: entry)
            }
        }
    }

    /// The web or another device may have read threads since their receipts were looked up
    /// (checkReadMarks asks once per newest reply): asks again for every thread that still looks
    /// unread, at most every five seconds. Für dich calls it whenever it shows (hub#54: a thread
    /// read on the web stayed unread in the app's Für dich and badge). The lookup reads the
    /// receipts sync has brought, and a receipt sent on the web a moment ago may still be on its
    /// way: a thread that still looks unread is asked again, three times in all, 3 s apart.
    func recheckReadMarks() {
        guard let fetchReadMark, Date.now.timeIntervalSince(lastRecheck) > 5 else { return }
        lastRecheck = .now
        for (key, lastActivity) in involved {
            guard let bar = key.firstIndex(of: "|"),
                  ChatThreadSeen.isUnread(key: key, lastActivity: lastActivity, receipt: threads[key]?.receiptRead) else { continue }
            let roomID = String(key[..<bar]), root = String(key[key.index(after: bar)...])
            Task {
                for attempt in 0..<3 {
                    if attempt > 0 { try? await Task.sleep(for: .seconds(3)) }
                    guard let mark = await fetchReadMark(roomID, root) else { continue }
                    let merged = ChatThreadSeen.merge(key: key, threads[key]?.receiptRead, mark)
                    if var thread = threads[key], thread.receiptRead != merged {
                        thread.receiptRead = merged
                        threads[key] = thread
                    }
                    recountInvolved()
                    objectWillChange.send()
                    if !ChatThreadSeen.isUnread(key: key, lastActivity: lastActivity, receipt: merged) { return }
                }
            }
        }
    }

    private var lastRecheck = Date.distantPast

    /// Stores a thread's read receipt and recounts; a thread not in the activity yet gets an entry.
    func setReceipt(_ mark: Date, key: String, entry: ChatThreadEntry) {
        var thread = threads[key] ?? Thread(replies: entry.replies, lastReply: entry.lastActivity, latestIsOwn: entry.latestIsOwn)
        let merged = ChatThreadSeen.merge(key: key, thread.receiptRead, mark)
        guard thread.receiptRead != merged else { return }
        thread.receiptRead = merged
        threads[key] = thread
        recountInvolved()
    }
}

/// Thread names (de.iphoneblog.thread.name), set by the app: the thread's title in the list.
@MainActor
public final class ChatKitThreadNames: ObservableObject {
    public static let shared = ChatKitThreadNames()
    /// By `roomID|rootEventID`.
    @Published public var names: [String: String] = [:]
    public func name(roomID: String, rootEventID: String) -> String? { names["\(roomID)|\(rootEventID)"] }
    /// Asks the app to fetch a thread's name (ThreadNames.load, at most once a minute per
    /// thread); the answer arrives in `names`. A thread card in the channel calls it on appear.
    public var load: ((_ roomID: String, _ rootEventID: String) -> Void)?
    /// The app's rule and write for a thread's name (ThreadNames), for the list's menu on the
    /// iPad, whose thread cards show no header to rename in (Thorsten, 2026-12-10).
    public var mayRename: ((_ roomID: String, _ rootEventID: String) async -> Bool)?
    public var rename: ((_ roomID: String, _ rootEventID: String, _ name: String) async throws -> Void)?
}

struct ChatThreadEntry: Identifiable, Equatable {
    var id: String { "\(roomID)|\(rootEventID)" }
    let roomID: String
    let roomName: String
    let isDirect: Bool
    let rootEventID: String
    let rootSender: TimelineItemSender
    let root: ChatPreviewText
    var rootText: String { root.text }
    let replies: Int
    let latestSender: TimelineItemSender?
    let latest: ChatPreviewText?
    var latestText: String? { latest?.text }
    let latestIsOwn: Bool
    /// The newest message in the thread, root or reply.
    let lastActivity: Date
    /// You wrote in it (its start post or a reply). The Threads list also shows every named
    /// thread; "Für dich" and the unread count only yours (Thorsten, 2026-12-04).
    var isMine = true
    /// The newest reply's event, for "Gelesen" (a threaded read receipt on it).
    var latestEventID: String?
}

@MainActor
final class ChatThreadsListModel: ObservableObject {
    @Published private(set) var entries: [ChatThreadEntry] = []
    @Published private(set) var hasLoaded = false

    private let client: Client
    private let ownUserID: String
    private var services: [String: (service: ThreadListService, handle: TaskHandle)] = [:]
    private var itemsByRoom: [String: [ThreadListItem]] = [:]
    /// Names and pictures the SDK's thread list does not carry yet (lazy-loaded members, as the
    /// Blog bot showed as "@iphoneblog:iphoneblog.de", Philip 2026-11-17): from the room member,
    /// else the profile. Looked up once per person.
    private var people: [String: TimelineItemSender] = [:]
    /// Article roots preview as the article's title, not their URL: the bot's
    /// `de.iphoneblog.article` field, read once per root ("" when there is none).
    private var articleTitles: [String: String] = [:]
    private var looking: Set<String> = []
    private var roomInfo: [String: (name: String, isDirect: Bool)] = [:]
    /// Root event IDs of threads you wrote in, per room, from the server.
    private var participated: [String: Set<String>] = [:]

    private var namesWatch: AnyCancellable?
    private var marksWatch: AnyCancellable?
    private var pinsWatch: AnyCancellable?
    private var hiddenWatch: AnyCancellable?

    /// A room's canonical alias, for its readable link ("Link teilen").
    func canonicalAlias(of roomID: String) -> String? {
        (try? client.getRoom(roomId: roomID))?.canonicalAlias()
    }

    init(client: Client, ownUserID: String) {
        self.client = client
        self.ownUserID = ownUserID
        ChatThreadPins.shared.attach(client)
        ChatThreadHidden.shared.attach(client)
        // A hidden thread no longer counts as unread in the Threads row.
        hiddenWatch = ChatThreadHidden.shared.$list.removeDuplicates().dropFirst()
            .sink { [weak self] _ in Task { @MainActor in self?.rebuild() } }
        // A pin moves its thread to the top, and keeps it in the list (ChatThreadPins).
        pinsWatch = ChatThreadPins.shared.$list.removeDuplicates().map { _ in () }
            .merge(with: ChatThreadPins.shared.$pinnableRooms.removeDuplicates().map { _ in () })
            .dropFirst(2)
            .sink { [weak self] _ in Task { @MainActor in self?.rebuild() } }
        // A thread named later joins the list.
        namesWatch = ChatKitThreadNames.shared.$names.dropFirst().removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.rebuild() } }
        // A thread marked "ungelesen" here or on the web counts in the Threads row.
        marksWatch = ChatThreadMarks.shared.$marked.dropFirst().removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.rebuild() } }
    }

    deinit {
        for entry in services.values { entry.handle.cancel() }
    }

    /// Loads the threads of every joined room and keeps them live. Safe to call again.
    /// "Gelesen" from a swipe or Für dich: a threaded read receipt on the newest reply, so the web
    /// and the other devices see it read too, and read here at once (noteReceipt).
    func markRead(_ entry: ChatThreadEntry) async {
        let activity = ChatThreadActivity.shared
        let before = ChatThreadSeen.readUpTo(key: entry.id, receipt: activity.receipt(key: entry.id))
        activity.opened(roomID: entry.roomID, rootEventID: entry.rootEventID)
        activity.noteReceipt(roomID: entry.roomID, rootEventID: entry.rootEventID, upTo: entry.lastActivity)
        objectWillChange.send()
        // Through the SDK, which renews an expired token; the hand-built request before sent the
        // token as it was and ignored the answer, so "Gelesen" could fail without a word (ios#379).
        let eventID = entry.latestEventID ?? entry.rootEventID
        do {
            guard let room = try client.getRoom(roomId: entry.roomID) else { throw ThreadReceiptFailed() }
            try await room.sendSingleReceipt(receiptType: .read, thread: .thread(threadRootEventId: entry.rootEventID),
                                             eventId: eventID)
        } catch {
            activity.undoReceipt(roomID: entry.roomID, rootEventID: entry.rootEventID, to: before)
            objectWillChange.send()
            ChatKitReads.failed?("Das ließ sich gerade nicht als gelesen markieren.")
        }
    }

    private struct ThreadReceiptFailed: Error {}

    func start() async {
        Task { await ChatThreadPins.shared.load() }
        Task { await ChatThreadHidden.shared.load() }
        ChatThreadActivity.shared.ownUserID = ownUserID
        ChatThreadActivity.shared.fetchRepliers = { [weak self] room, root in
            await self?.repliers(roomID: room, rootEventID: root)
        }
        ChatThreadActivity.shared.fetchReadMark = { [weak self] room, root in
            await self?.readMark(roomID: room, rootEventID: root)
        }
        let rooms = client.rooms().filter { $0.membership() == .joined }
        for room in rooms {
            let roomID = room.id()
            roomInfo[roomID] = (room.displayName() ?? roomID, await room.isDirect())
            if services[roomID] == nil {
                let service = room.threadListService()
                let handle = service.subscribeToItemsUpdates(listener: ThreadItemsListener { [weak self] in
                    Task { @MainActor in self?.reload(roomID: roomID) }
                })
                services[roomID] = (service, handle)
                Task { try? await service.paginate() }
            }
            Task { await self.loadParticipated(roomID: roomID) }
        }
        hasLoaded = true
        rebuild()
    }

    /// The server's list of threads you took part in for one room (MSC3856, Matrix 1.4).
    private func loadParticipated(roomID: String) async {
        guard let session = try? client.session(),
              let encoded = roomID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "!:"))),
              let url = URL(string: "\(client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/")))/_matrix/client/v1/rooms/\(encoded)/threads?include=participated&limit=100") else {
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        let body: ThreadsResponse
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                MXLog.error("Threads list: \(url.path) answered \((response as? HTTPURLResponse)?.statusCode ?? 0)")
                return
            }
            body = try JSONDecoder().decode(ThreadsResponse.self, from: data)
        } catch {
            MXLog.error("Threads list: \(url.absoluteString) failed: \(error)")
            return
        }
        participated[roomID] = Set(body.chunk.map(\.event_id))
        rebuild()
    }

    private func reload(roomID: String) {
        itemsByRoom[roomID] = services[roomID]?.service.items() ?? []
        rebuild()
    }

    private func rebuild() {
        var result: [ChatThreadEntry] = []
        var activity: [String: ChatThreadActivity.Thread] = [:]
        // Each thread once: the SDK's list can hold a root twice for a moment, and two rows with
        // one ID in the list's lazy stack can bring SwiftUI down.
        var listed = Set<String>()
        for (roomID, items) in itemsByRoom {
            let info = roomInfo[roomID] ?? (roomID, false)
            // No direct messages in this app (Thorsten, 2026-11-16): their threads stay out.
            if info.isDirect { continue }
            let mine = participated[roomID] ?? []
            for item in items {
                let root = item.rootEvent
                activity[ChatThreadActivity.key(roomID, root.eventId)] = .init(
                    replies: Int(item.numReplies),
                    lastReply: item.latestEvent.map { Self.date($0.timestamp) },
                    latestIsOwn: item.latestEvent?.isOwn ?? false,
                    repliers: item.latestEvent.map { [Self.sender($0)] } ?? [])
                // Yours if you started it, wrote the latest reply, or the server says you wrote in it;
                // a named thread belongs in the list either way (Thorsten, 2026-12-04), and so
                // does a pinned one (asked for on 2026-12-05).
                let isMine = root.isOwn || item.latestEvent?.isOwn == true || mine.contains(root.eventId)
                guard isMine || ChatKitThreadNames.shared.name(roomID: roomID, rootEventID: root.eventId) != nil
                    || ChatThreadPins.shared.isPinned(roomID: roomID, rootEventID: root.eventId) else { continue }
                guard listed.insert(ChatThreadActivity.key(roomID, root.eventId)).inserted else { continue }
                let latest = item.latestEvent
                let title = articleTitles[root.eventId].flatMap { $0.isEmpty ? nil : $0 }
                result.append(ChatThreadEntry(roomID: roomID,
                                              roomName: info.name,
                                              isDirect: info.isDirect,
                                              rootEventID: root.eventId,
                                              rootSender: person(root, roomID: roomID),
                                              root: title.map { ChatPreviewText(text: $0, mentions: []) } ?? preview(root.content, roomID: roomID),
                                              replies: Int(item.numReplies),
                                              latestSender: latest.map { person($0, roomID: roomID) },
                                              latest: latest.map { preview($0.content, roomID: roomID) },
                                              latestIsOwn: latest?.isOwn ?? root.isOwn,
                                              lastActivity: Self.date(latest?.timestamp ?? root.timestamp),
                                              isMine: isMine,
                                              latestEventID: latest?.eventId))
            }
        }
        // Pinned threads first, the newest pin on top; then the rest by their newest message.
        let pins = ChatThreadPins.shared
        entries = result.sorted { a, b in
            let pa = pins.rank(roomID: a.roomID, rootEventID: a.rootEventID)
            let pb = pins.rank(roomID: b.roomID, rootEventID: b.rootEventID)
            switch (pa, pb) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return a.lastActivity > b.lastActivity
            }
        }
        for entry in entries where articleTitles[entry.rootEventID] == nil { lookUpArticle(roomID: entry.roomID, rootEventID: entry.rootEventID) }
        let hidden = ChatThreadHidden.shared
        let unread = entries.filter {
            ChatThreadSeen.showsUnread($0) && !hidden.isHidden(roomID: $0.roomID, rootEventID: $0.rootEventID)
        }
        ChatThreadActivity.shared.update(activity, unreadInvolved: unread.count,
                                         involved: Dictionary(unread.map { ($0.id, $0.lastActivity) }, uniquingKeysWith: { a, _ in a }))
        ChatThreadActivity.shared.checkReadMarks(unread)
    }

    /// The newest distinct repliers of a thread, at most three, from the server's thread relations.
    func repliers(roomID: String, rootEventID: String) async -> ChatThreadActivity.Fetched? {
        guard let session = try? client.session(),
              let room = roomID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "!:"))),
              let root = rootEventID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "$:"))),
              let url = URL(string: "\(client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/")))/_matrix/client/v1/rooms/\(room)/relations/\(root)/m.thread?limit=100&dir=b") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let body = try? JSONDecoder().decode(RelationsResponse.self, from: data) else { return nil }
        // The count is the server's own (the root's bundled thread relation); the page above holds
        // at most 100 replies and only serves the repliers.
        var count = body.chunk.count
        if let rootURL = URL(string: "\(client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/")))/_matrix/client/v3/rooms/\(room)/event/\(root)") {
            var rootRequest = URLRequest(url: rootURL)
            rootRequest.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
            if let (data, _) = try? await URLSession.shared.data(for: rootRequest),
               let event = try? JSONDecoder().decode(RootEvent.self, from: data) {
                if let bundled = event.unsigned?.relations?.thread?.count { count = bundled }
                if let time = event.origin_server_ts { eventTimes[rootEventID] = Self.date(time) }
            }
        }
        var log: [ChatThreadCount.Reply] = []
        for event in body.chunk {
            guard let time = event.origin_server_ts else { continue }
            if let id = event.event_id { eventTimes[id] = Self.date(time) }
            log.append(.init(senderID: event.sender, date: Self.date(time), eventID: event.event_id))
        }
        let readUpTo = await readMark(roomID: roomID, rootEventID: rootEventID)
        var seen: [String] = []
        for event in body.chunk where !seen.contains(event.sender) {
            seen.append(event.sender)
            if seen.count == 3 { break }
        }
        var senders: [TimelineItemSender] = []
        for userID in seen {
            let profile = try? await client.getProfile(userId: userID)
            senders.append(TimelineItemSender(id: userID, displayName: profile?.displayName, avatarURL: profile?.avatarUrl.flatMap(URL.init(string:))))
        }
        return .init(senders: senders, count: count, log: log, readUpTo: readUpTo)
    }

    /// Server times of events, by ID: the thread replies fetched, the roots, receipted events.
    private var eventTimes: [String: Date] = [:]

    /// The newest message this account has read in a thread, from its read receipts (public or
    /// private, any device, as Mentions does): the thread's own receipt or the unthreaded one,
    /// which covers everything up to its event's time. Stock Matrix (MSC3771, Matrix 1.4).
    func readMark(roomID: String, rootEventID: String) async -> Date? {
        guard let room = try? client.getRoom(roomId: roomID) else { return nil }
        var best: Date?
        for thread in [ReceiptThread.thread(threadRootEventId: rootEventID), .unthreaded] {
            for type in [ReceiptType.read, .readPrivate] {
                guard let receipt = try? await room.loadUserReceipt(receiptType: type, thread: thread, userId: ownUserID),
                      let time = await eventTime(roomID: roomID, eventID: receipt.eventId) else { continue }
                best = max(best ?? time, time)
            }
        }
        return best
    }

    private func eventTime(roomID: String, eventID: String) async -> Date? {
        if let known = eventTimes[eventID] { return known }
        guard let session = try? client.session(),
              let room = roomID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "!:"))),
              let event = eventID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "$:"))),
              let url = URL(string: "\(client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/")))/_matrix/client/v3/rooms/\(room)/event/\(event)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let time = (try? JSONDecoder().decode(RootEvent.self, from: data))?.origin_server_ts else { return nil }
        let date = Self.date(time)
        eventTimes[eventID] = date
        return date
    }

    private struct RootEvent: Decodable {
        struct Unsigned: Decodable {
            struct Relations: Decodable {
                struct Thread: Decodable { let count: Int }
                let thread: Thread?
                enum CodingKeys: String, CodingKey { case thread = "m.thread" }
            }
            let relations: Relations?
            enum CodingKeys: String, CodingKey { case relations = "m.relations" }
        }
        let unsigned: Unsigned?
        let origin_server_ts: UInt64? // swiftlint:disable:this identifier_name
    }

    private struct RelationsResponse: Decodable {
        struct Event: Decodable {
            let sender: String
            let event_id: String? // swiftlint:disable:this identifier_name
            let origin_server_ts: UInt64? // swiftlint:disable:this identifier_name
        }
        let chunk: [Event]
    }

    // MARK: Helpers

    /// The sender with a name: the SDK's profile when it has one, else what was looked up.
    private func person(_ event: ThreadListItemEvent, roomID: String) -> TimelineItemSender {
        let sender = Self.sender(event)
        if sender.displayName != nil { return sender }
        if let known = people[event.sender] { return known }
        lookUpPerson(event.sender, roomID: roomID)
        return sender
    }

    private func lookUpPerson(_ userID: String, roomID: String) {
        guard looking.insert("person:" + userID).inserted else { return }
        Task { [weak self] in
            guard let self else { return }
            var name: String?
            var avatar: String?
            if let room = try? client.getRoom(roomId: roomID), let member = try? await room.member(userId: userID) {
                name = member.displayName
                avatar = member.avatarUrl
            }
            if name == nil, let profile = try? await client.getProfile(userId: userID) {
                name = profile.displayName
                avatar = avatar ?? profile.avatarUrl
            }
            guard let name, !name.isEmpty else { return }
            people[userID] = TimelineItemSender(id: userID, displayName: name, avatarURL: avatar.flatMap(URL.init(string:)))
            rebuild()
        }
    }

    private func lookUpArticle(roomID: String, rootEventID: String) {
        guard looking.insert("article:" + rootEventID).inserted, let session = try? client.session(),
              let room = roomID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))),
              let root = rootEventID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))),
              let url = URL(string: "\(client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/")))/_matrix/client/v3/rooms/\(room)/event/\(root)") else { return }
        Task { [weak self] in
            var request = URLRequest(url: url)
            request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                self?.looking.remove("article:" + rootEventID) // try again on the next rebuild
                return
            }
            let content = json["content"] as? [String: Any]
            let title = (content?["de.iphoneblog.article"] as? [String: Any])?["title"] as? String ?? ""
            self?.articleTitles[rootEventID] = title
            if !title.isEmpty { self?.rebuild() }
        }
    }

    private static func sender(_ event: ThreadListItemEvent) -> TimelineItemSender {
        TimelineItemSender(senderID: event.sender, senderProfile: event.senderProfile)
    }

    /// The message as the list shows it: formatted_body first, mentions as "@Name" (a client may
    /// write the bare Matrix ID in `body`; phlp, 2026-11-30), names looked up like senders'.
    private func preview(_ content: TimelineItemContent?, roomID: String) -> ChatPreviewText {
        guard case let .msgLike(content)? = content else { return ChatPreviewText(text: "", mentions: []) }
        switch content.kind {
        case .message(let message):
            var html: String?
            switch message.msgType {
            case .text(let text): html = text.formatted?.body
            case .notice(let notice): html = notice.formatted?.body
            case .emote(let emote): html = emote.formatted?.body
            default: break
            }
            return ChatPreviewText.make(body: message.body, html: html, ownUserID: ownUserID) { userID in
                if let name = people[userID]?.displayName { return name }
                lookUpPerson(userID, roomID: roomID)
                return nil
            }
        case .sticker(let body, _, _): return ChatPreviewText(text: body, mentions: [])
        case .poll(let question, _, _, _, _, _, _): return ChatPreviewText(text: question, mentions: [])
        default: return ChatPreviewText(text: "", mentions: [])
        }
    }

    private static func date(_ timestamp: Timestamp) -> Date {
        Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000)
    }

    private struct ThreadsResponse: Decodable {
        struct Event: Decodable { let event_id: String } // swiftlint:disable:this identifier_name
        let chunk: [Event]
    }
}

private final class ThreadItemsListener: ThreadListEntriesListener, @unchecked Sendable {
    let onChange: () -> Void
    init(_ onChange: @escaping () -> Void) { self.onChange = onChange }
    func onUpdate(diff: [ThreadListUpdate]) { onChange() }
}

// MARK: - Where the receipts stand

/// Where this account's read receipts stand in each thread, any device (hub#54: "If the user has
/// seen it, it's seen"): the receipts the SDK knows, and the ones this device just sent, which the
/// sync brings back a moment later. Kept on disk only as a cache of those receipts, so a thread
/// read anywhere shows read right after a launch; never "opened here", which the web cannot see.
/// Before, the app stored when a thread was opened ("chatkit.threadSeen"), so a thread opened but
/// not read to its end showed read on the phone and unread on the web.
public enum ChatThreadSeen {
    private static let prefix = "chatkit.threadReceipt"
    /// The most threads kept on disk per account; the oldest receipts go first.
    static let limit = 2000

    /// One cache per account (ios#378): a second account on the same device saw the first one's
    /// threads as read, since the cache was one for the device and outlived sign-out.
    static var key: String { "\(prefix).\(ChatThreadActivity.shared.ownUserID)" }

    /// Sign-out: every account's cache goes, the old one for the whole device too, and the
    /// receipts held in memory.
    public static func forgetAll() {
        for stored in UserDefaults.standard.dictionaryRepresentation().keys where stored.hasPrefix(prefix) {
            UserDefaults.standard.removeObject(forKey: stored)
        }
        ChatThreadActivity.shared.reset()
    }

    /// The newest `limit` receipts of `all`, so the cache cannot grow without end.
    static func pruned(_ all: [String: Double], limit: Int = limit) -> [String: Double] {
        guard all.count > limit else { return all }
        return Dictionary(uniqueKeysWithValues: all.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) })
    }

    /// The newer of the two, cached for the thread `roomID|rootEventID`. A receipt never moves
    /// back on the server, so an older answer (a lookup that started before this device's own
    /// receipt) must not move it back here.
    static func merge(key entryKey: String, _ known: Date?, _ new: Date?) -> Date? {
        let best = [known, new, cached(key: entryKey)].compactMap { $0 }.max()
        if let best, best != cached(key: entryKey) {
            var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
            all[entryKey] = best.timeIntervalSince1970
            UserDefaults.standard.set(pruned(all), forKey: key)
        }
        return best
    }

    /// Puts the cached receipt of `roomID|rootEventID` back to `date` (nil: none), even when that is
    /// older: only for a receipt this device sent that the server never got.
    static func replace(key entryKey: String, _ date: Date?) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        all[entryKey] = date?.timeIntervalSince1970
        UserDefaults.standard.set(all, forKey: key)
    }

    /// The cached receipt of the thread `roomID|rootEventID`.
    static func cached(key entryKey: String) -> Date? {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        return all[entryKey].map { Date(timeIntervalSince1970: $0) }
    }

    /// The left swipe offers "Gelesen" only where the row shows the thread unread (the row's
    /// isUnread): your thread, with a newest reply that is not your own; else "Ausblenden".
    /// Asked of a thread never opened here, the raw seen check says unread, so a read-looking row
    /// offered "Gelesen" once its newest reply had loaded, and the first left swipe did not hide
    /// it (ChatThreadSeenTests).
    static func offersMarkRead(_ entry: ChatThreadEntry) -> Bool {
        isMarked(entry) || (entry.latestEventID != nil && entry.isMine && isUnread(entry))
    }

    /// The row shows the thread unread: yours with a newer reply from someone else, or any
    /// thread marked "ungelesen" (ChatThreadMarks), here or on the web.
    static func showsUnread(_ entry: ChatThreadEntry) -> Bool {
        isMarked(entry) || (entry.isMine && isUnread(entry))
    }

    private static func isMarked(_ entry: ChatThreadEntry) -> Bool {
        ChatThreadMarks.shared.isMarked(roomID: entry.roomID, rootEventID: entry.rootEventID)
    }

    /// One rule for the tile badge, "Für dich", the Threads row's count and the row itself
    /// (#275, hub#54): read up to this account's read receipt, any device.
    static func isUnread(_ entry: ChatThreadEntry) -> Bool {
        isUnread(entry, receipt: ChatThreadActivity.shared.receipt(key: entry.id))
    }

    static func isUnread(_ entry: ChatThreadEntry, receipt: Date?) -> Bool {
        guard !entry.latestIsOwn, entry.replies > 0 else { return false }
        return isUnread(key: entry.id, lastActivity: entry.lastActivity, receipt: receipt)
    }

    /// Read up to here: the receipt, or the cached one when the lookup has not answered yet.
    static func readUpTo(key entryKey: String, receipt: Date?) -> Date? {
        [cached(key: entryKey), receipt].compactMap { $0 }.max()
    }

    static func isUnread(key entryKey: String, lastActivity: Date, receipt: Date? = nil) -> Bool {
        guard let read = readUpTo(key: entryKey, receipt: receipt) else { return true }
        return lastActivity.timeIntervalSince1970 > read.timeIntervalSince1970
    }
}

// MARK: - View

/// The Threads list's three sections (Thorsten, 2026-12-06): "Angeheftet" on top (the pins, newest
/// pin first, 5 at a time), "Neueste" (the rest by newest message, 25 at a time), "Ausgeblendet"
/// at the end (hidden threads, folded by default, 25 at a time). A hidden thread is only there,
/// even when the web still has it pinned. Tested in AppTests (ChatThreadSectionsTests).
nonisolated enum ChatThreadSections {
    enum Kind: String, CaseIterable { case pinned, recent, hidden }

    static func pageSize(_ kind: Kind) -> Int { kind == .pinned ? 5 : 25 }

    /// Only Angeheftet and Ausgeblendet fold. Folding "Neueste" left an empty screen (phlp,
    /// 2026-12-07: "Dann kann man das auch gleich sein lassen"), so it is always open.
    static func isFoldable(_ kind: Kind) -> Bool { kind != .recent }

    static func split<T>(_ items: [T], pinRank: (T) -> Int?, isHidden: (T) -> Bool,
                         lastActivity: (T) -> Date) -> [Kind: [T]] {
        var pinned: [(Int, T)] = []
        var recent: [T] = []
        var hidden: [T] = []
        for item in items {
            if isHidden(item) { hidden.append(item) }
            else if let rank = pinRank(item) { pinned.append((rank, item)) }
            else { recent.append(item) }
        }
        return [.pinned: pinned.sorted { $0.0 < $1.0 }.map(\.1),
                .recent: recent.sorted { lastActivity($0) > lastActivity($1) },
                .hidden: hidden.sorted { lastActivity($0) > lastActivity($1) }]
    }
}

/// A thread's long press menu in the Threads list: pin or unpin (#one's rooms), "Gelesen" while
/// unread, hide or show again. Tested in AppTests (ChatThreadMenuTests).
///
/// **The row's identity carries the menu's state** (`identity`). SwiftUI kept showing the menu of
/// an earlier state of the row: a thread pinned, then hidden, offered "Anpinnen" and
/// "Ausblenden" under "Ausgeblendet", its value already "ausgeblendet" (v1.0.0-rc3 and locally,
/// ThreadsUITests.testASwipePinsAThreadOnTop), so "Einblenden" was not there to tap. A new
/// identity for every state the menu shows builds the menu anew.
nonisolated enum ChatThreadMenu {
    enum Item: String, Equatable { case pin, unpin, markRead, markUnread, hide, unhide }

    /// `canMarkUnread`: the thread shows read, and the app can flag it (ChatThreadMarks).
    static func items(canPin: Bool, isPinned: Bool, canMarkRead: Bool, canMarkUnread: Bool = false,
                      isHidden: Bool) -> [Item] {
        var items: [Item] = []
        if canPin { items.append(isPinned ? .unpin : .pin) }
        if canMarkRead { items.append(.markRead) } else if canMarkUnread { items.append(.markUnread) }
        items.append(isHidden ? .unhide : .hide)
        return items
    }

    static func identity(_ id: String, items: [Item]) -> String {
        ([id] + items.map(\.rawValue)).joined(separator: "|")
    }
}

struct ChatThreadsListView: View {
    @Environment(\.chatSelectedThread) private var selectedThread
    @StateObject var model: ChatThreadsListModel
    @ObservedObject private var pins = ChatThreadPins.shared
    @ObservedObject private var hidden = ChatThreadHidden.shared
    @ObservedObject private var marks = ChatThreadMarks.shared
    @ObservedObject private var threadNames = ChatKitThreadNames.shared
    @ObservedObject private var follows = ChatThreadFollows.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Threads the reader may name (asked as their rows appear), the one being named, its draft.
    @State private var renamable: Set<String> = []
    @State private var renaming: ChatThreadEntry?
    @State private var draft = ""
    let mediaProvider: MediaProviderProtocol?
    let open: (ChatThreadEntry) -> Void
    /// Cards or two-line rows, switched in place and kept (Thorsten, 2026-12-06, design A2).
    @AppStorage("threads.compact") private var compact = false
    /// "Alle" or "Meine": every listed thread, or those you wrote in.
    @State private var mineOnly = false
    /// Each section open or folded, kept on this device.
    @AppStorage("threads.section.pinned.open") private var pinnedOpen = true
    @AppStorage("threads.section.hidden.open") private var hiddenOpen = false
    /// How many of each section show; "Mehr anzeigen" adds a page.
    @State private var limits: [ChatThreadSections.Kind: Int] = [:]
    /// The row whose swipe action stands revealed, if any (ThreadRowSwipe).
    @State private var openSwipe: ThreadSwipeOpen?

    private var style: ChatKitStyle { ChatKitStyle.current }
    private var shown: [ChatThreadEntry] { mineOnly ? model.entries.filter(\.isMine) : model.entries }

    private func isPinnedEntry(_ entry: ChatThreadEntry) -> Bool { pins.isPinned(roomID: entry.roomID, rootEventID: entry.rootEventID) }
    private func isHiddenEntry(_ entry: ChatThreadEntry) -> Bool { hidden.isHidden(roomID: entry.roomID, rootEventID: entry.rootEventID) }
    private func isFollowedEntry(_ entry: ChatThreadEntry) -> Bool { follows.isFollowed(roomID: entry.roomID, rootEventID: entry.rootEventID) }
    private func pinTitle(_ entry: ChatThreadEntry) -> String { isPinnedEntry(entry) ? ChatKitStrings.unpin : ChatKitStrings.pin }
    private func pinSymbol(_ entry: ChatThreadEntry) -> String { isPinnedEntry(entry) ? "pin.slash.fill" : "pin.fill" }
    private func hideTitle(_ entry: ChatThreadEntry) -> String { isHiddenEntry(entry) ? ChatKitStrings.unhide : ChatKitStrings.hide }
    private func hideSymbol(_ entry: ChatThreadEntry) -> String { isHiddenEntry(entry) ? "eye" : "eye.slash" }
    private func canMarkRead(_ entry: ChatThreadEntry) -> Bool { ChatThreadSeen.offersMarkRead(entry) }
    private func canMarkUnread(_ entry: ChatThreadEntry) -> Bool { marks.set != nil && !ChatThreadSeen.showsUnread(entry) }

    /// Pin or unpin; pinning a hidden thread shows it again.
    private func togglePin(_ entry: ChatThreadEntry) async {
        let wasHidden = isHiddenEntry(entry)
        await pins.toggle(roomID: entry.roomID, rootEventID: entry.rootEventID)
        if wasHidden, isPinnedEntry(entry) { await hidden.set(false, roomID: entry.roomID, rootEventID: entry.rootEventID) }
    }

    /// Hide or show again; hiding a pinned thread unpins it.
    private func toggleHidden(_ entry: ChatThreadEntry) async {
        let hide = !isHiddenEntry(entry)
        await hidden.set(hide, roomID: entry.roomID, rootEventID: entry.rootEventID)
        if hide, isHiddenEntry(entry), isPinnedEntry(entry) { await pins.toggle(roomID: entry.roomID, rootEventID: entry.rootEventID) }
    }

    private func swipeLabel(_ title: String, symbol: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(.white)
        .frame(width: 96)
        .accessibilityHidden(true)
    }

    var body: some View {
        let sections = ChatThreadSections.split(shown,
                                                pinRank: { pins.rank(roomID: $0.roomID, rootEventID: $0.rootEventID) },
                                                isHidden: isHiddenEntry,
                                                lastActivity: \.lastActivity)
        ScrollView {
            Picker("Threads", selection: $mineOnly) {
                Text("Alle").tag(false)
                Text("Meine").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, style.metrics.page)
            .padding(.top, 4)
            .padding(.bottom, 10)
            .accessibilityIdentifier("threads.filter")
            LazyVStack(alignment: .leading, spacing: compact ? 8 : 10) {
                section(.pinned, title: ChatKitStrings.sectionPinned, items: sections[.pinned] ?? [], open: $pinnedOpen,
                        first: true)
                // "Neueste" keeps its header even when it is the only section (Kyrios, 2026-12-07:
                // "Ja, das brauchen wir"; build 678 had dropped it).
                // No section break above it when nothing is pinned (Thorsten, 2026-12-10: "too
                // much room").
                section(.recent, title: ChatKitStrings.sectionRecent, items: sections[.recent] ?? [], open: .constant(true),
                        first: (sections[.pinned] ?? []).isEmpty)
                section(.hidden, title: ChatKitStrings.sectionHidden, items: sections[.hidden] ?? [], open: $hiddenOpen)
            }
            .padding(.horizontal, style.metrics.page - 4)
            .padding(.bottom, 16)
        }
        .background(style.colors.background)
        .toolbar {
            // A plain toolbar button: the toolbar draws the glass; a segmented picker drew a second
            // capsule inside it (Thorsten, 2026-12-06: "irgendwie doppelt"). It shows the view a
            // tap switches to.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    compact.toggle()
                } label: {
                    Image(systemName: compact ? "rectangle.grid.1x2" : "list.bullet")
                }
                .accessibilityLabel(compact ? "Ausführlich anzeigen" : "Kompakt anzeigen")
                .accessibilityIdentifier("threads.density")
            }
        }
        .overlay {
            if !model.hasLoaded {
                ProgressView()
            } else if model.entries.isEmpty {
                ContentUnavailableView(ChatKitStrings.noThreadsTitle, systemImage: "bubble.left.and.text.bubble.right",
                                       description: Text(ChatKitStrings.noThreadsText))
            }
        }
        .alert(renaming.flatMap { threadNames.name(roomID: $0.roomID, rootEventID: $0.rootEventID) } == nil
               ? "Thread benennen" : "Namen ändern",
               isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $draft)
            Button("Abbrechen", role: .cancel) { renaming = nil }
            Button("Sichern") {
                let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                if let entry = renaming, !name.isEmpty {
                    Task { try? await threadNames.rename?(entry.roomID, entry.rootEventID, name) }
                }
                renaming = nil
            }
        }
        .task { await model.start() }
        // The web or another device may have pinned or hidden something since.
        .onAppear {
            Task { await pins.load() }
            Task { await hidden.load() }
            marks.refresh?()
        }
    }

    /// One section: a header with its count (that folds it, where the section folds), its threads
    /// a page at a time, and "Mehr anzeigen" while there are more. An empty section shows nothing.
    @ViewBuilder
    private func section(_ kind: ChatThreadSections.Kind, title: String, items: [ChatThreadEntry], open: Binding<Bool>,
                         first: Bool = false) -> some View {
        if !items.isEmpty {
            let limit = limits[kind] ?? ChatThreadSections.pageSize(kind)
            if ChatThreadSections.isFoldable(kind) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { open.wrappedValue.toggle() }
                } label: {
                    // The whole row is the target, 56 pt high, the label centred (Thorsten, 2026-12-06:
                    // "einfach höher, sodass man es leichter tappen kann").
                    HStack(spacing: 6) {
                        sectionTitle(title, count: items.count)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(style.colors.ink2)
                            .rotationEffect(.degrees(open.wrappedValue ? 90 : 0))
                            .frame(width: 44, height: 56)
                    }
                    .padding(.leading, 4)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // A section break above every section but the first.
                .padding(.top, first ? 0 : 10)
                .accessibilityElement(children: .combine)
                .accessibilityValue(open.wrappedValue ? "geöffnet" : "zugeklappt")
                .accessibilityIdentifier("threads.section.\(kind.rawValue)")
            } else {
                // Same height and break as a folding header, without the chevron and the tap.
                HStack(spacing: 6) { sectionTitle(title, count: items.count) }
                    .padding(.leading, 4)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .padding(.top, first ? 0 : 10)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("threads.section.\(kind.rawValue)")
            }
            if open.wrappedValue {
                ForEach(items.prefix(limit)) { entry in row(entry) }
                if items.count > limit {
                    Button {
                        limits[kind] = limit + ChatThreadSections.pageSize(kind)
                    } label: {
                        Text(ChatKitStrings.showMore)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(style.colors.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("threads.more.\(kind.rawValue)")
                }
            }
        }
    }

    @ViewBuilder
    private func sectionTitle(_ title: String, count: Int) -> some View {
        Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(style.colors.ink2)
        Text("\(count)").font(.system(size: 14, weight: .semibold)).foregroundStyle(style.colors.ink3)
        Spacer()
    }

    private func row(_ entry: ChatThreadEntry) -> some View {
        Button {
            // Through the activity, so the card's "N neu" clears at once.
            ChatThreadActivity.shared.opened(roomID: entry.roomID, rootEventID: entry.rootEventID)
            open(entry)
        } label: {
            ChatThreadRow(entry: entry, isUnread: ChatThreadSeen.showsUnread(entry), compact: compact,
                          mediaProvider: mediaProvider)
                // The thread open beside the list (iPad): a teal ground and rim, as the Foyer marks
                // its open room (Thorsten, 2026-12-10).
                .overlay {
                    if selectedThread == entry.rootEventID {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(ChatKitStyle.current.colors.accent.opacity(0.14))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(ChatKitStyle.current.colors.accent, lineWidth: 2))
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityAddTraits(selectedThread == entry.rootEventID ? .isSelected : [])
        }
        .buttonStyle(.plain)
        // Right: pin or unpin (#one's rooms). Left: "Gelesen" while the thread is unread, else hide
        // or show again (Thorsten, 2026-12-06). A short swipe reveals the button, a tap on it acts;
        // only a swipe past half the row acts at once. A long press has all three; VoiceOver has
        // them as actions.
        .threadSwipe(id: entry.id, open: $openSwipe,
                     allowsRight: { pins.canPin(roomID: entry.roomID) },
                     bands: (leading: style.colors.accent, trailing: style.colors.ink2)) {
            swipeLabel(pinTitle(entry), symbol: pinSymbol(entry))
        } trailing: {
            canMarkRead(entry) ? swipeLabel(ChatKitStrings.markReadShort, symbol: "checkmark.circle")
                               : swipeLabel(hideTitle(entry), symbol: hideSymbol(entry))
        } swipedRight: {
            Task { await togglePin(entry) }
        } swipedLeft: {
            if canMarkRead(entry) { Task { await model.markRead(entry) } }
            else { Task { await toggleHidden(entry) } }
        }
        .contextMenu {
            ForEach(menuItems(entry), id: \.self) { item in
                switch item {
                case .pin, .unpin:
                    Button { Task { await togglePin(entry) } } label: {
                        Label(pinTitle(entry), systemImage: pinSymbol(entry))
                    }
                case .markRead:
                    Button { Task { await model.markRead(entry) } } label: {
                        Label(ChatKitStrings.markRead, systemImage: "checkmark.circle")
                    }
                case .markUnread:
                    Button { marks.mark(roomID: entry.roomID, rootEventID: entry.rootEventID) } label: {
                        Label(ChatKitStrings.markUnread, systemImage: "circlebadge.fill")
                    }
                case .hide, .unhide:
                    Button { Task { await toggleHidden(entry) } } label: {
                        Label(hideTitle(entry), systemImage: hideSymbol(entry))
                    }
                }
            }
            // Every reply a notification, or only mentions (ios#418): an account push rule.
            if let set = follows.set {
                Section {
                    Toggle(isOn: Binding(get: { isFollowedEntry(entry) },
                                         set: { set(entry.roomID, entry.rootEventID, $0) })) {
                        Label("Mitteilungen für diesen Thread", systemImage: "bell")
                    }
                }
            }
            // iPad: naming lives here, as its thread card has no header (ThreadHeader on iPhone).
            if sizeClass == .regular, renamable.contains(entry.id) {
                let current = threadNames.name(roomID: entry.roomID, rootEventID: entry.rootEventID)
                Section {
                    Button {
                        draft = current ?? ""
                        renaming = entry
                    } label: {
                        Label(current == nil ? "Thread benennen" : "Namen ändern", systemImage: "pencil")
                    }
                    if current != nil {
                        Button(role: .destructive) { Task { try? await threadNames.rename?(entry.roomID, entry.rootEventID, "") } } label: {
                            Label("Namen entfernen", systemImage: "xmark")
                        }
                    }
                }
            }
            // The thread's link (its start post), as a message's menu has it (iOS #238).
            if let link = link(entry) {
                Section {
                    Button { UIPasteboard.general.url = link } label: {
                        Label("Link kopieren", systemImage: "link")
                    }
                    Button { ChatLinkShare.present(link) } label: {
                        Label("Link teilen", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .task(id: entry.id) {
            guard sizeClass == .regular, let mayRename = threadNames.mayRename else { return }
            if await mayRename(entry.roomID, entry.rootEventID) { renamable.insert(entry.id) }
        }
        .accessibilityAction(named: Text(pinTitle(entry))) {
            Task { await togglePin(entry) }
        }
        .accessibilityAction(named: Text(ChatKitStrings.markRead)) {
            Task { await model.markRead(entry) }
        }
        .accessibilityAction(named: Text(ChatKitStrings.markUnread)) {
            marks.mark(roomID: entry.roomID, rootEventID: entry.rootEventID)
        }
        .accessibilityAction(named: Text(hideTitle(entry))) {
            Task { await toggleHidden(entry) }
        }
        .accessibilityAction(named: Text("Link teilen")) {
            if let link = link(entry) { ChatLinkShare.present(link) }
        }
        // A new row for every state its menu shows (ChatThreadMenu), the notification switch's too.
        .id(ChatThreadMenu.identity(entry.id, items: menuItems(entry)) + (isFollowedEntry(entry) ? "|follow" : ""))
    }

    private func link(_ entry: ChatThreadEntry) -> URL? {
        ChatLinkShare.url(roomID: entry.roomID, alias: model.canonicalAlias(of: entry.roomID), eventID: entry.rootEventID)
    }

    private func menuItems(_ entry: ChatThreadEntry) -> [ChatThreadMenu.Item] {
        ChatThreadMenu.items(canPin: pins.canPin(roomID: entry.roomID), isPinned: isPinnedEntry(entry),
                             canMarkRead: canMarkRead(entry), canMarkUnread: canMarkUnread(entry),
                             isHidden: isHiddenEntry(entry))
    }
}

/// "Threads" at the top of #one-Chat (Slack's place for it): a tap opens the list of threads
/// you started, wrote in or were mentioned in; the badge counts those with unread replies.
struct ChatThreadsEntryRow: View {
    @ObservedObject var model: ChatThreadsListModel
    @ObservedObject private var activity = ChatThreadActivity.shared
    let open: () -> Void

    private var style: ChatKitStyle { ChatKitStyle.current }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .foregroundStyle(style.colors.accent)
                Text(ChatKitStrings.threadsTitle)
                    .font(style.fonts.senderName)
                    .foregroundStyle(style.colors.ink)
                Spacer()
                if activity.unreadInvolved > 0 {
                    Text("\(activity.unreadInvolved)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(style.colors.accent, in: Capsule())
                        .accessibilityLabel("\(activity.unreadInvolved) ungelesen")
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(style.colors.ink3)
            }
            .padding(.horizontal, style.metrics.page)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(style.colors.background)
        .overlay(alignment: .bottom) { Rectangle().fill(style.colors.line).frame(height: 1) }
        .accessibilityIdentifier("threads-entry")
        .task { await model.start() }
    }
}

/// One thread in the list: the thread card (ChatThreadCard), detailed or compact. On top the
/// room and who started it (a pin for a pinned one), the name or, without one, the start post;
/// the footer with the repliers, the count and how many are new. No newest reply: name and
/// metadata are enough (Thorsten, 2026-12-06).
struct ChatThreadRow: View {
    let entry: ChatThreadEntry
    let isUnread: Bool
    var compact = false
    let mediaProvider: MediaProviderProtocol?
    @ObservedObject private var activity = ChatThreadActivity.shared
    @ObservedObject private var threadNames = ChatKitThreadNames.shared
    @ObservedObject private var pins = ChatThreadPins.shared
    @ObservedObject private var hidden = ChatThreadHidden.shared
    @ObservedObject private var marks = ChatThreadMarks.shared
    private var isPinned: Bool { pins.isPinned(roomID: entry.roomID, rootEventID: entry.rootEventID) }
    private var isHidden: Bool { hidden.isHidden(roomID: entry.roomID, rootEventID: entry.rootEventID) }

    /// The server's count once fetched; the SDK's thread list count can be off.
    private var replies: Int {
        let thread = activity.thread(roomID: entry.roomID, rootEventID: entry.rootEventID)
        return ChatThreadCount.replies(server: thread?.serverReplies, timeline: entry.replies, repliers: thread?.repliers.count ?? 0)
    }

    private var repliers: [TimelineItemSender] {
        let known = activity.thread(roomID: entry.roomID, rootEventID: entry.rootEventID)?.repliers ?? []
        return Array((known.isEmpty ? [entry.latestSender].compactMap { $0 } : known).prefix(3))
    }

    private var style: ChatKitStyle { ChatKitStyle.current }

    private var room: String { entry.isDirect ? entry.roomName : ChatKitStrings.channel(entry.roomName) }

    var body: some View {
        let name = threadNames.name(roomID: entry.roomID, rootEventID: entry.rootEventID)
        let starter = UserIDText.name(entry.rootSender.displayName, userID: entry.rootSender.id)
        let pin = isPinned ? "Angeheftet · " : ""
        ChatThreadCard(density: compact ? .compact : .detailed,
                       context: compact ? pin + room : pin + "\(room) · von \(starter)",
                       time: entry.lastActivity.formatted(.relative(presentation: .named)),
                       name: name,
                       root: AnyView(entry.root.pillText(font: .system(size: 15))
                           .textRenderer(ChatPreviewPill.Renderer(mine: style.colors.highlightSoft, others: style.colors.accentSoft))),
                       count: replies,
                       newCount: newCount ?? 0,
                       // Marked "ungelesen" (ChatThreadMarks): unread though no reply is new.
                       isUnread: (newCount.map { $0 > 0 } ?? isUnread)
                           || marks.isMarked(roomID: entry.roomID, rootEventID: entry.rootEventID)) {
            ForEach(repliers, id: \.id) { sender in
                ChatAvatar(sender: sender, size: style.metrics.summaryAvatar, mediaProvider: mediaProvider)
                    .overlay(ChatAvatar.shape(style.metrics.summaryAvatar).stroke(style.colors.surface, lineWidth: 1.5))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isUnread ? [.isButton, .updatesFrequently] : .isButton)
        .accessibilityValue(isHidden ? ChatKitStrings.hidden : isPinned ? ChatKitStrings.pinned : "")
        .accessibilityIdentifier(name == nil ? "thread.unnamed" : "thread.name")
        .onAppear { activity.loadRepliers(roomID: entry.roomID, rootEventID: entry.rootEventID, hint: entry.replies) }
        // A reply arriving while the list is open: fetch again, so "N neu" follows.
        .onChange(of: entry.replies) { _, count in
            activity.loadRepliers(roomID: entry.roomID, rootEventID: entry.rootEventID, hint: count)
        }
    }

    /// New replies since you last read it (opened here, "Gelesen", a receipt from another device,
    /// or your own reply); nil until the thread's replies are fetched, then the "neu" tag stands alone.
    private var newCount: Int? {
        activity.newReplies(roomID: entry.roomID, rootEventID: entry.rootEventID, followed: entry.isMine)
    }
}

public extension EnvironmentValues {
    /// The root event of the thread open beside the threads list, which the list marks (iPad).
    @Entry var chatSelectedThread: String?
}
