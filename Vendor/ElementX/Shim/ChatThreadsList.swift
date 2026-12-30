//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The Threads tab: every thread of every room that is not muted (Thorsten, 2026-12-24), newest
// activity first, those with news on top; a tap opens the thread. Element X has a thread list per
// room only, so this one is ours: the SDK's per-room ThreadListService gives the threads and keeps
// them live, ChatThreadPager puts the rooms together, and the server's thread API
// (`include=participated`) says which of them you wrote in ("Für dich").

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
        /// False: that is only how many were fetched, and there are more (ios#629).
        var isCounted = true
        /// The newest replies (at most 100), from the same relations call; the "N neu" count.
        var replyLog: [ChatThreadCount.Reply]?
    }

    /// The result of one relations fetch.
    struct Fetched {
        var senders: [TimelineItemSender]
        var count: Int
        var log: [ChatThreadCount.Reply]
        /// False: the server did not say how many there are; `count` is what it named.
        var isCounted = true
    }

    static let shared = ChatThreadActivity()
    var ownUserID = ""

    @Published private(set) var threads: [String: Thread] = [:]
    /// Threads you take part in that have news for you; the Threads row's count.
    @Published private(set) var unreadInvolved = 0
    /// Fetches the newest repliers of one thread (room, root) from the server.
    /// Nil when the server did not answer: then nothing changes (a failed fetch once stored 0,
    /// and the row read "Noch keine Antworten" under three repliers, Thorsten 2026-11-17).
    var fetchRepliers: ((String, String) async -> Fetched?)? {
        didSet { if fetchRepliers != nil { askMissing() } }
    }
    private var fetched: [String: Int] = [:]
    /// **The cards whose repliers did not come** (ios#608), key → the count they were asked
    /// for: a fetch with no answer, or a card on screen before the lists started (no
    /// `fetchRepliers` yet). One queue asks them all again with AskAgain, not one loop per card;
    /// the first answer for a card takes it out.
    private(set) var missing: [String: Int] = [:]
    private var asking: Task<Void, Never>?
    /// How a pause between two tries passes; tests make it short.
    var waitToAskAgain: (Duration) async -> Void = ChatThreadActivity.waitAsTheApp

    /// The app's own wait (`ChatKitHost.waitToAskAgain`); without an account a pause, and after it no
    /// try while the app is in the background.
    static func waitAsTheApp(_ pause: Duration) async {
        let until = ContinuousClock.now + pause
        await ChatKitAccount.host?.waitToAskAgain(pause)
        // At a sign-out the app's wait is over at once.
        let left = ContinuousClock.now.duration(to: until)
        if left > .zero { try? await Task.sleep(for: left) }
        while !Task.isCancelled, UIApplication.shared.applicationState == .background {
            try? await Task.sleep(for: .seconds(1))
        }
    }
    /// Counts the sign-outs: an answer still on its way at one is not the next account's.
    private(set) var signIn = 0
    /// Counts the changes of who is blocked: an answer from before one is without the wrong people.
    private var blocks = 0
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
        missing = [:]
        asking?.cancel()
        asking = nil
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
            merged[key]?.isCounted = threads[key]?.isCounted ?? true
            merged[key]?.replyLog = threads[key]?.replyLog
        }
        // The list fills room by room: what the server said about a thread it does not hold yet stays,
        // or the thread's card is back at the SDK's count and does not ask again.
        for (key, thread) in threads where merged[key] == nil {
            guard let replies = thread.serverReplies else { continue }
            merged[key] = Thread(replies: replies, lastReply: nil, latestIsOwn: false, repliers: thread.repliers,
                                 serverReplies: replies, isCounted: thread.isCounted, replyLog: thread.replyLog)
        }
        if merged != threads { threads = merged }
        if unreadInvolved != self.unreadInvolved { self.unreadInvolved = unreadInvolved }
    }

    /// Somebody was blocked or unblocked, here or on another device: every row asks again, those on
    /// screen at once (they follow ChatKitBlocked). Until then they show what they know, without the blocked.
    func blockedChanged() {
        blocks += 1
        fetched = [:]
    }

    /// Called by a visible thread row: loads its repliers when the count changed since last time.
    /// `hint` is the timeline's own count; a change in it means a new reply to fetch.
    func loadRepliers(roomID: String, rootEventID: String, hint: Int) {
        let key = Self.key(roomID, rootEventID)
        guard fetched[key] != hint else {
            refreshReadMark(roomID: roomID, rootEventID: rootEventID)
            return
        }
        guard let fetchRepliers else {
            missing[key] = hint // asked once the lists have started
            return
        }
        fetched[key] = hint
        markChecked[key] = .now
        let asked = signIn, askedAt = blocks
        Task {
            let answer = await fetchRepliers(roomID, rootEventID)
            guard asked == signIn, askedAt == blocks else { return }
            guard let result = answer else {
                fetched[key] = nil // and again when the row next appears
                missing[key] = hint
                askMissing()
                return
            }
            missing[key] = nil
            store(result, key: key)
            await ChatReads.refresh(roomID: roomID, root: rootEventID)
        }
    }

    /// Starts the one queue for the cards in `missing`, unless it runs.
    private func askMissing() {
        guard asking == nil, !missing.isEmpty, fetchRepliers != nil else { return }
        let asked = signIn
        asking = Task { [weak self] in
            guard let self else { return }
            await AskAgain.until(afterFailure: true, wait: waitToAskAgain,
                                 isOver: { self.signIn != asked || self.fetchRepliers == nil || self.missing.isEmpty }) {
                await self.askMissingOnce(asked)
            }
            if signIn == asked { asking = nil }
        }
    }

    /// One round over the cards still missing; true when none is left.
    private func askMissingOnce(_ asked: Int) async -> Bool {
        for (key, hint) in missing {
            guard let fetchRepliers, asked == signIn else { return true }
            guard let (roomID, rootEventID) = Self.split(key) else { missing[key] = nil; continue }
            let askedAt = blocks
            guard let result = await fetchRepliers(roomID, rootEventID), asked == signIn, askedAt == blocks else { continue }
            guard missing[key] != nil else { continue } // a row's own fetch came first
            missing[key] = nil
            fetched[key] = hint
            store(result, key: key)
            await ChatReads.refresh(roomID: roomID, root: rootEventID)
        }
        return missing.isEmpty
    }

    private func store(_ result: Fetched, key: String) {
        var thread = threads[key] ?? Thread(replies: result.count, lastReply: nil, latestIsOwn: false)
        // None left: the thread list may have named the deleted reply's sender.
        if !result.senders.isEmpty || result.count == 0 { thread.repliers = result.senders }
        thread.serverReplies = result.isCounted ? result.count : max(result.count, thread.serverReplies ?? 0)
        thread.isCounted = result.isCounted
        thread.replyLog = result.log
        threads[key] = thread
        // For the card after the app's next start, when the SDK no longer knows the thread (hub#198).
        if let (roomID, rootEventID) = Self.split(key) {
            ChatThreadRoots.shared.note(roomID: roomID, rootEventID: rootEventID, count: thread.serverReplies ?? result.count,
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
    /// fetch gets two seconds; the thread should not wait longer to open. With the server's `answer` at
    /// hand nothing is fetched: asked again it could come too late, and then what the marks knew before
    /// counted, "nothing new", and the thread's end read replies nobody had seen.
    func start(roomID: String, rootEventID: String, answer: Fetched? = nil) async -> ChatReadStart.Start {
        let asked = signIn
        _ = await ChatOpeningWait.answer(within: .seconds(1)) { await ChatReads.refresh(roomID: roomID, root: rootEventID) }
        if case .firstNew(let eventID) = ChatNewsStore.shared.opening(roomID: roomID, root: rootEventID) { return .at(eventID) }
        let key = Self.key(roomID, rootEventID)
        var log = threads[key]?.replyLog, isFresh = false, fetched = answer
        if fetched == nil, let fetchRepliers {
            fetched = await ChatOpeningWait.answer(within: .seconds(2), { await fetchRepliers(roomID, rootEventID) }) ?? nil
        }
        if let fetched, asked == signIn {
            log = fetched.log
            isFresh = true
            store(fetched, key: key)
            if answer == nil {
                _ = await ChatOpeningWait.answer(within: .seconds(1)) { await ChatReads.refresh(roomID: roomID, root: rootEventID) }
            }
        }
        // The marks may have heard more meanwhile. "Nothing new" from before the app was away says nothing about
        // what came since: the end would read it (ios#630).
        let known = ChatNewsStore.shared.sureOpening(roomID: roomID, root: rootEventID)
        if case .firstNew(let eventID) = known { return .at(eventID) }
        guard let log, let thread = threads[key] else { return known == .end ? .end : .notFound }
        let total = thread.isCounted ? thread.serverReplies ?? thread.replies : nil
        let readUpTo = ChatNewsStore.shared.readDate(roomID: roomID, root: rootEventID)
            ?? ChatReads.readUpTo(roomID: roomID, root: rootEventID)
        switch ChatThreadCount.start(log, total: total, ownUserID: ownUserID, readUpTo: readUpTo) {
        case .at(let eventID): return .at(eventID)
        // The list of the last opening knows of nothing new since (ios#564): then nobody knows.
        case .end: return isFresh || known == .end ? .end : .notFound
        case .unknown:
            // The first new reply lies before those fetched. The marks page back to it; just after a
            // launch they are still on their way.
            return await ChatOpeningWait.answer(within: .seconds(4)) {
                await ChatReadStart.known(roomID: roomID, root: rootEventID, hasNews: true)
            } ?? .notFound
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
    /// You wrote in it (its start post or a reply): what "Für dich" may show.
    var isMine = true
    /// The newest reply's event, for "Gelesen" (a threaded read receipt on it).
    var latestEventID: String?
    /// From the device, while the server's list cannot be had (ChatThreadsKept), with the name the
    /// thread had then.
    var isKept = false
    var keptName: String?
}

@MainActor
final class ChatThreadsListModel: ObservableObject {
    @Published private(set) var entries: [ChatThreadEntry] = []
    @Published private(set) var hasLoaded = false

    private let client: Client
    private let ownUserID: String
    private var handles: [String: TaskHandle] = [:]
    private var services: [String: ThreadListService] = [:]
    /// The one place that asks for pages of threads.
    private let pager = ChatThreadPager()
    /// Rows older than this wait for the rooms that are not loaded so far down.
    @Published private(set) var shownDownTo = Date.distantFuture
    /// Every thread of every room is here.
    @Published private(set) var isComplete = false
    /// Rooms whose first page failed or is overdue: what they have is not known.
    @Published private(set) var isMissingRooms = false
    /// Rooms that were ever among them: their kept rows stand in as far as the list is not loaded.
    private var standingIn: Set<String> = []
    /// What the list on screen was last loaded for; nil while none is open.
    private var rowsWanted: Int?
    private var isRetrying = false
    /// The device showed rooms the server had not confirmed: its first answer says which the reader is
    /// still in.
    private var mustAskJoined = false
    private var isAskingJoined = false
    /// Rooms the server says the reader is not in, while the SDK's store still has them as joined.
    private var left: Set<String> = []
    private var networkWatch: AnyCancellable?
    private var joinedWatch: AnyCancellable?
    /// Loading more for the open list.
    @Published private var loadsRunning = 0
    var isLoadingMore: Bool { loadsRunning > 0 }
    private var itemsByRoom: [String: [ThreadListItem]] = [:]
    /// Each room's newest reply per thread: the SDK's list names the last one that came in.
    private var newestReplies: [String: ChatThreadNewest] = [:]
    /// Names and pictures the SDK's thread list does not carry yet (lazy-loaded members, as the
    /// Blog bot showed as "@iphoneblog:iphoneblog.de", Philip 2026-11-17): from the room member,
    /// else the profile. Looked up once per person.
    private var people: [String: TimelineItemSender] = [:]
    /// Article roots preview as the article's title, not their URL: the bot's
    /// `de.iphoneblog.article` field, read once per root ("" when there is none).
    private var articleTitles: [String: String] = [:]
    /// Start posts edited since they were written, as they read now, from the same answer: the SDK's list
    /// keeps the text of the first version.
    private var editedRoots: [String: (body: String, html: String?)] = [:]
    /// The latest question for a start post: an answer to an earlier one no longer counts.
    private var lookups: [String: Int] = [:]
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
    /// Rooms whose list is paging on towards a pinned thread (pagePinned), and the roots each room's
    /// list was searched for.
    private var pagingForPins: Set<String> = []
    private var pinsSearched: [String: Set<String>] = [:]
    /// A search without an answer is not begun again at once.
    private var searchFailed: [String: ContinuousClock.Instant] = [:]
    /// Threads started since a room was loaded (ChatThreadNewer), and what of them shows.
    private var newer: [String: (list: ChatThreadNewer, service: ThreadListService, handle: TaskHandle)] = [:]
    private var newerItems: [String: [ThreadListItem]] = [:]
    /// Muted threads the section "Stumm" was opened for (findMuted).
    private var mutedWanted: [String: Set<String>] = [:]
    private var roomsWatch: AnyCancellable?
    private var hiddenWatch: AnyCancellable?
    private var newsWatch: AnyCancellable?
    private var deletedWatch: AnyCancellable?
    private var editsWatch: AnyCancellable?
    private var blockedWatch: AnyCancellable?
    /// Rooms to read again since somebody was blocked or unblocked, and those read since: there the
    /// second list (`newer`) is the right one.
    private var toReread: Set<String> = []
    private var reread: Set<String> = []
    private var rereading: Task<Void, Never>?
    private var conversationsWatch: AnyCancellable?

    /// A room's canonical alias, for its readable link ("Link teilen").
    func canonicalAlias(of roomID: String) -> String? {
        (try? client.getRoom(roomId: roomID))?.canonicalAlias()
    }

    init(client: Client, ownUserID: String) {
        self.client = client
        self.ownUserID = ownUserID
        ChatThreadPins.shared.attach(client)
        ChatThreadHidden.shared.attach(client)
        pager.changed = { [weak self] roomID in self?.pageCame(roomID) }
        pager.beforeTimes = { roomIDs in
            for _ in 0..<20 where !roomIDs.isSubset(of: ChatNewsStore.shared.rooms.keys) { try? await Task.sleep(for: .milliseconds(100)) }
        }
        // Just after a sign-in the list can start before the sync has brought any room (ios#561): it
        // starts again as soon as one is known that it does not have.
        roomsWatch = ChatNewsStore.shared.$rooms.map { Set($0.keys) }.removeDuplicates()
            .merge(with: ChatThreadPins.shared.$pinnableRooms.removeDuplicates())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] known in
                guard let self, hasLoaded, known.contains(where: { self.roomInfo[$0] == nil }) else { return }
                Task { await self.start(newOnly: true) }
            }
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
        // So is one started since.
        newsWatch = ChatNewsStore.shared.$rooms.map { $0.mapValues { $0.threads.map(\.root) } }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                learnTimes()
                pagePinned()
                Task { await self.retryMissing() }
            }
        // Rooms the reader left go, or were taken out of, as soon as the sync says so.
        joinedWatch = ChatThreadPins.shared.$pinnableRooms.map { _ in () }
            .merge(with: ChatNewsStore.shared.$rooms.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.dropLeftRooms() }
        // No network at all: what the device knows shows at once. Back again: what is missing is asked for.
        networkWatch = ChatKitNetwork.isOffline.removeDuplicates()
            .sink { [weak self] isOffline in
                guard let self else { return }
                pager.isOffline = isOffline
                if !isOffline { Task { await self.retryMissing(isBack: true) } }
            }
        // A deleted reply no longer holds its thread up.
        deletedWatch = ChatNewsStore.shared.$rooms.map { $0.mapValues(ChatNewsStore.deletedReplies) }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .scan((old: [String: Set<String>](), new: [String: Set<String>]())) { ($0.new, $1) }
            .sink { [weak self] deleted in
                guard let self else { return }
                for roomID in services.keys where deleted.old[roomID] ?? [] != deleted.new[roomID] ?? [] { reload(roomID: roomID) }
            }
        // A start post edited while the list is known: it is read again.
        editsWatch = ChatNewsStore.shared.$edits.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .scan((old: [String: ChatNewsFeed.Edit](), new: [String: ChatNewsFeed.Edit]())) { ($0.new, $1) }
            .sink { [weak self] edits in
                guard let self else { return }
                for (root, edit) in edits.new where edits.old[root] != edit {
                    // One nobody asked for yet is read when its row appears.
                    guard looking.remove("article:" + root) != nil else { continue }
                    lookUpRoot(roomID: edit.room, rootEventID: root)
                }
            }
        // Blocked or unblocked, here or on another device (ios#609): their threads and replies go at
        // once, and the server, which leaves them out too, is asked again.
        blockedWatch = ChatKitBlocked.shared.$ids.dropFirst().removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, hasLoaded else { return }
                for roomID in services.keys { takeItems(roomID: roomID) }
                rebuild()
                readAgain()
            }
        // A conversation of two is no place for threads. Known as one only after the list was loaded,
        // it goes from it, and from what the device keeps.
        conversationsWatch = ChatConversations.shared.$rooms.map { Set($0.keys) }.removeDuplicates().filter { !$0.isEmpty }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] conversations in
                ChatThreadsKept.shared.drop(conversations)
                self?.rebuild()
            }
        // A thread marked "ungelesen" here or on the web counts in the Threads row.
        marksWatch = ChatThreadMarks.shared.$marked.dropFirst().removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.rebuild() } }
    }

    deinit {
        for handle in handles.values { handle.cancel() }
        for room in newer.values { room.handle.cancel() }
        rereading?.cancel()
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

    /// Loads the newest threads of every joined room and keeps them live. Safe to call again;
    /// `newOnly`: only for rooms it does not have yet.
    func start(newOnly: Bool = false) async {
        Task { await ChatThreadPins.shared.load() }
        Task { await ChatThreadHidden.shared.load() }
        ChatThreadActivity.shared.ownUserID = ownUserID
        ChatThreadActivity.shared.fetchRepliers = { [weak self] room, root in
            await self?.repliers(roomID: room, rootEventID: root)
        }
        if !left.isEmpty { await askJoined() }
        let rooms = client.rooms().filter { $0.membership() == .joined && !left.contains($0.id()) }
        var new: [String: ChatThreadServicePages] = [:]
        for room in rooms {
            let roomID = room.id()
            let isKnown = roomInfo[roomID] != nil
            if newOnly, isKnown { continue }
            let isDirect = await room.isDirect()
            roomInfo[roomID] = (room.displayName() ?? roomID, isDirect)
            // No room of two has threads here: nothing to ask for. The server's mark says which are our
            // conversations; `m.direct` can lack one, and knows rooms made elsewhere.
            if isDirect || ChatConversations.contains(roomID) { continue }
            if services[roomID] == nil {
                let service = room.threadListService()
                services[roomID] = service
                handles[roomID] = listen(to: service, roomID: roomID)
                new[roomID] = pages(of: service, roomID: roomID)
            }
            Task { await self.loadParticipated(roomID: roomID) }
        }
        pager.add(new)
        syncPaging()
        // Also those whose first page failed before; one that has it is not asked.
        for roomID in services.keys { Task { [pager] in await pager.begin(roomID) } }
        hasLoaded = true
        rebuild()
        // A room that came while this was running.
        if !newOnly, ChatNewsStore.shared.rooms.keys.contains(where: { roomInfo[$0] == nil }) { await start(newOnly: true) }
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

    private func newest(_ roomID: String) -> ChatThreadNewest {
        if let known = newestReplies[roomID] { return known }
        let new = ChatThreadNewest()
        newestReplies[roomID] = new
        return new
    }

    private func pages(of service: ThreadListService, roomID: String) -> ChatThreadServicePages {
        let newest = newest(roomID)
        return ChatThreadServicePages(service, newest: newest, times: ChatThreadTimes(newest) {
            ChatNewsStore.shared.date(roomID: roomID, root: $0, reply: $1)
        } fetch: { [client] in
            await ChatThreadRoots.Page.load(client: client, roomID: roomID, from: $0)
        } isCalm: { [weak self] in
            self?.isScrolling != true
        })
    }

    /// The list is under a finger or running out: times that come late wait, so that no row goes
    /// away under it.
    var isScrolling = false {
        didSet { if oldValue, !isScrolling { learnTimes() } }
    }

    /// The dots' data may know times the lists left out.
    private func learnTimes() {
        guard !isScrolling else { return }
        for roomID in services.keys where pager.learnTimes(roomID) { pageCame(roomID) }
    }

    private func listen(to service: ThreadListService, roomID: String) -> TaskHandle {
        service.subscribeToItemsUpdates(listener: ThreadItemsListener { [weak self] updates in
            Task { @MainActor in
                guard let self else { return }
                self.newest(roomID).take(updates)
                self.reload(roomID: roomID)
            }
        })
    }

    private func reload(roomID: String) {
        takeItems(roomID: roomID)
        rebuild()
        pagePinned()
    }

    private func takeItems(roomID: String) {
        var items = services[roomID]?.items() ?? [], since = newerItems[roomID] ?? []
        if let room = newer[roomID], room.list.isWhole { since = room.service.items() }
        newerItems[roomID] = since
        // The first list still counts as before somebody was blocked or unblocked.
        if reread.contains(roomID) { swap(&items, &since) }
        let roots = Set(items.map(\.rootEvent.eventId))
        let newest = newest(roomID), deleted = ChatNewsStore.shared.deletedReplies(roomID: roomID), blocked = ChatKitBlocked.shared.ids
        itemsByRoom[roomID] = (items + since.filter { !roots.contains($0.rootEvent.eventId) })
            .map { newest.corrected($0, deleted: deleted, blocked: blocked) }
    }

    /// Every loaded room from its newest thread down to where it was loaded, one after the other,
    /// again until the server has answered. What shows meanwhile stays (ChatThreadNewer).
    private func readAgain() {
        toReread = Set(services.keys)
        rereading?.cancel()
        rereading = Task { [weak self] in
            await AskAgain.until(wait: ChatThreadActivity.waitAsTheApp, isOver: { self == nil || ChatKitAccount.host == nil }) {
                guard let rooms = self?.toReread.sorted() else { return true }
                for roomID in rooms {
                    guard !Task.isCancelled, let self else { return true }
                    if await self.rereads(roomID) { self.toReread.remove(roomID) }
                }
                return self?.toReread.isEmpty ?? true
            }
        }
    }

    /// False when the server did not answer.
    private func rereads(_ roomID: String) async -> Bool {
        // Not loaded yet: its first page comes without them.
        guard services[roomID] != nil, pager.hasStarted(roomID) else { return true }
        guard let list = newerList(roomID) else { return false }
        guard await list.load(nil, top: pager.isAtEnd(roomID) ? nil : pager.downTo(roomID)) else { return false }
        guard services[roomID] != nil else { return true }
        reread.insert(roomID)
        reload(roomID: roomID)
        return true
    }

    private func pageCame(_ roomID: String) {
        if pager.isMissing(roomID) {
            standingIn.insert(roomID)
            mustAskJoined = true
        } else if pager.isAtEnd(roomID) {
            standingIn.remove(roomID)
        }
        reload(roomID: roomID)
        syncPaging()
        if mustAskJoined, pager.hasStarted(roomID), !pager.isMissing(roomID) { Task { await askJoined() } }
    }

    // MARK: Rooms the reader is no longer in

    private func dropLeftRooms() {
        drop(services.keys.filter { (try? client.getRoom(roomId: $0)).map { $0.membership() != .joined } ?? false })
    }

    /// The SDK's store may not know that the access ended while the device was away, and a new sync does
    /// not name the rooms that are gone. The server also lists the threads of a room one has left. So
    /// the server is asked, once at the first contact after rows from the device were shown.
    private func askJoined() async {
        guard !isAskingJoined else { return }
        isAskingJoined = true
        defer { isAskingJoined = false }
        guard let session = try? client.session(),
              let request = MatrixREST.request(homeserver: client.homeserver(), path: "/_matrix/client/v3/joined_rooms",
                                               token: session.accessToken, timeout: 15),
              let answer = try? await MatrixREST.send(request), answer.status == 200,
              let body = try? JSONDecoder().decode(JoinedRooms.self, from: answer.data) else { return }
        mustAskJoined = false
        let joined = Set(body.joined_rooms)
        left = Set(client.rooms().map { $0.id() }).subtracting(joined)
        drop(services.keys.filter { !joined.contains($0) })
    }

    private func drop(_ roomIDs: [String]) {
        guard !roomIDs.isEmpty else { return }
        for roomID in roomIDs {
            handles.removeValue(forKey: roomID)?.cancel()
            newer.removeValue(forKey: roomID)?.handle.cancel()
            services[roomID] = nil
            itemsByRoom[roomID] = nil
            newerItems[roomID] = nil
            toReread.remove(roomID)
            reread.remove(roomID)
            newestReplies[roomID] = nil
            roomInfo[roomID] = nil
            participated[roomID] = nil
            pinsSearched[roomID] = nil
            standingIn.remove(roomID)
            pager.remove(roomID)
        }
        // The last room as well: the device keeps nothing of them.
        ChatThreadsKept.shared.drop(Set(roomIDs))
        syncPaging()
        rebuild()
    }

    private struct JoinedRooms: Decodable {
        let joined_rooms: [String] // swiftlint:disable:this identifier_name
    }

    /// The server has answered for the marks, so the threads it did not name before can be had now.
    /// `isBack`: the device has its network again.
    private func retryMissing(isBack: Bool = false) async {
        guard !isRetrying, isBack || !ChatNewsStore.shared.rooms.isEmpty else { return }
        isRetrying = true
        if mustAskJoined { await askJoined() }
        let missing = services.keys.filter(pager.isMissing)
        guard !missing.isEmpty else { return isRetrying = false }
        await withTaskGroup(of: Void.self) { group in
            for roomID in missing {
                group.addTask { await self.pager.pageInTime(roomID) }
                group.addTask { await self.loadParticipated(roomID: roomID) }
            }
        }
        isRetrying = false
        if let rowsWanted { await load(rows: rowsWanted) }
    }

    /// The list left the screen.
    func closed() {
        isScrolling = false
        rowsWanted = nil
    }

    private func syncPaging() {
        if shownDownTo != pager.shownDownTo { shownDownTo = pager.shownDownTo }
        if isComplete != pager.isComplete { isComplete = pager.isComplete }
        let isMissing = services.keys.contains(where: pager.isMissing)
        if isMissingRooms != isMissing { isMissingRooms = isMissing }
    }

    // MARK: Every thread (hub#214)

    /// Where a thread stands: listed, folded away under "Stumm", or left out with its muted room.
    static func place(_ entry: ChatThreadEntry) -> ChatSteps.ListPlace {
        // The account's settings come a moment after the first rows. The hidden list is known by then,
        // so its threads do not stand among the others first.
        let hidden = ChatSteps.shared.settings == nil && ChatThreadHidden.shared.isHidden(roomID: entry.roomID, rootEventID: entry.rootEventID)
            ? ChatSteps.ThreadStep(step: .muted, throughRoom: false) : nil
        guard let step = ChatSteps.shared.thread(roomID: entry.roomID, root: entry.rootEventID) ?? hidden, step.step == .muted else { return .listed }
        // On Stumm any mark means the reader. Not ChatThreadSeen.mark: until the marks are known it
        // gives an own thread a dot, and the thread would stand among the others for a moment.
        let mark = ChatNewsStore.shared.mark(roomID: entry.roomID, root: entry.rootEventID)
        return step.place(needsReader: mark.map { $0 != .none }
            ?? ChatThreadMarks.shared.isMarked(roomID: entry.roomID, rootEventID: entry.rootEventID))
    }

    /// Whether the row shows already. A pinned thread and one with news always do, however old: a dot
    /// that cannot be found is worse than a gap (C17).
    func isShown(_ entry: ChatThreadEntry) -> Bool { showsAtAnyAge(entry) || entry.lastActivity >= shownDownTo }

    private func showsAtAnyAge(_ entry: ChatThreadEntry) -> Bool {
        ChatThreadPins.shared.isPinned(roomID: entry.roomID, rootEventID: entry.rootEventID) || ChatThreadSeen.showsUnread(entry)
    }

    /// Asks the rooms for more until `rows` threads can show.
    func load(rows: Int) async {
        rowsWanted = rows
        loadsRunning += 1
        pagePinned()
        await pager.load(rows: rows) {
            entries.filter { Self.place($0) == .listed }
                .map { showsAtAnyAge($0) ? .distantFuture : $0.lastActivity }
                .sorted(by: >)
        }
        loadsRunning -= 1
    }

    /// The threads muted by themselves, as the account knows them; not all of them are loaded.
    private var mutedThreads: [String: Set<String>] {
        guard let settings = ChatSteps.shared.settings else { return [:] }
        var result: [String: Set<String>] = [:]
        for (key, step) in settings.threads where step == .muted {
            guard let (roomID, root) = ChatThreadActivity.split(key), services[roomID] != nil, settings.room(roomID) != .muted else { continue }
            result[roomID, default: []].insert(root)
        }
        return result
    }

    var hasMutedThreads: Bool { !mutedThreads.isEmpty }

    /// "Stumm" was opened: the muted threads further back are looked for, as pinned ones are.
    func findMuted() {
        mutedWanted = mutedThreads
        pagePinned()
    }

    /// A pinned thread shows only once the room's thread list holds it, and the list loads one
    /// page at first: Synapse's 5 newest threads. A pin of an older thread, from the web or
    /// another device, stayed missing here (ios#461); the web loads each pinned root itself. So
    /// a room with a pin not loaded yet loads further pages until it is, or the list ends.
    /// Paging goes only to older threads: when a list paged before gets a new pin, or a search
    /// ends without the pin, the list loads afresh from the newest thread once (a thread started
    /// after the list was loaded). Each root is searched for once.
    ///
    /// A thread somebody started since the list was loaded, me included, has no news for me and no
    /// pin, and belongs in the list all the same: for one of those the list only loads afresh.
    func pagePinned() {
        for roomID in services.keys where !pagingForPins.contains(roomID) {
            if let failed = searchFailed[roomID], failed.duration(to: .now) < .seconds(10) { continue }
            let missing = Set(missingPins(roomID: roomID)), started = startedSince(roomID: roomID)
            let wanted = missing.union(started), searched = pinsSearched[roomID]
            let isSearch = !missing.isSubset(of: searched ?? [])
            guard !wanted.isSubset(of: searched ?? []) else { continue }
            pinsSearched[roomID, default: []].formUnion(wanted)
            pagingForPins.insert(roomID)
            Task { [weak self] in
                let isDone = await self?.search(roomID, isSearch: isSearch, newerFirst: searched != nil || !started.isEmpty) ?? true
                guard let self else { return }
                pagingForPins.remove(roomID)
                searchFailed[roomID] = isDone ? nil : .now
                if !isDone { pinsSearched[roomID]?.subtract(wanted) }
            }
        }
    }

    /// False when the server did not answer.
    private func search(_ roomID: String, isSearch: Bool, newerFirst: Bool) async -> Bool {
        if newerFirst { guard await loadNewer(roomID) else { return false } }
        guard isSearch else { return true }
        for _ in 0..<ChatThreadPager.pageLimit where !pager.isAtEnd(roomID) && !missingPins(roomID: roomID).isEmpty {
            guard await pager.page(roomID) else { return false }
        }
        guard !newerFirst, !missingPins(roomID: roomID).isEmpty else { return true }
        return await loadNewer(roomID)
    }

    /// The threads started since, and those found this way before.
    private func loadNewer(_ roomID: String) async -> Bool {
        guard let list = newerList(roomID) else { return false }
        let roots = startedSince(roomID: roomID).union(missingPins(roomID: roomID))
            .union((newerItems[roomID] ?? []).map(\.rootEvent.eventId)).subtracting((services[roomID]?.items() ?? []).map(\.rootEvent.eventId))
        let isDone = await list.load(roots, top: pager.top(roomID))
        reload(roomID: roomID)
        return isDone
    }

    private func newerList(_ roomID: String) -> ChatThreadNewer? {
        if let known = newer[roomID] { return known.list }
        guard let service = try? client.getRoom(roomId: roomID)?.threadListService() else { return nil }
        let list = ChatThreadNewer(pages(of: service, roomID: roomID))
        newer[roomID] = (list, service, listen(to: service, roomID: roomID))
        return list
    }

    /// The room's pinned roots its thread list does not hold yet, those with news, and the muted
    /// ones "Stumm" was opened for.
    private func missingPins(roomID: String) -> [String] {
        let pins = ChatThreadPins.shared
        let loaded = loadedRoots(roomID)
        let pinned = pins.canPin(roomID: roomID) ? pins.list.pins.filter { $0.roomID == roomID }.map(\.rootEventID) : []
        return (pinned + ChatNewsStore.shared.threadsWithNews(roomID: roomID) + (mutedWanted[roomID] ?? [])).filter { !loaded.contains($0) }
    }

    /// Threads the red dots know that were started after the room's list was loaded, and are not here yet.
    private func startedSince(roomID: String) -> Set<String> {
        guard let room = ChatNewsStore.shared.rooms[roomID] else { return [] }
        let known = Dictionary(room.threads.compactMap { thread in thread.replies.map(\.date).max().map { (thread.root, $0) } },
                               uniquingKeysWith: { a, _ in a })
        return pager.startedSince(roomID, known: known).subtracting(loadedRoots(roomID))
    }

    private func loadedRoots(_ roomID: String) -> Set<String> { Set((itemsByRoom[roomID] ?? []).map(\.rootEvent.eventId)) }

    /// Without the threads a blocked person began: their start post is in no room either, and the
    /// server's list leaves them out.
    static func shown(_ entries: [ChatThreadEntry], blocked: Set<String>) -> [ChatThreadEntry] {
        blocked.isEmpty ? entries : entries.filter { !blocked.contains($0.rootSender.id) }
    }

    private func rebuild() {
        let blocked = ChatKitBlocked.shared.ids
        var result: [ChatThreadEntry] = []
        var activity: [String: ChatThreadActivity.Thread] = [:]
        // Each thread once: the SDK's list can hold a root twice for a moment, and two rows with
        // one ID in the list's lazy stack can bring SwiftUI down.
        var listed = Set<String>()
        for (roomID, items) in itemsByRoom where !ChatConversations.contains(roomID) {
            let info = roomInfo[roomID] ?? (roomID, false)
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
                // Every reply known here is by somebody blocked: the thread keeps its place, and names nobody.
                let latest = item.latestEvent, isLatestShown = latest.map { !blocked.contains($0.sender) } ?? true
                let title = articleTitles[root.eventId].flatMap { $0.isEmpty ? nil : $0 }
                result.append(ChatThreadEntry(roomID: roomID,
                                              roomName: info.name,
                                              isDirect: info.isDirect,
                                              rootEventID: root.eventId,
                                              rootSender: person(root, roomID: roomID),
                                              root: title.map { ChatPreviewText(text: $0, mentions: []) } ?? edited(root, roomID: roomID)
                                                  ?? preview(root.content, sender: root.sender, roomID: roomID),
                                              replies: Int(item.numReplies),
                                              latestSender: latest.flatMap { isLatestShown ? person($0, roomID: roomID) : nil },
                                              latest: latest.flatMap { isLatestShown ? preview($0.content, sender: $0.sender, roomID: roomID) : nil },
                                              latestIsOwn: latest?.isOwn ?? root.isOwn,
                                              lastActivity: ChatArticleTime.activity(
                                                  latestReply: latest.map { Self.date($0.timestamp) },
                                                  published: articlePublished[root.eventId],
                                                  root: Self.date(root.timestamp)),
                                              isMine: isMine,
                                              latestEventID: isLatestShown ? latest?.eventId : nil))
            }
        }
        for roomID in standingIn where !ChatConversations.contains(roomID) {
            result += ChatThreadsKept.shared.entries(roomID, loaded: loadedRoots(roomID), downTo: pager.downTo(roomID))
        }
        // Pinned threads first, the newest pin on top; then the rest by their newest message.
        let pins = ChatThreadPins.shared
        entries = Self.shown(result, blocked: blocked).sorted { a, b in
            let pa = pins.rank(roomID: a.roomID, rootEventID: a.rootEventID)
            let pb = pins.rank(roomID: b.roomID, rootEventID: b.rootEventID)
            switch (pa, pb) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return a.lastActivity > b.lastActivity
            }
        }
        // "Für dich" names the threads you are in; a row asks for its own when it appears
        // (rowAppeared), so a long list does not send a request per thread.
        for entry in entries where entry.isMine && !entry.isKept && articleTitles[entry.rootEventID] == nil { rowAppeared(entry) }
        ChatThreadsKept.shared.keep(entries, answered: Set(services.keys.filter(pager.hasStarted)),
                                    joined: hasLoaded && !services.isEmpty ? Set(services.keys.filter { !ChatConversations.contains($0) }) : nil) {
            ChatKitThreadNames.shared.name(roomID: $0.roomID, rootEventID: $0.rootEventID) ?? $0.keptName
        }
        let hidden = ChatThreadHidden.shared
        let unread = entries.filter {
            !$0.isKept && ChatThreadSeen.showsUnread($0) && !hidden.isHidden(roomID: $0.roomID, rootEventID: $0.rootEventID)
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
        var bundledCount: Int?
        if let rootRequest = MatrixREST.request(homeserver: client.homeserver(), path: "/_matrix/client/v3/rooms/\(room)/event/\(root)",
                                                token: session.accessToken) {
            if let answer = try? await MatrixREST.send(rootRequest),
               let event = try? JSONDecoder().decode(RootEvent.self, from: answer.data) {
                bundledCount = event.unsigned?.relations?.thread?.count
                if let time = event.origin_server_ts { ChatReads.noteEventTime(rootEventID, Self.date(time)) }
            }
        }
        var log: [ChatThreadCount.Reply] = []
        for event in body.chunk {
            guard let time = event.origin_server_ts else { continue }
            if let id = event.event_id { ChatReads.noteEventTime(id, Self.date(time)) }
            log.append(.init(senderID: event.sender, date: Self.date(time), eventID: event.event_id))
        }
        // Blocked people stay in the list, only the faces leave them out (ChatThreadFaces.shown):
        // an unblock brings them back without asking again (ios#608, ios#609). The list goes on
        // until it has three others.
        var seen: [String] = []
        let blocked = ChatKitBlocked.shared.ids
        for event in body.chunk where !seen.contains(event.sender) {
            seen.append(event.sender)
            if seen.filter({ !blocked.contains($0) }).count == ChatThreadFaces.limit { break }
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
        let total = ChatThreadCount.total(bundled: bundledCount, fetched: body.chunk.count, hasMore: body.next_batch != nil)
        return .init(senders: senders, count: total ?? body.chunk.count, log: log, isCounted: total != nil)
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
        let next_batch: String? // swiftlint:disable:this identifier_name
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

    /// An article's thread shows the article's title, one whose start post was edited the text it has now.
    func rowAppeared(_ entry: ChatThreadEntry) {
        if !entry.isKept, articleTitles[entry.rootEventID] == nil { lookUpRoot(roomID: entry.roomID, rootEventID: entry.rootEventID) }
    }

    private func lookUpRoot(roomID: String, rootEventID: String) {
        guard looking.insert("article:" + rootEventID).inserted, let session = try? client.session(),
              let request = MatrixREST.request(homeserver: client.homeserver(),
                                               path: "/_matrix/client/v3/rooms/\(MatrixREST.segment(roomID))/event/\(MatrixREST.segment(rootEventID))",
                                               token: session.accessToken) else { return }
        let number = lookups[rootEventID, default: 0] + 1
        lookups[rootEventID] = number
        Task { [weak self] in
            let answer = try? await MatrixREST.send(request)
            guard let self, lookups[rootEventID] == number else { return }
            guard let answer, answer.status == 200,
                  let json = try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any] else {
                looking.remove("article:" + rootEventID) // try again on the next rebuild
                return
            }
            let content = json["content"] as? [String: Any]
            // An edit that leaves the article out does not take it away.
            let edit = ChatPostContent.edit(json)
            let article = (edit?["de.iphoneblog.article"] ?? content?["de.iphoneblog.article"]) as? [String: Any]
            let title = article?["title"] as? String ?? ""
            let isChanged = articleTitles[rootEventID] ?? "" != title || editedRoots[rootEventID] != nil || edit != nil
            articleTitles[rootEventID] = title
            articlePublished[rootEventID] = ChatArticleTime.published(article)
            editedRoots[rootEventID] = edit.map {
                ($0["body"] as? String ?? "", $0["format"] as? String == "org.matrix.custom.html" ? $0["formatted_body"] as? String : nil)
            }
            if isChanged { rebuild() }
        }
    }

    /// The start post as it reads after its last edit; nil: not edited, not known yet, or deleted since.
    private func edited(_ root: ThreadListItemEvent, roomID: String) -> ChatPreviewText? {
        guard let edit = editedRoots[root.eventId], case let .msgLike(content)? = root.content, case .message = content.kind else { return nil }
        return preview(body: edit.body, html: edit.html, roomID: roomID)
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
            return preview(body: message.body, html: html, roomID: roomID)
        case .sticker(let body, _, _): return ChatPreviewText(text: body, mentions: [])
        case .poll(let question, _, _, _, _, _, _): return ChatPreviewText(text: question, mentions: [])
        default: return ChatPreviewText(text: "", mentions: [])
        }
    }

    private func preview(body: String, html: String?, roomID: String) -> ChatPreviewText {
        ChatPreviewText.make(body: body, html: html, ownUserID: ownUserID) { userID in
            if ChatKitDeletedAccounts.isDeleted(userID) { return ChatKitDeletedAccounts.anonName }
            if let name = people[userID]?.displayName { return name }
            lookUpPerson(userID, roomID: roomID)
            return nil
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
    let onChange: ([ThreadListUpdate]) -> Void
    init(_ onChange: @escaping ([ThreadListUpdate]) -> Void) { self.onChange = onChange }
    func onUpdate(diff: [ThreadListUpdate]) { onChange(diff) }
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
        ChatThreadsKept.shared.forget()
        ChatMissingReplies.reset()
    }

    /// The left swipe and the menu offer "Gelesen" only where the row shows something new. Asked of a thread never opened here, the raw seen check says unread, so a
    /// read-looking row offered "Gelesen" once its newest reply had loaded, and the first left
    /// swipe did nothing else (ChatThreadSeenTests).
    static func offersMarkRead(_ entry: ChatThreadEntry) -> Bool {
        isMarked(entry) || (entry.latestEventID != nil && mark(entry) != .none)
    }

    /// The row's mark: the rule's answer (ChatNews), whether you wrote in the thread or not. Until
    /// the server has answered for the room: your thread with a newer reply from someone else, or
    /// one marked "ungelesen". Nothing for a row from the device: the thread may be read since.
    static func mark(_ entry: ChatThreadEntry) -> ChatNews.Mark {
        ChatNewsStore.shared.mark(roomID: entry.roomID, root: entry.rootEventID)
            ?? (isMarked(entry) || (entry.isMine && !entry.isKept && isUnread(entry)) ? .dot : .none)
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
/// pin first, 5 at a time), "Neueste" (the rest: with a number, with a dot, then by newest message,
/// 25 at a time), "Stumm" at the end (threads muted by themselves, folded by default, 25 at a time;
/// a muted room's are not listed). A muted thread is only there, until someone means the reader in
/// it: then it stands with the others (concept "Punkt, Zahl, Stumm", 2026-12-24). Tested in AppTests (ChatThreadSectionsTests).
nonisolated enum ChatThreadSections {
    enum Kind: String, CaseIterable { case pinned, recent, muted }

    static func pageSize(_ kind: Kind) -> Int { kind == .pinned ? 5 : 25 }

    /// Only Angeheftet and Stumm fold. Folding "Neueste" left an empty screen (phlp,
    /// 2026-12-07: "Dann kann man das auch gleich sein lassen"), so it is always open.
    static func isFoldable(_ kind: Kind) -> Bool { kind != .recent }

    /// What the list says when it has no thread to show.
    enum Hint: Equatable { case noThreads, allMuted, noConnection }

    /// Nothing while more may come. `isEmpty`: no section has a thread, folded or not; `hasLeftOut`:
    /// threads of muted rooms are there and not listed. `isMissingRooms`: some rooms gave no answer,
    /// and the device knows nothing of them either (ios#596).
    static func hint(isEmpty: Bool, isComplete: Bool, hasLeftOut: Bool, isMissingRooms: Bool = false) -> Hint? {
        guard isEmpty else { return nil }
        if isMissingRooms { return .noConnection }
        guard isComplete else { return nil }
        return hasLeftOut ? .allMuted : .noThreads
    }

    /// How far up a mark brings a thread in "Neueste": the mark's own order.
    static func rank(_ mark: ChatNews.Mark) -> Int { mark.rank }

    /// `rank`: threads with something new stand above the others in "Neueste" (C17).
    static func split<T>(_ items: [T], pinRank: (T) -> Int?, isMuted: (T) -> Bool, rank: (T) -> Int = { _ in 0 },
                         lastActivity: (T) -> Date) -> [Kind: [T]] {
        var pinned: [(Int, T)] = []
        var recent: [T] = []
        var muted: [T] = []
        for item in items {
            if isMuted(item) { muted.append(item) }
            else if let rank = pinRank(item) { pinned.append((rank, item)) }
            else { recent.append(item) }
        }
        typealias Row = (rank: Int, last: Date, item: T)
        let rows: [Row] = recent.map { (item: T) -> Row in (rank: rank(item), last: lastActivity(item), item: item) }
        let newFirst: [Row] = rows.sorted { (a: Row, b: Row) -> Bool in a.rank == b.rank ? a.last > b.last : a.rank < b.rank }
        return [.pinned: pinned.sorted { $0.0 < $1.0 }.map(\.1),
                .recent: newFirst.map(\.item),
                .muted: muted.sorted { lastActivity($0) > lastActivity($1) }]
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
/// unread. Stumm / Normal / Folgen follows (ChatStepPicker). Tested in AppTests (ChatThreadMenuTests).
///
/// **The row's identity carries the menu's state** (`identity`). SwiftUI kept showing the menu of
/// an earlier state of the row (v1.0.0-rc3 and locally, ThreadsUITests.testASwipePinsAThreadOnTop):
/// a thread just pinned still offered "Anpinnen". A new identity for every state the menu shows,
/// the step included, builds the menu anew.
nonisolated enum ChatThreadMenu {
    enum Item: String, Equatable { case pin, unpin, markRead, markUnread }

    /// `canMarkUnread`: the thread shows read, and the app can flag it (ChatThreadMarks).
    static func items(canPin: Bool, isPinned: Bool, canMarkRead: Bool, canMarkUnread: Bool = false) -> [Item] {
        var items: [Item] = []
        if canPin { items.append(isPinned ? .unpin : .pin) }
        if canMarkRead { items.append(.markRead) } else if canMarkUnread { items.append(.markUnread) }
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
    @ObservedObject private var steps = ChatSteps.shared
    @ObservedObject private var marks = ChatThreadMarks.shared
    @ObservedObject private var threadNames = ChatKitThreadNames.shared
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
    /// Each section open or folded, kept on this device.
    @AppStorage("threads.section.pinned.open") private var pinnedOpen = true
    @AppStorage("threads.section.muted.open") private var mutedOpen = false
    /// How many of each section show; "Mehr anzeigen" adds a page.
    @State private var limits: [ChatThreadSections.Kind: Int] = [:]
    /// The row whose swipe action stands revealed, if any (ThreadRowSwipe).
    @State private var openSwipe: ThreadSwipeOpen?

    private var style: ChatKitStyle { ChatKitStyle.current }
    private var shown: [ChatThreadEntry] {
        model.entries.filter { entry in
            switch place(entry) {
            case .listed: model.isShown(entry)
            case .folded: true
            case .left: false
            }
        }
    }

    private func isPinnedEntry(_ entry: ChatThreadEntry) -> Bool { pins.isPinned(roomID: entry.roomID, rootEventID: entry.rootEventID) }
    /// Stumm, Normal or Folgen; nil while the account's settings are not read yet.
    private func step(_ entry: ChatThreadEntry) -> ChatSteps.ThreadStep? { steps.thread(roomID: entry.roomID, root: entry.rootEventID) }
    private func place(_ entry: ChatThreadEntry) -> ChatSteps.ListPlace { ChatThreadsListModel.place(entry) }
    /// #one's rooms only, and never a thread on Stumm: the pin went when it was muted.
    private func canPin(_ entry: ChatThreadEntry) -> Bool {
        pins.canPin(roomID: entry.roomID) && (isPinnedEntry(entry) || step(entry)?.step != .muted)
    }
    private func set(_ entry: ChatThreadEntry, to step: ChatStep) { steps.choose(step, roomID: entry.roomID, root: entry.rootEventID) }
    private func pinTitle(_ entry: ChatThreadEntry) -> String { isPinnedEntry(entry) ? ChatKitStrings.unpin : ChatKitStrings.pin }
    private func pinSymbol(_ entry: ChatThreadEntry) -> String { isPinnedEntry(entry) ? "pin.slash.fill" : "pin.fill" }
    private func canMarkRead(_ entry: ChatThreadEntry) -> Bool { ChatThreadSeen.offersMarkRead(entry) }
    private func canMarkUnread(_ entry: ChatThreadEntry) -> Bool { marks.set != nil && !ChatThreadSeen.showsUnread(entry) }

    private func togglePin(_ entry: ChatThreadEntry) async {
        await pins.toggle(roomID: entry.roomID, rootEventID: entry.rootEventID)
    }

    /// Right: pin or unpin (#one's rooms).
    private func leadingSwipe(_ entry: ChatThreadEntry) -> [ThreadSwipeAction] {
        guard canPin(entry) else { return [] }
        return [ThreadSwipeAction(id: "leading", title: pinTitle(entry), symbol: pinSymbol(entry), color: style.colors.accent) {
            Task { await togglePin(entry) }
        }]
    }

    /// Left: "Gelesen" while the thread shows something new, then the two steps it is not on. The
    /// long swipe never changes a step by accident unless the thread is read; then it mutes, or
    /// brings a muted thread back to Normal.
    private func trailingSwipe(_ entry: ChatThreadEntry) -> [ThreadSwipeAction] {
        var actions: [ThreadSwipeAction] = []
        if canMarkRead(entry) {
            actions.append(ThreadSwipeAction(id: "trailing", title: ChatKitStrings.markReadShort, symbol: "checkmark.circle",
                                             color: style.colors.accent) { model.markRead(entry) })
        }
        guard steps.actions != nil, let current = step(entry)?.step else { return actions }
        for choice in ChatStep.swipeOrder(from: current) {
            actions.append(ThreadSwipeAction(id: "step.\(choice.rawValue)", title: choice.title, symbol: choice.symbol,
                                             color: choice == .followed ? style.colors.ink3 : style.colors.ink2) { set(entry, to: choice) })
        }
        return actions
    }

    var body: some View {
        let shown = shown
        let sections = ChatThreadSections.split(shown,
                                                pinRank: { pins.rank(roomID: $0.roomID, rootEventID: $0.rootEventID) },
                                                isMuted: { place($0) == .folded },
                                                rank: { ChatThreadSections.rank(ChatThreadSeen.mark($0)) },
                                                lastActivity: \.lastActivity)
        ScrollView {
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
                section(.muted, title: ChatStep.muted.title, items: sections[.muted] ?? [], open: $mutedOpen)
                    .task(id: mutedOpen) { if mutedOpen { model.findMuted() } }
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
            if !model.hasLoaded || (shown.isEmpty && model.isLoadingMore) {
                ProgressView()
            } else {
                switch ChatThreadSections.hint(isEmpty: shown.isEmpty, isComplete: model.isComplete, hasLeftOut: !model.entries.isEmpty,
                                               isMissingRooms: model.isMissingRooms) {
                case .noThreads:
                    ContentUnavailableView(ChatKitStrings.noThreadsTitle, systemImage: "bubble.left.and.text.bubble.right",
                                           description: Text(ChatKitStrings.noThreadsText))
                case .allMuted:
                    ContentUnavailableView(ChatKitStrings.allThreadsMutedTitle, systemImage: ChatStep.muted.symbol,
                                           description: Text(ChatKitStrings.allThreadsMutedText))
                case .noConnection:
                    ContentUnavailableView(ChatKitStrings.noConnectionTitle, systemImage: "wifi.slash",
                                           description: Text(ChatKitStrings.threadsNoConnectionText))
                        .accessibilityIdentifier("threads.noConnection")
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
        .task {
            await model.start()
            await model.load(rows: ChatThreadPager.firstScreen)
        }
        // The web or another device may have pinned something since, and may do so
        // while the list is on screen (ios#461): a read of the SDK's store, no request.
        .task {
            while !Task.isCancelled {
                await pins.load()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onAppear { marks.refresh?() }
        .onScrollPhaseChange { _, phase in model.isScrolling = phase != .idle }
        .onDisappear { model.closed() }
    }

    /// One section: a header with its count (that folds it, where the section folds), its threads
    /// a page at a time, and "Mehr anzeigen" while there are more, here or on the server. An empty
    /// section shows nothing, unless its threads are only further back. The count waits until every
    /// thread is known.
    @ViewBuilder
    private func section(_ kind: ChatThreadSections.Kind, title: String, items: [ChatThreadEntry], open: Binding<Bool>,
                         first: Bool = false) -> some View {
        let hasMore = kind != .pinned && !model.isComplete
        if !items.isEmpty || (hasMore && (kind == .recent ? model.hasLoaded && !model.isLoadingMore && !model.isMissingRooms : model.hasMutedThreads)) {
            let limit = limits[kind] ?? ChatThreadSections.pageSize(kind)
            if ChatThreadSections.isFoldable(kind) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { open.wrappedValue.toggle() }
                } label: {
                    // The whole row is the target, 56 pt high, the label centred (Thorsten, 2026-12-06:
                    // "einfach höher, sodass man es leichter tappen kann").
                    HStack(spacing: 6) {
                        sectionTitle(title, count: hasMore ? nil : items.count)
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
                HStack(spacing: 6) { sectionTitle(title, count: hasMore ? nil : items.count) }
                    .padding(.leading, 4)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .padding(.top, first ? 0 : 10)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("threads.section.\(kind.rawValue)")
            }
            if open.wrappedValue {
                ForEach(items.prefix(limit)) { entry in row(entry) }
                if items.count > limit || (kind == .recent && hasMore) {
                    let isLoading = kind == .recent && model.isLoadingMore
                    Button {
                        // The rows loaded already and the next ones with one tap; what is on screen
                        // stays where it is.
                        let rows = min(items.count, limit) + ChatThreadSections.pageSize(kind)
                        limits[kind] = rows
                        if kind == .recent { Task { await model.load(rows: rows + pinnedCount) } }
                    } label: {
                        Group {
                            if isLoading { ProgressView() } else { Text(ChatKitStrings.showMore) }
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(style.colors.accent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoading)
                    .accessibilityLabel(ChatKitStrings.showMore)
                    .accessibilityIdentifier("threads.more.\(kind.rawValue)")
                }
            }
        }
    }

    private var pinnedCount: Int { model.entries.filter { isPinnedEntry($0) && place($0) == .listed }.count }

    @ViewBuilder
    private func sectionTitle(_ title: String, count: Int?) -> some View {
        Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(style.colors.ink2)
        if let count { Text("\(count)").font(.system(size: 14, weight: .semibold)).foregroundStyle(style.colors.ink3) }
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
        // A short swipe reveals the buttons, a tap on one acts; only a swipe past half the row acts
        // at once. A long press has them all; VoiceOver has them as actions.
        .threadSwipe(id: entry.id, open: $openSwipe, margin: style.metrics.page - 4,
                     leading: leadingSwipe(entry), trailing: trailingSwipe(entry))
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
                }
            }
            if steps.actions != nil {
                ChatStepPicker(thread: step(entry)) { set(entry, to: $0) }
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
        .onAppear { model.rowAppeared(entry) }
        .task(id: entry.id) {
            guard wide, let mayRename = threadNames.mayRename else { return }
            if await mayRename(entry.roomID, entry.rootEventID) { renamable.insert(entry.id) }
        }
        .accessibilityActions {
            if canPin(entry) { Button(pinTitle(entry)) { Task { await togglePin(entry) } } }
        }
        .accessibilityAction(named: Text(ChatKitStrings.markRead)) {
            model.markRead(entry)
        }
        .accessibilityAction(named: Text(ChatKitStrings.markUnread)) {
            marks.mark(roomID: entry.roomID, rootEventID: entry.rootEventID)
        }
        .accessibilityActions {
            if steps.actions != nil, let current = step(entry)?.step {
                ForEach(ChatStep.swipeOrder(from: current), id: \.self) { choice in
                    Button(choice.title) { set(entry, to: choice) }
                }
            }
        }
        .accessibilityAction(named: Text("Link teilen")) {
            if let link = link(entry) { ChatLinkShare.present(link) }
        }
        // A new row for every state its menu shows (ChatThreadMenu), its step too.
        .id(ChatThreadMenu.identity(entry.id, items: menuItems(entry)) + (step(entry).map { "|\($0.step.rawValue)\($0.throughRoom)" } ?? ""))
    }

    private func link(_ entry: ChatThreadEntry) -> URL? {
        ChatLinkShare.url(roomID: entry.roomID, alias: model.canonicalAlias(of: entry.roomID), eventID: entry.rootEventID)
    }

    private func menuItems(_ entry: ChatThreadEntry) -> [ChatThreadMenu.Item] {
        ChatThreadMenu.items(canPin: canPin(entry), isPinned: isPinnedEntry(entry),
                             canMarkRead: canMarkRead(entry), canMarkUnread: canMarkUnread(entry))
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
    @ObservedObject private var steps = ChatSteps.shared
    @ObservedObject private var blocked = ChatKitBlocked.shared
    private var isPinned: Bool { pins.isPinned(roomID: entry.roomID, rootEventID: entry.rootEventID) }
    private var step: ChatSteps.ThreadStep? { steps.thread(roomID: entry.roomID, root: entry.rootEventID) }

    /// The server's count once fetched; the SDK's thread list count can be off.
    private var replies: Int {
        let thread = activity.thread(roomID: entry.roomID, rootEventID: entry.rootEventID)
        return ChatThreadCount.replies(server: thread?.serverReplies, timeline: entry.replies, repliers: thread?.repliers.count ?? 0)
    }

    private var repliers: [TimelineItemSender] {
        let known = activity.thread(roomID: entry.roomID, rootEventID: entry.rootEventID)?.repliers ?? []
        return ChatThreadFaces.shown(known.isEmpty ? [entry.latestSender].compactMap { $0 } : known, starter: entry.rootSender,
                                     blocked: blocked.ids)
    }

    private var style: ChatKitStyle { ChatKitStyle.current }

    private var room: String { entry.isDirect ? entry.roomName : ChatKitStrings.channel(entry.roomName) }

    var body: some View {
        let name = threadNames.name(roomID: entry.roomID, rootEventID: entry.rootEventID) ?? entry.keptName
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
                       newCount: newCount ?? 0,
                       step: step?.step) {
            ForEach(repliers, id: \.id) { sender in
                ChatAvatar(sender: sender, size: style.metrics.summaryAvatar, mediaProvider: mediaProvider)
                    .overlay(ChatAvatar.shape(style.metrics.summaryAvatar).stroke(style.colors.surface, lineWidth: 1.5))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(mark != .none ? [.isButton, .updatesFrequently] : .isButton)
        .accessibilityValue([ChatThreadFaces.spoken(repliers), isPinned ? ChatKitStrings.pinned : nil,
                             ChatStepSign.spoken(step?.step, throughRoom: step?.throughRoom == true)].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier(name == nil ? "thread.unnamed" : "thread.name")
        .onAppear { activity.loadRepliers(roomID: entry.roomID, rootEventID: entry.rootEventID, hint: entry.replies) }
        // A reply arriving while the list is open: fetch again, so "N neu" follows.
        .onChange(of: entry.replies) { _, count in
            activity.loadRepliers(roomID: entry.roomID, rootEventID: entry.rootEventID, hint: count)
        }
        .onChange(of: blocked.ids) {
            activity.loadRepliers(roomID: entry.roomID, rootEventID: entry.rootEventID, hint: entry.replies)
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
