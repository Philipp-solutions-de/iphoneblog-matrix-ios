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
    }

    static let shared = ChatThreadActivity()

    @Published private(set) var threads: [String: Thread] = [:]
    /// Threads you take part in that have news for you; the Threads row's count.
    @Published private(set) var unreadInvolved = 0
    /// Fetches the newest repliers of one thread (room, root) from the server.
    /// Nil when the server did not answer: then nothing changes (a failed fetch once stored 0,
    /// and the row read "Noch keine Antworten" under three repliers, Thorsten 2026-11-17).
    var fetchRepliers: ((String, String) async -> (senders: [TimelineItemSender], count: Int)?)?
    private var fetched: [String: Int] = [:]

    static func key(_ roomID: String, _ rootEventID: String) -> String { "\(roomID)|\(rootEventID)" }

    func thread(roomID: String, rootEventID: String) -> Thread? { threads[Self.key(roomID, rootEventID)] }

    func isUnread(roomID: String, rootEventID: String) -> Bool {
        guard let thread = thread(roomID: roomID, rootEventID: rootEventID), let last = thread.lastReply,
              !thread.latestIsOwn else { return false }
        return ChatThreadSeen.isUnread(key: Self.key(roomID, rootEventID), lastActivity: last)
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
        }
        if merged != threads { threads = merged }
        if unreadInvolved != self.unreadInvolved { self.unreadInvolved = unreadInvolved }
    }

    /// Called by a visible thread row: loads its repliers when the count changed since last time.
    /// `hint` is the timeline's own count; a change in it means a new reply to fetch.
    func loadRepliers(roomID: String, rootEventID: String, hint: Int) {
        let key = Self.key(roomID, rootEventID)
        guard fetched[key] != hint, let fetchRepliers else { return }
        fetched[key] = hint
        Task {
            guard let result = await fetchRepliers(roomID, rootEventID) else {
                fetched[key] = nil // try again when the row next appears
                return
            }
            var thread = threads[key] ?? Thread(replies: result.count, lastReply: nil, latestIsOwn: false)
            if !result.senders.isEmpty { thread.repliers = result.senders }
            thread.serverReplies = result.count
            threads[key] = thread
        }
    }

    /// A thread was opened: its replies are seen now.
    func markSeen(roomID: String, rootEventID: String) {
        ChatThreadSeen.markSeen(roomID: roomID, rootEventID: rootEventID)
        let count = involved.filter { ChatThreadSeen.isUnread(key: $0.key, lastActivity: $0.value) }.count
        if count != unreadInvolved { unreadInvolved = count }
        objectWillChange.send()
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
    private var pinsWatch: AnyCancellable?

    init(client: Client, ownUserID: String) {
        self.client = client
        self.ownUserID = ownUserID
        ChatThreadPins.shared.attach(client)
        // A pin moves its thread to the top, and keeps it in the list (ChatThreadPins).
        pinsWatch = ChatThreadPins.shared.$list.removeDuplicates().map { _ in () }
            .merge(with: ChatThreadPins.shared.$pinnableRooms.removeDuplicates().map { _ in () })
            .dropFirst(2)
            .sink { [weak self] _ in Task { @MainActor in self?.rebuild() } }
        // A thread named later joins the list.
        namesWatch = ChatKitThreadNames.shared.$names.dropFirst().removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.rebuild() } }
    }

    deinit {
        for entry in services.values { entry.handle.cancel() }
    }

    /// Loads the threads of every joined room and keeps them live. Safe to call again.
    /// "Gelesen" from a swipe: seen here, and a threaded read receipt on the newest reply, so the
    /// web and the other devices see it read too.
    func markRead(_ entry: ChatThreadEntry) async {
        ChatThreadActivity.shared.markSeen(roomID: entry.roomID, rootEventID: entry.rootEventID)
        objectWillChange.send()
        let eventID = entry.latestEventID ?? entry.rootEventID
        guard let session = try? client.session(),
              let room = entry.roomID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "!:"))),
              let event = eventID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "$:"))),
              let url = URL(string: "\(client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/")))/_matrix/client/v3/rooms/\(room)/receipt/m.read/\(event)") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["thread_id": entry.rootEventID])
        _ = try? await URLSession.shared.data(for: request)
    }

    func start() async {
        Task { await ChatThreadPins.shared.load() }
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
                // does a pinned one (Kyrios, 2026-12-05).
                let isMine = root.isOwn || item.latestEvent?.isOwn == true || mine.contains(root.eventId)
                guard isMine || ChatKitThreadNames.shared.name(roomID: roomID, rootEventID: root.eventId) != nil
                    || ChatThreadPins.shared.isPinned(roomID: roomID, rootEventID: root.eventId) else { continue }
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
        let unread = entries.filter { $0.isMine && ChatThreadSeen.isUnread($0) }
        ChatThreadActivity.shared.update(activity, unreadInvolved: unread.count,
                                         involved: Dictionary(unread.map { ($0.id, $0.lastActivity) }, uniquingKeysWith: { a, _ in a }))
    }

    /// The newest distinct repliers of a thread, at most three, from the server's thread relations.
    func repliers(roomID: String, rootEventID: String) async -> (senders: [TimelineItemSender], count: Int)? {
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
               let event = try? JSONDecoder().decode(RootEvent.self, from: data),
               let bundled = event.unsigned?.relations?.thread?.count {
                count = bundled
            }
        }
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
        return (senders, count)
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
    }

    private struct RelationsResponse: Decodable {
        struct Event: Decodable { let sender: String }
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

// MARK: - Seen on this device

/// When you last opened each thread, kept on this device. A thread with a newer reply from
/// someone else counts as unread.
enum ChatThreadSeen {
    private static let key = "chatkit.threadSeen"

    static func markSeen(roomID: String, rootEventID: String, at date: Date = .now) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        all["\(roomID)|\(rootEventID)"] = date.timeIntervalSince1970
        UserDefaults.standard.set(all, forKey: key)
    }

    static func isUnread(_ entry: ChatThreadEntry) -> Bool {
        guard !entry.latestIsOwn, entry.replies > 0 else { return false }
        return isUnread(key: entry.id, lastActivity: entry.lastActivity)
    }

    static func isUnread(key entryKey: String, lastActivity: Date) -> Bool {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        guard let seen = all[entryKey] else { return true }
        return lastActivity.timeIntervalSince1970 > seen
    }
}

// MARK: - View

struct ChatThreadsListView: View {
    @StateObject var model: ChatThreadsListModel
    @ObservedObject private var pins = ChatThreadPins.shared
    let mediaProvider: MediaProviderProtocol?
    let open: (ChatThreadEntry) -> Void

    private var style: ChatKitStyle { ChatKitStyle.current }

    private func isPinnedEntry(_ entry: ChatThreadEntry) -> Bool { pins.isPinned(roomID: entry.roomID, rootEventID: entry.rootEventID) }
    private func pinTitle(_ entry: ChatThreadEntry) -> String { isPinnedEntry(entry) ? ChatKitStrings.unpin : ChatKitStrings.pin }
    private func pinSymbol(_ entry: ChatThreadEntry) -> String { isPinnedEntry(entry) ? "pin.slash.fill" : "pin.fill" }
    private func canMarkRead(_ entry: ChatThreadEntry) -> Bool {
        entry.latestEventID != nil && ChatThreadSeen.isUnread(key: entry.id, lastActivity: entry.lastActivity)
    }
    /// The last pinned thread, with others after it: the divider goes under it.
    private func isLastPinned(_ entry: ChatThreadEntry) -> Bool {
        guard isPinnedEntry(entry), let index = model.entries.firstIndex(of: entry), index + 1 < model.entries.count else { return false }
        return !isPinnedEntry(model.entries[index + 1])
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
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.entries) { entry in
                    Button {
                        ChatThreadSeen.markSeen(roomID: entry.roomID, rootEventID: entry.rootEventID)
                        open(entry)
                    } label: {
                        ChatThreadRow(entry: entry, isUnread: entry.isMine && ChatThreadSeen.isUnread(entry), mediaProvider: mediaProvider)
                    }
                    .buttonStyle(.plain)
                    // Kyrios, 2026-12-05 (twice): a swipe in either direction, plainly visible, and
                    // the same in a long press. Right: pin or unpin. Left: "Gelesen" while the
                    // thread is unread, else pin or unpin as well. VoiceOver has them as actions.
                    .messageSwipe(isEnabled: { pins.canPin(roomID: entry.roomID) },
                                  bands: (leading: style.colors.accent, trailing: canMarkRead(entry) ? style.colors.ink2 : style.colors.accent),
                                  labelWidth: 96) {
                        swipeLabel(pinTitle(entry), symbol: pinSymbol(entry))
                    } trailing: {
                        canMarkRead(entry) ? swipeLabel(ChatKitStrings.markReadShort, symbol: "checkmark.circle")
                                           : swipeLabel(pinTitle(entry), symbol: pinSymbol(entry))
                    } swipedRight: {
                        Task { await pins.toggle(roomID: entry.roomID, rootEventID: entry.rootEventID) }
                    } swipedLeft: {
                        if canMarkRead(entry) { Task { await model.markRead(entry) } }
                        else { Task { await pins.toggle(roomID: entry.roomID, rootEventID: entry.rootEventID) } }
                    }
                    .contextMenu {
                        if pins.canPin(roomID: entry.roomID) {
                            Button { Task { await pins.toggle(roomID: entry.roomID, rootEventID: entry.rootEventID) } } label: {
                                Label(pinTitle(entry), systemImage: pinSymbol(entry))
                            }
                        }
                        if canMarkRead(entry) {
                            Button { Task { await model.markRead(entry) } } label: {
                                Label(ChatKitStrings.markRead, systemImage: "checkmark.circle")
                            }
                        }
                    }
                    .accessibilityAction(named: Text(pinTitle(entry))) {
                        Task { await pins.toggle(roomID: entry.roomID, rootEventID: entry.rootEventID) }
                    }
                    .accessibilityAction(named: Text(ChatKitStrings.markRead)) {
                        Task { await model.markRead(entry) }
                    }
                    if isLastPinned(entry) {
                        // A quiet line between the pinned threads and the rest (Kyrios, 2026-12-05).
                        Rectangle().fill(style.colors.ink3.opacity(0.35)).frame(height: 2)
                            .accessibilityIdentifier("threads.pinnedDivider")
                    } else {
                    Rectangle().fill(style.colors.line).frame(height: 1)
                        .padding(.leading, style.metrics.page + style.metrics.avatar + style.metrics.avatarGap)
                    }
                }
            }
        }
        .background(style.colors.background)
        .overlay {
            if !model.hasLoaded {
                ProgressView()
            } else if model.entries.isEmpty {
                ContentUnavailableView(ChatKitStrings.noThreadsTitle, systemImage: "bubble.left.and.text.bubble.right",
                                       description: Text(ChatKitStrings.noThreadsText))
            }
        }
        .task { await model.start() }
        // The web or another device may have pinned something since.
        .onAppear { Task { await pins.load() } }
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

/// One thread: where it is, who started it with what (a named thread: its name instead of who
/// started it), how many replies and who wrote last.
struct ChatThreadRow: View {
    let entry: ChatThreadEntry
    let isUnread: Bool
    let mediaProvider: MediaProviderProtocol?
    @ObservedObject private var activity = ChatThreadActivity.shared
    @ObservedObject private var threadNames = ChatKitThreadNames.shared
    @ObservedObject private var pins = ChatThreadPins.shared
    private var isPinned: Bool { pins.isPinned(roomID: entry.roomID, rootEventID: entry.rootEventID) }

    /// The server's count once fetched; the SDK's thread list count can be off.
    private var replies: Int {
        let thread = activity.thread(roomID: entry.roomID, rootEventID: entry.rootEventID)
        return ChatThreadCount.replies(server: thread?.serverReplies, timeline: entry.replies, repliers: thread?.repliers.count ?? 0)
    }

    private var style: ChatKitStyle { ChatKitStyle.current }

    var body: some View {
        HStack(alignment: .top, spacing: style.metrics.avatarGap) {
            ChatAvatar(sender: entry.rootSender, size: style.metrics.avatar, mediaProvider: mediaProvider)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(style.colors.accent)
                            .accessibilityHidden(true)
                    }
                    Text(entry.isDirect ? entry.roomName : ChatKitStrings.channel(entry.roomName))
                        .font(style.fonts.time.weight(.semibold))
                        .foregroundStyle(style.colors.ink3)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(entry.lastActivity.formatted(.relative(presentation: .named)))
                        .font(style.fonts.time)
                        .foregroundStyle(style.colors.ink3)
                    if isUnread {
                        Circle().fill(style.colors.highlight).frame(width: 9, height: 9)
                    }
                }
                let name = threadNames.name(roomID: entry.roomID, rootEventID: entry.rootEventID)
                // Who started it only for an unnamed thread: a named one has its name as title and
                // just the channel above it (Thorsten, 2026-12-04).
                if name == nil {
                    Text(entry.rootSender.displayName ?? entry.rootSender.id)
                        .font(style.fonts.senderName)
                        .foregroundStyle(style.colors.ink)
                        .accessibilityIdentifier("thread.author")
                }
                if let name {
                    // A named thread: the name is its title, the start post one line below.
                    Text(name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(style.colors.ink)
                        .lineLimit(2)
                        .accessibilityIdentifier("thread.name")
                    entry.root.pillText(font: style.fonts.threadPreview)
                        .textRenderer(ChatPreviewPill.Renderer(mine: style.colors.highlightSoft, others: style.colors.accentSoft))
                        .font(style.fonts.threadPreview)
                        .foregroundStyle(style.colors.ink3)
                        .lineLimit(1)
                } else {
                    entry.root.pillText(font: .body)
                        .textRenderer(ChatPreviewPill.Renderer(mine: style.colors.highlightSoft, others: style.colors.accentSoft))
                        .foregroundStyle(style.colors.ink)
                        .fontWeight(isUnread ? .semibold : .regular)
                        .lineLimit(2)
                }
                HStack(spacing: 6) {
                    Text(ChatKitStrings.replies(replies))
                        .font(style.fonts.threadSummary)
                        .foregroundStyle(style.colors.accent)
                    if let latest = entry.latestSender, let text = entry.latest {
                        Text("· \(latest.displayName ?? latest.id): \(text.pillText(font: style.fonts.threadPreview))")
                            .textRenderer(ChatPreviewPill.Renderer(mine: style.colors.highlightSoft, others: style.colors.accentSoft))
                            .font(style.fonts.threadPreview)
                            .foregroundStyle(style.colors.ink3)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, style.metrics.page)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isUnread ? [.isButton, .updatesFrequently] : .isButton)
        .accessibilityValue(isPinned ? ChatKitStrings.pinned : "")
        .onAppear { activity.loadRepliers(roomID: entry.roomID, rootEventID: entry.rootEventID, hint: entry.replies) }
    }
}
