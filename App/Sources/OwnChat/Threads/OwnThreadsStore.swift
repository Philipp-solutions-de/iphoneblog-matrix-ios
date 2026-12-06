// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
//
// The threads you take part in, for #two and "Für dich": every thread across the joined
// channels that you started, wrote the latest reply in, or wrote in at all (the server's
// `include=participated`), newest activity first, with unread state kept on this device.
//
// Our own code, no Element types: the SDK's per-room ThreadListService gives the threads and
// keeps them live; the server's thread API says which ones you wrote in. The rules and the
// storage key are the same as the Element-side list (ChatThreadsList.swift in the Element shim),
// so a thread read in tab "one" is read in "two" too.

import Combine
import Foundation
import MatrixRustSDK
import os

// MARK: - Plain data

/// One thread as the SDK reports it, in plain values. The store makes these from the SDK's
/// `ThreadListItem`; tests make them by hand.
struct OwnThreadSource: Equatable {
    struct Event: Equatable {
        let eventID: String
        let senderID: String
        let senderName: String?
        let isOwn: Bool
        let time: Date
        let preview: OwnThreadPreview
    }

    let roomID: String
    let roomName: String
    let isDirect: Bool
    let root: Event
    let latest: Event?
    let replies: Int
}

/// A thread you take part in, as the list shows it.
struct OwnThreadEntry: Identifiable, Equatable {
    var id: String { OwnThreadsStore.key(roomID, rootEventID) }
    let roomID: String
    let roomName: String
    let isDirect: Bool
    let rootEventID: String
    let rootSenderID: String
    let rootSenderName: String?
    let root: OwnThreadPreview
    /// The SDK's count; the server's count may follow (`OwnThreadsStore.replies(for:)`).
    let replies: Int
    let latestSenderID: String?
    let latestSenderName: String?
    let latest: OwnThreadPreview?
    let latestIsOwn: Bool
    /// The newest message in the thread, root or reply.
    let lastActivity: Date
    /// You wrote in it (its start post or a reply). The list also shows every named thread;
    /// "Für dich" and the unread count only yours, as in tab "one".
    var isMine = true
}

/// What every thread in the joined rooms carries, involved or not: for thread summaries.
struct OwnThreadSummary: Equatable {
    var replies: Int
    var lastReply: Date?
    var latestIsOwn: Bool
    /// Distinct repliers known: 1 from the SDK's latest reply, up to 3 once the server answered.
    var repliers: Int
    /// The server's reply count, once fetched; the SDK's count can be off.
    var serverReplies: Int?
}

// MARK: - Seen on this device

/// When you last opened each thread, on this device. A thread with a newer reply from someone
/// else counts as unread. Same key and format as the Element-side list ("chatkit.threadSeen",
/// `roomID|rootEventID` → seconds since 1970), so both tabs share the read state.
struct OwnThreadSeen {
    static let storageKey = "chatkit.threadSeen"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var all: [String: Double] { defaults.dictionary(forKey: Self.storageKey) as? [String: Double] ?? [:] }

    func markSeen(roomID: String, rootEventID: String, at date: Date = .now) {
        var all = all
        all[OwnThreadsStore.key(roomID, rootEventID)] = date.timeIntervalSince1970
        defaults.set(all, forKey: Self.storageKey)
    }

    func isUnread(key: String, lastActivity: Date) -> Bool {
        guard let seen = all[key] else { return true }
        return lastActivity.timeIntervalSince1970 > seen
    }

    /// Unread: a thread of yours where someone else wrote the latest reply, after you last
    /// opened it here. A named thread you never wrote in is never unread.
    func isUnread(_ entry: OwnThreadEntry) -> Bool {
        guard entry.isMine, !entry.latestIsOwn, entry.replies > 0 else { return false }
        return isUnread(key: entry.id, lastActivity: entry.lastActivity)
    }
}

// MARK: - Store

@MainActor
final class OwnThreadsStore: ObservableObject {
    /// Your threads, newest activity first.
    @Published private(set) var entries: [OwnThreadEntry] = []
    @Published private(set) var hasLoaded = false
    /// Your threads with news; the Threads row's count.
    @Published private(set) var unreadCount = 0
    /// Every thread of the joined rooms by `roomID|rootEventID`.
    @Published private(set) var summaries: [String: OwnThreadSummary] = [:]
    /// Thread names (de.iphoneblog.thread.name) by `roomID|rootEventID`. A thread named later
    /// joins the list.
    @Published var names: [String: String] = [:] {
        didSet { if names != oldValue { rebuild() } }
    }
    /// The accounts the chat server lists as bots.
    @Published var bots: Set<String> = []
    /// Accounts their owners deleted (DeletedAccounts): "Gelöschtes Konto", and their erased
    /// messages read "Account wurde gelöscht".
    @Published var deleted: Set<String> = [] {
        didSet { if deleted != oldValue { rebuild() } }
    }
    /// `entries` for the app's own lists ("Für dich"), with server counts and unread state.
    @Published private(set) var involved: [InvolvedThread] = []

    let seen: OwnThreadSeen
    private let client: Client?
    private let ownUserID: String
    private var services: [String: (service: ThreadListService, handle: TaskHandle)] = [:]
    private var sources: [String: [OwnThreadSource]] = [:]
    private var itemsByRoom: [String: [ThreadListItem]] = [:]
    private var roomInfo: [String: (name: String, isDirect: Bool)] = [:]
    /// Root event IDs of threads you wrote in, per room, from the server.
    private var participated: [String: Set<String>] = [:]
    /// Names the SDK's thread list does not carry yet (lazy-loaded members), looked up once.
    private var people: [String: String] = [:]
    /// Article roots show the article's title (`de.iphoneblog.article.title`; "" when none).
    private var articleTitles: [String: String] = [:]
    private var looking: Set<String> = []
    /// The reply count asked of the server, per thread, at the SDK count it was asked for.
    private var countFetched: [String: Int] = [:]
    private var watches = Set<AnyCancellable>()
    private static let log = Logger(subsystem: "de.iphoneblog", category: "OwnThreads")

    init(client: Client?, ownUserID: String, defaults: UserDefaults = .standard) {
        self.client = client
        self.ownUserID = ownUserID
        seen = OwnThreadSeen(defaults: defaults)
        // The other tab's thread screen marks threads seen through the same key: recount then.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.publish() }
            .store(in: &watches)
    }

    deinit {
        for entry in services.values { entry.handle.cancel() }
    }

    nonisolated static func key(_ roomID: String, _ rootEventID: String) -> String { "\(roomID)|\(rootEventID)" }

    /// Loads the threads of every joined room and keeps them live. Safe to call again.
    func start() async {
        guard let client else { return }
        for room in client.rooms() where room.membership() == .joined {
            let roomID = room.id()
            roomInfo[roomID] = (room.displayName() ?? roomID, await room.isDirect())
            if services[roomID] == nil {
                let service = room.threadListService()
                let handle = service.subscribeToItemsUpdates(listener: OwnThreadItemsListener { [weak self] in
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

    // MARK: Reading

    func name(roomID: String, rootEventID: String) -> String? { names[Self.key(roomID, rootEventID)] }
    func isBot(_ userID: String) -> Bool { bots.contains(userID) }
    func isUnread(_ entry: OwnThreadEntry) -> Bool { seen.isUnread(entry) }

    /// The count a thread row shows: the server's once fetched, else the SDK's; never fewer than
    /// the repliers known, so "Noch keine Antworten" shows only for a thread without any.
    func replies(for entry: OwnThreadEntry) -> Int {
        let summary = summaries[entry.id]
        return Self.replies(server: summary?.serverReplies, timeline: entry.replies, repliers: summary?.repliers ?? 0)
    }

    nonisolated static func replies(server: Int?, timeline: Int, repliers: Int) -> Int {
        max(server ?? timeline, repliers)
    }

    // MARK: Writing

    /// A thread was opened (or "Alle gelesen"): its replies are seen now, on this device.
    func markSeen(roomID: String, rootEventID: String) {
        seen.markSeen(roomID: roomID, rootEventID: rootEventID)
        publish()
    }

    /// Asks the server for a thread's reply count when the SDK's count changed since last time.
    /// A visible row calls it, as in tab "one".
    func loadReplyCount(roomID: String, rootEventID: String, hint: Int) {
        let key = Self.key(roomID, rootEventID)
        guard countFetched[key] != hint, client != nil else { return }
        countFetched[key] = hint
        Task {
            guard let result = await serverCount(roomID: roomID, rootEventID: rootEventID) else {
                countFetched[key] = nil // try again when the row next appears
                return
            }
            var summary = summaries[key] ?? OwnThreadSummary(replies: result.count, lastReply: nil, latestIsOwn: false, repliers: 0)
            if result.repliers > 0 { summary.repliers = result.repliers }
            summary.serverReplies = result.count
            summaries[key] = summary
            publish()
        }
    }

    // MARK: Building the list (pure, tested)

    /// The list's threads among `sources`, newest activity first: yours, and every named one
    /// (`named`, by `roomID|rootEventID`). A thread is yours if you started it, wrote its latest
    /// reply, or the server lists you as a participant. Direct messages stay out (no DMs in this
    /// app, Thorsten 2026-11-16). An article root reads as its title.
    nonisolated static func entries(from sources: [OwnThreadSource], participated: [String: Set<String>],
                                    articleTitles: [String: String] = [:], named: Set<String> = []) -> [OwnThreadEntry] {
        var result: [OwnThreadEntry] = []
        for source in sources where !source.isDirect {
            let root = source.root
            let mine = participated[source.roomID] ?? []
            let isMine = root.isOwn || source.latest?.isOwn == true || mine.contains(root.eventID)
            guard isMine || named.contains(key(source.roomID, root.eventID)) else { continue }
            let latest = source.latest
            let title = articleTitles[root.eventID].flatMap { $0.isEmpty ? nil : $0 }
            result.append(OwnThreadEntry(roomID: source.roomID, roomName: source.roomName, isDirect: source.isDirect,
                                         rootEventID: root.eventID, rootSenderID: root.senderID,
                                         rootSenderName: root.senderName,
                                         root: title.map { OwnThreadPreview(text: $0, mentions: []) } ?? root.preview,
                                         replies: source.replies,
                                         latestSenderID: latest?.senderID, latestSenderName: latest?.senderName,
                                         latest: latest?.preview, latestIsOwn: latest?.isOwn ?? root.isOwn,
                                         lastActivity: latest?.time ?? root.time, isMine: isMine))
        }
        return result.sorted { $0.lastActivity > $1.lastActivity }
    }

    /// Summaries for every thread of `sources`, direct rooms included (their timelines show them).
    nonisolated static func summaries(from sources: [OwnThreadSource]) -> [String: OwnThreadSummary] {
        var result: [String: OwnThreadSummary] = [:]
        for source in sources {
            result[key(source.roomID, source.root.eventID)] = OwnThreadSummary(
                replies: source.replies, lastReply: source.latest?.time, latestIsOwn: source.latest?.isOwn ?? false,
                repliers: source.latest == nil ? 0 : 1)
        }
        return result
    }

    /// Hands sources to the store directly (tests; a store without a client).
    func apply(_ sources: [OwnThreadSource], participated: [String: Set<String>]) {
        self.sources = Dictionary(grouping: sources, by: \.roomID)
        self.participated = participated
        hasLoaded = true
        rebuildFromSources()
    }

    // MARK: Internals

    private func reload(roomID: String) {
        itemsByRoom[roomID] = services[roomID]?.service.items() ?? []
        rebuild()
    }

    /// SDK items → sources → entries.
    private func rebuild() {
        guard client != nil else { return rebuildFromSources() }
        var all: [String: [OwnThreadSource]] = [:]
        for (roomID, items) in itemsByRoom {
            let info = roomInfo[roomID] ?? (roomID, false)
            all[roomID] = items.map { item in
                OwnThreadSource(roomID: roomID, roomName: info.name, isDirect: info.isDirect,
                                root: event(item.rootEvent, roomID: roomID),
                                latest: item.latestEvent.map { event($0, roomID: roomID) },
                                replies: Int(item.numReplies))
            }
        }
        sources = all
        rebuildFromSources()
    }

    private func rebuildFromSources() {
        let flat = sources.values.flatMap { $0 }
        let newEntries = Self.entries(from: flat, participated: participated, articleTitles: articleTitles,
                                      named: Set(names.keys))
        var newSummaries = Self.summaries(from: flat)
        for (key, old) in summaries where newSummaries[key] != nil {
            // Keep what the server said until it is asked again.
            newSummaries[key]?.serverReplies = old.serverReplies
            if old.serverReplies != nil { newSummaries[key]?.repliers = old.repliers }
        }
        if newSummaries != summaries { summaries = newSummaries }
        if newEntries != entries { entries = newEntries }
        if client != nil {
            for entry in entries where articleTitles[entry.rootEventID] == nil {
                lookUpArticle(roomID: entry.roomID, rootEventID: entry.rootEventID)
            }
        }
        publish()
    }

    /// Recounts unread and remakes `involved`.
    private func publish() {
        let unread = entries.filter(seen.isUnread).count
        if unread != unreadCount { unreadCount = unread }
        // Only the threads you wrote in: the list's named others are not "Für dich".
        let new = entries.filter(\.isMine).map { entry in
            InvolvedThread(roomID: entry.roomID, roomName: entry.roomName, rootEventID: entry.rootEventID,
                           rootText: entry.root.text, rootSenderID: entry.rootSenderID, rootSenderName: entry.rootSenderName,
                           replies: Self.replies(server: summaries[entry.id]?.serverReplies, timeline: entry.replies, repliers: 0),
                           latestSenderID: entry.latestSenderID, latestSenderName: entry.latestSenderName,
                           latestText: entry.latest?.text, lastActivity: entry.lastActivity, isUnread: seen.isUnread(entry))
        }
        if new != involved { involved = new }
    }

    private func event(_ event: ThreadListItemEvent, roomID: String) -> OwnThreadSource.Event {
        OwnThreadSource.Event(eventID: event.eventId, senderID: event.sender, senderName: senderName(event, roomID: roomID),
                              isOwn: event.isOwn, time: Date(timeIntervalSince1970: TimeInterval(event.timestamp) / 1000),
                              preview: Self.isErased(event.content, sender: event.sender, deleted: deleted)
                                  ? OwnThreadPreview(text: DeletedAccounts.placeholder, mentions: [])
                                  : preview(event.content, roomID: roomID))
    }

    /// A redacted message of a deleted account. The SDK gives a list item no redaction reason;
    /// the bot redacts such an account's messages only when it erases them.
    nonisolated static func isErased(_ content: TimelineItemContent?, sender: String, deleted: Set<String>) -> Bool {
        guard deleted.contains(sender), case let .msgLike(like)? = content, case .redacted = like.kind else { return false }
        return true
    }

    /// The SDK's profile name when it has one, else what was looked up (and a lookup started).
    private func senderName(_ event: ThreadListItemEvent, roomID: String) -> String? {
        if deleted.contains(event.sender) { return DeletedAccounts.anonName }
        if case let .ready(displayName, _, _, _, _) = event.senderProfile, let displayName { return displayName }
        if let known = people[event.sender] { return known }
        lookUpPerson(event.sender, roomID: roomID)
        return nil
    }

    /// The message as the list shows it: formatted_body first, mentions as "@Name".
    private func preview(_ content: TimelineItemContent?, roomID: String) -> OwnThreadPreview {
        guard case let .msgLike(content)? = content else { return OwnThreadPreview(text: "", mentions: []) }
        switch content.kind {
        case .message(let message):
            var html: String?
            switch message.msgType {
            case .text(let text): html = text.formatted?.body
            case .notice(let notice): html = notice.formatted?.body
            case .emote(let emote): html = emote.formatted?.body
            default: break
            }
            return OwnThreadPreview.make(body: message.body, html: html, ownUserID: ownUserID) { userID in
                if deleted.contains(userID) { return DeletedAccounts.anonName }
                if let name = people[userID] { return name }
                lookUpPerson(userID, roomID: roomID)
                return nil
            }
        case .sticker(let body, _, _): return OwnThreadPreview(text: body, mentions: [])
        case .poll(let question, _, _, _, _, _, _): return OwnThreadPreview(text: question, mentions: [])
        default: return OwnThreadPreview(text: "", mentions: [])
        }
    }

    private func lookUpPerson(_ userID: String, roomID: String) {
        guard let client, looking.insert("person:" + userID).inserted else { return }
        Task { [weak self] in
            var name: String?
            if let room = try? client.getRoom(roomId: roomID), let member = try? await room.member(userId: userID) {
                name = member.displayName
            }
            if name == nil { name = (try? await client.getProfile(userId: userID))?.displayName }
            guard let self, let name, !name.isEmpty else { return }
            people[userID] = name
            rebuild()
        }
    }

    // MARK: Server calls

    private func request(_ path: String) -> URLRequest? {
        guard let client, let session = try? client.session(),
              let url = URL(string: client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private static func encode(_ id: String) -> String? {
        id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))
    }

    /// The server's list of threads you took part in for one room (MSC3856, Matrix 1.4).
    private func loadParticipated(roomID: String) async {
        guard let room = Self.encode(roomID),
              let request = request("/_matrix/client/v1/rooms/\(room)/threads?include=participated&limit=100") else { return }
        struct Response: Decodable {
            struct Event: Decodable { let event_id: String } // swiftlint:disable:this identifier_name
            let chunk: [Event]
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                Self.log.error("threads of \(roomID, privacy: .public): \((response as? HTTPURLResponse)?.statusCode ?? 0)")
                return
            }
            participated[roomID] = Set(try JSONDecoder().decode(Response.self, from: data).chunk.map(\.event_id))
            rebuild()
        } catch {
            Self.log.error("threads of \(roomID, privacy: .public) failed: \(error, privacy: .public)")
        }
    }

    /// The server's reply count (the root's bundled thread relation) and up to three distinct
    /// newest repliers, counted.
    private func serverCount(roomID: String, rootEventID: String) async -> (count: Int, repliers: Int)? {
        guard let room = Self.encode(roomID), let root = Self.encode(rootEventID),
              let relations = request("/_matrix/client/v1/rooms/\(room)/relations/\(root)/m.thread?limit=100&dir=b"),
              let (data, response) = try? await URLSession.shared.data(for: relations),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chunk = body["chunk"] as? [[String: Any]] else { return nil }
        var count = chunk.count
        if let rootRequest = request("/_matrix/client/v3/rooms/\(room)/event/\(root)"),
           let (data, _) = try? await URLSession.shared.data(for: rootRequest),
           let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let bundled = ((event["unsigned"] as? [String: Any])?["m.relations"] as? [String: Any])?["m.thread"] as? [String: Any],
           let total = bundled["count"] as? Int {
            count = total
        }
        var senders: [String] = []
        for event in chunk {
            guard let sender = event["sender"] as? String, !senders.contains(sender) else { continue }
            senders.append(sender)
            if senders.count == 3 { break }
        }
        return (count, senders.count)
    }

    private func lookUpArticle(roomID: String, rootEventID: String) {
        guard looking.insert("article:" + rootEventID).inserted, let room = Self.encode(roomID), let root = Self.encode(rootEventID),
              let request = request("/_matrix/client/v3/rooms/\(room)/event/\(root)") else { return }
        Task { [weak self] in
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                self?.looking.remove("article:" + rootEventID) // try again on the next rebuild
                return
            }
            let content = json["content"] as? [String: Any]
            let title = (content?["de.iphoneblog.article"] as? [String: Any])?["title"] as? String ?? ""
            self?.articleTitles[rootEventID] = title
            if !title.isEmpty { self?.rebuildFromSources() }
        }
    }
}

private final class OwnThreadItemsListener: ThreadListEntriesListener, @unchecked Sendable {
    let onChange: () -> Void
    init(_ onChange: @escaping () -> Void) { self.onChange = onChange }
    func onUpdate(diff: [ThreadListUpdate]) { onChange() }
}

#endif
