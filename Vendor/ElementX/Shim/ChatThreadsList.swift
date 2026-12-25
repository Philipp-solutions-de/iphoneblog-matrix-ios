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
    }

    /// The result of one relations fetch.
    struct Fetched {
        var senders: [TimelineItemSender]
        var count: Int
        var log: [ChatThreadCount.Reply]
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
    private var fetched: [String: Int] = [:]
    /// Counts the sign-outs: an answer still on its way at one is not the next account's.
    private var signIn = 0
    private var markChecked: [String: Date] = [:]
    /// The newest reply each thread's receipt was looked up for, for the badge (#275).
    private var markAskedFor: [String: Date] = [:]
    private var readWatch: AnyCancellable?

    init() {
        // A receipt from anywhere, this device's at once: the counts follow (ios#412).
        watchReads()
    }

    /// Follows the app's read state; again when the app sets one (`ChatKitReadState`).
    func watchReads() {
        readWatch = ChatReads.state?.changes
            .sink { [weak self] _ in
                guard let self else { return }
                recountInvolved()
                objectWillChange.send()
            }
    }

    static func key(_ roomID: String, _ rootEventID: String) -> String { "\(roomID)|\(rootEventID)" }

    /// The room and root of a `roomID|rootEventID` key.
    static func split(_ key: String) -> (roomID: String, rootEventID: String)? {
        guard let bar = key.firstIndex(of: "|") else { return nil }
        return (String(key[..<bar]), String(key[key.index(after: bar)...]))
    }

    func thread(roomID: String, rootEventID: String) -> Thread? { threads[Self.key(roomID, rootEventID)] }

    func isUnread(roomID: String, rootEventID: String) -> Bool {
        guard let thread = thread(roomID: roomID, rootEventID: rootEventID), let last = thread.lastReply,
              !thread.latestIsOwn else { return false }
        return ChatReads.isUnread(roomID: roomID, root: rootEventID, date: last)
    }

    /// Signed out: nothing of the last account's threads stays in memory (ios#378).
    func reset() {
        signIn += 1
        ownUserID = ""
        threads = [:]
        unreadInvolved = 0
        fetched = [:]
        markChecked = [:]
        markAskedFor = [:]
        involved = [:]
        lastRecheck = .distantPast
        fetchRepliers = nil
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
        }
        // The list fills room by room: what the server said about a thread it does not hold yet stays,
        // or the thread's card is back at the SDK's count and does not ask again.
        for (key, thread) in threads where merged[key] == nil {
            guard let replies = thread.serverReplies else { continue }
            merged[key] = Thread(replies: replies, lastReply: nil, latestIsOwn: false, repliers: thread.repliers,
                                 serverReplies: replies, replyLog: thread.replyLog)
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
        let asked = signIn
        Task {
            let answer = await fetchRepliers(roomID, rootEventID)
            guard asked == signIn else { return }
            guard let result = answer else {
                fetched[key] = nil // try again when the row next appears
                return
            }
            store(result, key: key)
            await ChatReads.refresh(roomID: roomID, root: rootEventID)
        }
    }

    private func store(_ result: Fetched, key: String) {
        var thread = threads[key] ?? Thread(replies: result.count, lastReply: nil, latestIsOwn: false)
        // None left: the thread list may have named the deleted reply's sender.
        if !result.senders.isEmpty || result.count == 0 { thread.repliers = result.senders }
        thread.serverReplies = result.count
        thread.replyLog = result.log
        threads[key] = thread
        // For the card after the app's next start, when the SDK no longer knows the thread (hub#198).
        if let (roomID, rootEventID) = Self.split(key) {
            ChatThreadRoots.shared.note(roomID: roomID, rootEventID: rootEventID, count: result.count,
                                        last: result.log.map(\.date).max(), repliers: result.senders.map(\.id))
        }
    }

    /// The web or another device may have read the thread since: the receipts the sync brought,
    /// at most every 20 seconds per thread (they come from the local store; an event's time may
    /// be fetched).
    private func refreshReadMark(roomID: String, rootEventID: String) {
        let key = Self.key(roomID, rootEventID)
        guard threads[key]?.replyLog != nil,
              markChecked[key].map({ Date.now.timeIntervalSince($0) > 20 }) ?? true else { return }
        markChecked[key] = .now
        Task { await ChatReads.refresh(roomID: roomID, root: rootEventID) }
    }

    /// How many replies are new since you last read the thread: nil until its replies are fetched.
    /// `followed`: you started it or took part (a thread you never opened then counts all of
    /// others' replies).
    func newReplies(roomID: String, rootEventID: String, followed: Bool) -> Int? {
        guard let log = threads[Self.key(roomID, rootEventID)]?.replyLog else { return nil }
        let readUpTo = ChatReads.readUpTo(roomID: roomID, root: rootEventID)
        return ChatThreadCount.newReplies(log, ownUserID: ownUserID, readUpTo: readUpTo, followed: followed)
    }

    /// Where the thread opens: at the oldest new reply (issue 240). Its replies are
    /// fetched fresh, so one that came in since the row loaded counts, else the ones known. The
    /// fetch gets two seconds; the thread should not wait longer to open.
    func start(roomID: String, rootEventID: String) async -> ChatReadStart.Start {
        _ = await ChatOpeningWait.answer(within: .seconds(1)) { await ChatReads.refresh(roomID: roomID, root: rootEventID) }
        let known = ChatNewsStore.shared.opening(roomID: roomID, root: rootEventID)
        if case .firstNew(let eventID) = known { return .at(eventID) }
        let key = Self.key(roomID, rootEventID)
        var log = threads[key]?.replyLog
        if let fetchRepliers {
            let asked = signIn
            if let answer = await ChatOpeningWait.answer(within: .seconds(2), { await fetchRepliers(roomID, rootEventID) }), let result = answer,
               asked == signIn {
                log = result.log
                store(result, key: key)
                _ = await ChatOpeningWait.answer(within: .seconds(1)) { await ChatReads.refresh(roomID: roomID, root: rootEventID) }
            }
        }
        guard let log, let total = threads[key].map({ $0.serverReplies ?? $0.replies }) else { return known == .end ? .end : .notFound }
        let readUpTo = ChatNewsStore.shared.readDate(roomID: roomID, root: rootEventID)
            ?? ChatReads.readUpTo(roomID: roomID, root: rootEventID)
        switch ChatThreadCount.start(log, total: total, ownUserID: ownUserID, readUpTo: readUpTo) {
        case .at(let eventID): return .at(eventID)
        case .end: return .end
        case .unknown:
            // The first new reply lies before those fetched. The marks page back to it; just after a
            // launch they are still on their way.
            return await ChatOpeningWait.answer(within: .seconds(4)) { await ChatReadStart.known(roomID: roomID, root: rootEventID) } ?? .notFound
        }
    }

    /// A thread was opened or marked read: an "ungelesen" flag goes (ChatThreadMarks), as on the
    /// web. Opening alone reads nothing: what the reader saw is read by the receipts the thread's
    /// timeline sends (ChatReads.sending), so the phone and the web agree (hub#54).
    func opened(roomID: String, rootEventID: String) {
        ChatThreadMarks.shared.clear(roomID: roomID, rootEventID: rootEventID)
        recountInvolved()
        objectWillChange.send()
    }

    private func recountInvolved() {
        // A thread marked "ungelesen" (ChatThreadMarks) stays counted whatever its receipt says.
        let marked = ChatThreadMarks.shared.marked
        let count = involved.filter { key, lastActivity in
            guard !marked.contains(key) else { return true }
            guard let (roomID, root) = Self.split(key) else { return false }
            return ChatReads.isUnread(roomID: roomID, root: root, date: lastActivity)
        }.count
        if count != unreadInvolved { unreadInvolved = count }
    }

    /// The tile badge, "Für dich" and the Threads row count threads that may never have been a
    /// row on screen, so their read receipts were never looked up, and a thread read on the web
    /// counted as new while its row looked read (#275). Looks up the receipt of each thread that
    /// looks unread, once per newest reply; the counts drop as the answers come in.
    func checkReadMarks(_ unread: [ChatThreadEntry]) {
        for entry in unread where markAskedFor[entry.id] != entry.lastActivity {
            markAskedFor[entry.id] = entry.lastActivity
            Task { await ChatReads.refresh(roomID: entry.roomID, root: entry.rootEventID) }
        }
    }

    /// The web or another device may have read threads since their receipts were looked up
    /// (checkReadMarks asks once per newest reply): asks again for every thread that still looks
    /// unread, at most every five seconds. Für dich calls it whenever it shows (hub#54: a thread
    /// read on the web stayed unread in the app's Für dich and badge). The lookup reads the
    /// receipts sync has brought, and a receipt sent on the web a moment ago may still be on its
    /// way: a thread that still looks unread is asked again, three times in all, 3 s apart.
    func recheckReadMarks() {
        guard Date.now.timeIntervalSince(lastRecheck) > 5 else { return }
        lastRecheck = .now
        for (key, lastActivity) in involved {
            guard let (roomID, root) = Self.split(key),
                  ChatReads.isUnread(roomID: roomID, root: root, date: lastActivity) else { continue }
            Task {
                for attempt in 0..<3 {
                    if attempt > 0 { try? await Task.sleep(for: .seconds(3)) }
                    await ChatReads.refresh(roomID: roomID, root: root)
                    if !ChatReads.isUnread(roomID: roomID, root: root, date: lastActivity) { return }
                }
            }
        }
    }

    private var lastRecheck = Date.distantPast
}

/// Thread names (de.iphoneblog.thread.name), set by the app: the thread's title in the list.
@MainActor
public final class ChatKitThreadNames: ObservableObject {
    public static let shared = ChatKitThreadNames()
    /// By `roomID|rootEventID`.
    @Published public var names: [String: String] = [:]
    public func name(roomID: String, rootEventID: String) -> String? { names["\(roomID)|\(rootEventID)"] }
    /// Asks the account to fetch a thread's name (ThreadNames.load, at most once a minute per
    /// thread); the answer arrives in `names`. A thread card in the channel calls it on appear.
    /// Nil while no account is signed in, as are the two below.
    public var load: ((_ roomID: String, _ rootEventID: String) -> Void)? {
        guard let host = ChatKitAccount.host else { return nil }
        return { [weak host] roomID, rootEventID in host?.loadThreadName(roomID: roomID, rootEventID: rootEventID) }
    }
    /// The account's rule and write for a thread's name (ThreadNames), for the list's menu on the
    /// iPad, whose thread cards show no header to rename in (Thorsten, 2026-12-10).
    public var mayRename: ((_ roomID: String, _ rootEventID: String) async -> Bool)? {
        guard let host = ChatKitAccount.host else { return nil }
        return { [weak host] roomID, rootEventID in
            await host?.mayRenameThread(roomID: roomID, rootEventID: rootEventID) ?? false
        }
    }
    public var rename: ((_ roomID: String, _ rootEventID: String, _ name: String) async throws -> Void)? {
        guard let host = ChatKitAccount.host else { return nil }
        return { [weak host] roomID, rootEventID, name in
            try await host?.renameThread(roomID: roomID, rootEventID: rootEventID, to: name)
        }
    }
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
    /// You wrote in it (its start post or a reply): "Meine", and what "Für dich" may show.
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
    /// When each article root's post was published (`de.iphoneblog.article.published_ts`), read
    /// with its title: an older article's thread, made today when someone opened its discussion,
    /// is dated and sorted by its article, not by today (ios#483).
    private var articlePublished: [String: Date] = [:]
    private var looking: Set<String> = []
    private var roomInfo: [String: (name: String, isDirect: Bool)] = [:]
    /// Root event IDs of threads you wrote in, per room, from the server.
    private var participated: [String: Set<String>] = [:]

    private var namesWatch: AnyCancellable?
    private var marksWatch: AnyCancellable?
    private var pinsWatch: AnyCancellable?
    /// Rooms whose list is paging on towards a pinned thread (pagePinned), the pinned roots
    /// each room's list was searched for, and the rooms whose list loads afresh (their rows stay
    /// as they were until its first page is in).
    private var pagingForPins: Set<String> = []
    private var pinsSearched: [String: Set<String>] = [:]
    private var reloadingForPins: Set<String> = []
    private var hiddenWatch: AnyCancellable?
    private var newsWatch: AnyCancellable?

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
            .sink { [weak self] _ in Task { @MainActor in self?.rebuild(); self?.pagePinned() } }
        // A thread named later joins the list.
        namesWatch = ChatKitThreadNames.shared.$names.dropFirst().removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.rebuild() } }
        // A thread with news far down a room's list is loaded, so its dot can be found (C17).
        newsWatch = ChatNewsStore.shared.$rooms.map { $0.mapValues { $0.threads.map(\.root) } }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pagePinned() }
        // A thread marked "ungelesen" here or on the web counts in the Threads row.
        marksWatch = ChatThreadMarks.shared.$marked.dropFirst().removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.rebuild() } }
    }

    deinit {
        for entry in services.values { entry.handle.cancel() }
    }

    /// "Gelesen" from a swipe or Für dich: the thread's own read receipt on its newest reply, so the
    /// web and the other devices see it read too, and read here at once. The app sends it
    /// (ReadSender), which also takes an "ungelesen" away and says when it fails.
    func markRead(_ entry: ChatThreadEntry) {
        if ChatNewsStore.shared.mark(roomID: entry.roomID, root: entry.rootEventID) == nil {
            ChatThreadActivity.shared.opened(roomID: entry.roomID, rootEventID: entry.rootEventID)
        }
        ChatKitAccount.host?.markRead(.thread(entry.rootEventID), roomID: entry.roomID,
                                      newest: entry.latestEventID.map { ($0, entry.lastActivity) })
        objectWillChange.send()
    }

    /// "Alles gelesen" for "Threads" (C39): one receipt per thread with news. Plain messages in the
    /// rooms stay new.
    func markAllRead() {
        for roomID in ChatNewsStore.shared.rooms.keys { ChatKitAccount.host?.markRead(.threads, roomID: roomID, newest: nil) }
        for entry in entries where ChatNewsStore.shared.rooms[entry.roomID] == nil && ChatThreadSeen.mark(entry) != .none { markRead(entry) }
    }

    /// Loads the threads of every joined room and keeps them live. Safe to call again.
    func start() async {
        Task { await ChatThreadPins.shared.load() }
        Task { await ChatThreadHidden.shared.load() }
        ChatThreadActivity.shared.ownUserID = ownUserID
        ChatThreadActivity.shared.fetchRepliers = { [weak self] room, root in
            await self?.repliers(roomID: room, rootEventID: root)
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
              let request = MatrixREST.request(homeserver: client.homeserver(),
                                               path: "/_matrix/client/v1/rooms/\(MatrixREST.segment(roomID))/threads?include=participated&limit=100",
                                               token: session.accessToken),
              let url = request.url else {
            return
        }
        let body: ThreadsResponse
        do {
            let answer = try await MatrixREST.send(request)
            guard answer.status == 200 else {
                MXLog.error("Threads list: \(url.path) answered \(answer.status)")
                return
            }
            body = try JSONDecoder().decode(ThreadsResponse.self, from: answer.data)
        } catch {
            MXLog.error("Threads list: \(url.absoluteString) failed: \(error)")
            return
        }
        participated[roomID] = Set(body.chunk.map(\.event_id))
        rebuild()
    }

    private func reload(roomID: String) {
        if reloadingForPins.contains(roomID) { return }
        itemsByRoom[roomID] = services[roomID]?.service.items() ?? []
        rebuild()
        pagePinned()
    }

    /// The most pages a room's list loads in one search for its pinned threads: Synapse answers
    /// 5 threads a page, so this reaches a room's 300 newest threads.
    static let pinPageLimit = 60

    /// A pinned thread shows only once the room's thread list holds it, and the list loads one
    /// page at first: Synapse's 5 newest threads. A pin of an older thread, from the web or
    /// another device, stayed missing here (ios#461); the web loads each pinned root itself. So
    /// a room with a pin not loaded yet loads further pages until it is, or the list ends.
    /// Paging goes only to older threads: when a list paged before gets a new pin, or a search
    /// ends without the pin, the list loads afresh from the newest thread once (a thread started
    /// after the list was loaded). Each pinned root is searched for once.
    func pagePinned() {
        for (roomID, entry) in services where !pagingForPins.contains(roomID) {
            let missing = Set(missingPins(roomID: roomID))
            guard !missing.isEmpty, !missing.isSubset(of: pinsSearched[roomID] ?? []) else { continue }
            let searchedBefore = pinsSearched[roomID] != nil
            pinsSearched[roomID, default: []].formUnion(missing)
            pagingForPins.insert(roomID)
            let service = entry.service
            Task { [weak self] in
                if searchedBefore { await self?.reloadForPins(roomID: roomID, service: service) }
                var mayReload = !searchedBefore
                var pages = 0
                while let self, !self.missingPins(roomID: roomID).isEmpty {
                    let state = service.paginationState()
                    if case .loading = state {
                        // The first page, asked for in start(): a call now would do nothing.
                        try? await Task.sleep(for: .milliseconds(200))
                        continue
                    }
                    if state == .idle(endReached: true) || pages >= Self.pinPageLimit {
                        guard mayReload else { break }
                        mayReload = false
                        pages = 0
                        await self.reloadForPins(roomID: roomID, service: service)
                        continue
                    }
                    pages += 1
                    do { try await service.paginate() } catch { break }
                    self.reload(roomID: roomID)
                }
                self?.pagingForPins.remove(roomID)
            }
        }
    }

    /// The room's thread list from its newest thread again; its rows stay until the first page is in.
    private func reloadForPins(roomID: String, service: ThreadListService) async {
        reloadingForPins.insert(roomID)
        await service.reset()
        try? await service.paginate()
        reloadingForPins.remove(roomID)
        reload(roomID: roomID)
    }

    /// The room's pinned roots its thread list does not hold yet, and those with news.
    private func missingPins(roomID: String) -> [String] {
        let pins = ChatThreadPins.shared
        let loaded = Set((services[roomID]?.service.items() ?? []).map(\.rootEvent.eventId))
        let pinned = pins.canPin(roomID: roomID) ? pins.list.pins.filter { $0.roomID == roomID }.map(\.rootEventID) : []
        return (pinned + ChatNewsStore.shared.threadsWithNews(roomID: roomID)).filter { !loaded.contains($0) }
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
                // Yours if you started it, wrote the latest reply, or the server says you wrote in it.
                // The list holds every thread (hub docs/read-state.md, 2026-12-23): one left out would
                // mark its room with nothing to find.
                let isMine = root.isOwn || item.latestEvent?.isOwn == true || mine.contains(root.eventId)
                guard listed.insert(ChatThreadActivity.key(roomID, root.eventId)).inserted else { continue }
                let latest = item.latestEvent
                let title = articleTitles[root.eventId].flatMap { $0.isEmpty ? nil : $0 }
                result.append(ChatThreadEntry(roomID: roomID,
                                              roomName: info.name,
                                              isDirect: info.isDirect,
                                              rootEventID: root.eventId,
                                              rootSender: person(root, roomID: roomID),
                                              root: title.map { ChatPreviewText(text: $0, mentions: []) } ?? preview(root.content, sender: root.sender, roomID: roomID),
                                              replies: Int(item.numReplies),
                                              latestSender: latest.map { person($0, roomID: roomID) },
                                              latest: latest.map { preview($0.content, sender: $0.sender, roomID: roomID) },
                                              latestIsOwn: latest?.isOwn ?? root.isOwn,
                                              lastActivity: ChatArticleTime.activity(
                                                  latestReply: latest.map { Self.date($0.timestamp) },
                                                  published: articlePublished[root.eventId],
                                                  root: Self.date(root.timestamp)),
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
        let room = MatrixREST.segment(roomID), root = MatrixREST.segment(rootEventID)
        guard let session = try? client.session(),
              let request = MatrixREST.request(homeserver: client.homeserver(), path: "/_matrix/client/v1/rooms/\(room)/relations/\(root)/m.thread?limit=100&dir=b",
                                               token: session.accessToken) else {
            return nil
        }
        guard let answer = try? await MatrixREST.send(request), answer.status == 200,
              let body = try? JSONDecoder().decode(RelationsResponse.self, from: answer.data) else { return nil }
        // The count is the server's own (the root's bundled thread relation); the page above holds
        // at most 100 replies and only serves the repliers.
        var count = body.chunk.count
        if let rootRequest = MatrixREST.request(homeserver: client.homeserver(), path: "/_matrix/client/v3/rooms/\(room)/event/\(root)",
                                                token: session.accessToken) {
            if let answer = try? await MatrixREST.send(rootRequest),
               let event = try? JSONDecoder().decode(RootEvent.self, from: answer.data) {
                if let bundled = event.unsigned?.relations?.thread?.count { count = bundled }
                if let time = event.origin_server_ts { ChatReads.noteEventTime(rootEventID, Self.date(time)) }
            }
        }
        var log: [ChatThreadCount.Reply] = []
        for event in body.chunk {
            guard let time = event.origin_server_ts else { continue }
            if let id = event.event_id { ChatReads.noteEventTime(id, Self.date(time)) }
            log.append(.init(senderID: event.sender, date: Self.date(time), eventID: event.event_id))
        }
        var seen: [String] = []
        for event in body.chunk where !seen.contains(event.sender) {
            seen.append(event.sender)
            if seen.count == 3 { break }
        }
        var senders: [TimelineItemSender] = []
        for userID in seen {
            let profile = try? await client.getProfile(userId: userID)
            if ChatKitDeletedAccounts.isDeleted(userID) {
                senders.append(TimelineItemSender(id: userID, displayName: ChatKitDeletedAccounts.anonName))
            } else {
                senders.append(TimelineItemSender(id: userID, displayName: profile?.displayName, avatarURL: profile?.avatarUrl.flatMap(URL.init(string:))))
            }
        }
        return .init(senders: senders, count: count, log: log)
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
              let request = MatrixREST.request(homeserver: client.homeserver(),
                                               path: "/_matrix/client/v3/rooms/\(MatrixREST.segment(roomID))/event/\(MatrixREST.segment(rootEventID))",
                                               token: session.accessToken) else { return }
        Task { [weak self] in
            guard let answer = try? await MatrixREST.send(request), answer.status == 200,
                  let json = try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any] else {
                self?.looking.remove("article:" + rootEventID) // try again on the next rebuild
                return
            }
            let content = json["content"] as? [String: Any]
            let article = content?["de.iphoneblog.article"] as? [String: Any]
            let title = article?["title"] as? String ?? ""
            self?.articleTitles[rootEventID] = title
            self?.articlePublished[rootEventID] = ChatArticleTime.published(article)
            if !title.isEmpty { self?.rebuild() }
        }
    }

    private static func sender(_ event: ThreadListItemEvent) -> TimelineItemSender {
        TimelineItemSender(senderID: event.sender, senderProfile: event.senderProfile)
    }

    /// The message as the list shows it: formatted_body first, mentions as "@Name" (a client may
    /// write the bare Matrix ID in `body`; phlp, 2026-11-30), names looked up like senders'.
    private func preview(_ content: TimelineItemContent?, sender: String, roomID: String) -> ChatPreviewText {
        guard case let .msgLike(content)? = content else { return ChatPreviewText(text: "", mentions: []) }
        switch content.kind {
        case .redacted:
            // An erased account's message (ChatKitDeletedAccounts); other deleted ones stay empty.
            return ChatPreviewText(text: ChatKitDeletedAccounts.redactedText(senderID: sender, otherwise: ""), mentions: [])
        case .message(let message):
            var html: String?
            switch message.msgType {
            case .text(let text): html = text.formatted?.body
            case .notice(let notice): html = notice.formatted?.body
            case .emote(let emote): html = emote.formatted?.body
            default: break
            }
            return ChatPreviewText.make(body: message.body, html: html, ownUserID: ownUserID) { userID in
                if ChatKitDeletedAccounts.isDeleted(userID) { return ChatKitDeletedAccounts.anonName }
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

// MARK: - Unread, as a thread row shows it

/// The rules a thread row, the tile badge, "Für dich" and the Threads row's count share (#275,
/// hub#54): read up to this account's read receipt, any device, as `ReadState` knows it (ios#412).
/// This enum holds no receipts of its own.
public enum ChatThreadSeen {
    /// Sign-out: nothing of the last account's threads stays in memory (ios#378); the app's
    /// ReadState forgets the receipts.
    public static func forgetAll() {
        ChatThreadActivity.shared.reset()
        ChatThreadRoots.shared.forget()
    }

    /// The left swipe and the menu offer "Gelesen" only where the row shows something new; else
    /// "Ausblenden". Asked of a thread never opened here, the raw seen check says unread, so a
    /// read-looking row offered "Gelesen" once its newest reply had loaded, and the first left
    /// swipe did not hide it (ChatThreadSeenTests).
    static func offersMarkRead(_ entry: ChatThreadEntry) -> Bool {
        isMarked(entry) || (entry.latestEventID != nil && mark(entry) != .none)
    }

    /// The row's mark: the rule's answer (ChatNews), whether you wrote in the thread or not. Until
    /// the server has answered for the room: your thread with a newer reply from someone else, or
    /// one marked "ungelesen".
    static func mark(_ entry: ChatThreadEntry) -> ChatNews.Mark {
        ChatNewsStore.shared.mark(roomID: entry.roomID, root: entry.rootEventID)
            ?? (isMarked(entry) || (entry.isMine && isUnread(entry)) ? .dot : .none)
    }

    static func showsUnread(_ entry: ChatThreadEntry) -> Bool { mark(entry) != .none }

    private static func isMarked(_ entry: ChatThreadEntry) -> Bool {
        ChatThreadMarks.shared.isMarked(roomID: entry.roomID, rootEventID: entry.rootEventID)
    }

    /// One rule for the tile badge, "Für dich", the Threads row's count and the row itself
    /// (#275, hub#54): a newest reply of someone else after what this account has read.
    static func isUnread(_ entry: ChatThreadEntry) -> Bool {
        guard !entry.latestIsOwn, entry.replies > 0 else { return false }
        return ChatReads.isUnread(roomID: entry.roomID, root: entry.rootEventID, date: entry.lastActivity)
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

    /// What the list says when it has no thread to show.
    enum Hint: Equatable { case noThreads, noOwnThreads }

    /// "Meine" without a thread says what belongs there (hub#188, Thorsten 2026-12-23); "Alle" only
    /// when there is no thread at all. `shown` is what the sections get, hidden and pinned threads
    /// included, so a thread in any section, folded or not, keeps the hint away.
    static func hint<T>(shown: [T], mineOnly: Bool) -> Hint? {
        guard shown.isEmpty else { return nil }
        return mineOnly ? .noOwnThreads : .noThreads
    }

    /// `isNew`: threads with something new stand above the others in "Neueste" (C17).
    static func split<T>(_ items: [T], pinRank: (T) -> Int?, isHidden: (T) -> Bool, isNew: (T) -> Bool = { _ in false },
                         lastActivity: (T) -> Date) -> [Kind: [T]] {
        var pinned: [(Int, T)] = []
        var recent: [T] = []
        var hidden: [T] = []
        for item in items {
            if isHidden(item) { hidden.append(item) }
            else if let rank = pinRank(item) { pinned.append((rank, item)) }
            else { recent.append(item) }
        }
        typealias Row = (isNew: Bool, last: Date, item: T)
        let rows: [Row] = recent.map { (item: T) -> Row in (isNew: isNew(item), last: lastActivity(item), item: item) }
        let newFirst: [Row] = rows.sorted { (a: Row, b: Row) -> Bool in a.isNew == b.isNew ? a.last > b.last : a.isNew }
        return [.pinned: pinned.sorted { $0.0 < $1.0 }.map(\.1),
                .recent: newFirst.map(\.item),
                .hidden: hidden.sorted { lastActivity($0) > lastActivity($1) }]
    }
}

/// **An article thread's time** (ios#483, as chat-web#154): the bot makes an older article's
/// thread the moment someone opens its discussion, so the root's own time is today. A row shows
/// and sorts by its newest reply; without one, by the article's date: its `published_ts` when
/// present and not later than the post (a later one is not believed: it would pin the post to the
/// top), else the post's time. Tested in AppTests (ChatArticleTimeTests).
enum ChatArticleTime {
    /// `de.iphoneblog.article.published_ts`, milliseconds since 1970; nil when missing or not positive.
    nonisolated static func published(_ article: [String: Any]?) -> Date? {
        // A number only, as chat-web reads it: not a string, and not `true` (Foundation's 1).
        guard let raw = article?["published_ts"] as? NSNumber, CFGetTypeID(raw) != CFBooleanGetTypeID() else { return nil }
        let ms = raw.doubleValue
        guard ms.isFinite, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    /// The article's date: its publish date when it has one, never later than the post itself.
    nonisolated static func articleDate(published: Date?, root: Date) -> Date {
        published.map { min($0, root) } ?? root
    }

    /// The row's time: the newest reply, else the article's date.
    nonisolated static func activity(latestReply: Date?, published: Date?, root: Date) -> Date {
        latestReply ?? articleDate(published: published, root: root)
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
    @ObservedObject private var news = ChatNewsStore.shared
    @Environment(\.chatKitWide) private var wide
    /// Threads the reader may name (asked as their rows appear), the one being named, its draft.
    @State private var renamable: Set<String> = []
    /// The rename alert's request (ThreadRename, the one way to rename a thread, #392).
    @State private var rename: ThreadRename?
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
    /// The thread's notifications: on, off, or nil while not known yet.
    private func notifies(_ entry: ChatThreadEntry) -> Bool? { follows.isOn(roomID: entry.roomID, rootEventID: entry.rootEventID) }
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
                                                isNew: ChatThreadSeen.showsUnread,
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
            if model.entries.contains(where: ChatThreadSeen.showsUnread) {
                Button(ChatKitStrings.markAllRead) { model.markAllRead() }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(style.colors.accent)
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .trailing)
                    .padding(.horizontal, style.metrics.page)
                    .accessibilityIdentifier("threads.markAllRead")
            }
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
            } else {
                switch ChatThreadSections.hint(shown: shown, mineOnly: mineOnly) {
                case .noThreads:
                    ContentUnavailableView(ChatKitStrings.noThreadsTitle, systemImage: "bubble.left.and.text.bubble.right",
                                           description: Text(ChatKitStrings.noThreadsText))
                case .noOwnThreads:
                    // It lies over the list, so it lets every tap through to "Alle | Meine".
                    ContentUnavailableView(ChatKitStrings.noOwnThreadsTitle, systemImage: "bubble.left.and.text.bubble.right",
                                           description: Text(ChatKitStrings.noOwnThreadsText))
                        .allowsHitTesting(false)
                case nil:
                    EmptyView()
                }
            }
        }
        .threadRenameAlert($rename,
                           current: { threadNames.name(roomID: $0, rootEventID: $1) },
                           save: { roomID, rootEventID, name in
                               guard let send = threadNames.rename else { throw CancellationError() }
                               try await send(roomID, rootEventID, name)
                           })
        .task { await model.start() }
        // The web or another device may have pinned or hidden something since, and may do so
        // while the list is on screen (ios#461): a read of the SDK's store, no request.
        .task {
            while !Task.isCancelled {
                await pins.load()
                await hidden.load()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onAppear { marks.refresh?() }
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
                        // Folded, a pinned thread's news still shows where it is.
                        if !open.wrappedValue, kind == .pinned, items.contains(where: ChatThreadSeen.showsUnread) {
                            NewsMark(mark: .dot, dot: 9).accessibilityLabel("neu")
                        }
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
            ChatThreadRow(entry: entry, mark: ChatThreadSeen.mark(entry),
                          known: news.newCount(roomID: entry.roomID, root: entry.rootEventID), compact: compact,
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
            if canMarkRead(entry) { model.markRead(entry) }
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
                    Button { model.markRead(entry) } label: {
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
                    ThreadNotifyButton(isOn: notifies(entry)) { set(entry.roomID, entry.rootEventID, $0) }
                }
            }
            // iPad: naming lives here, as its thread card has no header and no thread menu
            // (ThreadNameMenu on iPhone); the same alert (ThreadRename, #392).
            if wide, renamable.contains(entry.id) {
                let current = threadNames.name(roomID: entry.roomID, rootEventID: entry.rootEventID)
                Section {
                    Button {
                        rename = .edit(roomID: entry.roomID, rootEventID: entry.rootEventID, current: current)
                    } label: {
                        Label(current == nil ? "Thread benennen" : "Namen ändern", systemImage: "pencil")
                    }
                    if current != nil {
                        Button(role: .destructive) { rename = .remove(roomID: entry.roomID, rootEventID: entry.rootEventID) } label: {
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
            guard wide, let mayRename = threadNames.mayRename else { return }
            if await mayRename(entry.roomID, entry.rootEventID) { renamable.insert(entry.id) }
        }
        .accessibilityAction(named: Text(pinTitle(entry))) {
            Task { await togglePin(entry) }
        }
        .accessibilityAction(named: Text(ChatKitStrings.markRead)) {
            model.markRead(entry)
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
        .id(ChatThreadMenu.identity(entry.id, items: menuItems(entry)) + (notifies(entry).map { $0 ? "|on" : "|off" } ?? ""))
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
    let mark: ChatNews.Mark
    /// How many are new by the rule, from the list, which watches the news; nil: not known.
    let known: Int?
    var compact = false
    let mediaProvider: MediaProviderProtocol?
    @ObservedObject private var activity = ChatThreadActivity.shared
    @ObservedObject private var threadNames = ChatKitThreadNames.shared
    @ObservedObject private var pins = ChatThreadPins.shared
    @ObservedObject private var hidden = ChatThreadHidden.shared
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
                       mark: mark,
                       newCount: newCount ?? 0) {
            ForEach(repliers, id: \.id) { sender in
                ChatAvatar(sender: sender, size: style.metrics.summaryAvatar, mediaProvider: mediaProvider)
                    .overlay(ChatAvatar.shape(style.metrics.summaryAvatar).stroke(style.colors.surface, lineWidth: 1.5))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(mark != .none ? [.isButton, .updatesFrequently] : .isButton)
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
        known
            ?? activity.newReplies(roomID: entry.roomID, rootEventID: entry.rootEventID, followed: entry.isMine)
    }
}

public extension EnvironmentValues {
    /// The root event of the thread open beside the threads list, which the list marks (iPad).
    @Entry var chatSelectedThread: String?
}
