import Combine
import Foundation
import IBChatKit
import MatrixRustSDK
import OSLog
import UIKit

/// Für dich's notifications (ios#413, rules v2 of 2026-12-15): every message the account's push
/// rules made a notification, newest first, from the server's list (`GET /notifications`, not
/// only highlights): mentions and replies, every message of a room on "Alle", the replies in a
/// followed thread, new articles; nothing of a room on "Aus". The server keeps it across devices.
/// Unread = not covered by this account's receipts (ReadState, #412). The type keeps its old name:
/// a highlight is still a mention (`highlight`).
@MainActor
final class MentionsModel: ObservableObject {
    struct Mention: Identifiable, Equatable {
        enum Place: Equatable {
            /// A #one room, by its name; `threadRoot` when it was said in a thread.
            case channel(roomID: String, threadRoot: String?, name: String?)
            /// The discussion under an article.
            case discussion(rootEventID: String, title: String?)
            /// Anywhere else the account is joined.
            case room(roomID: String, name: String?)
        }

        let id: String
        /// The room it was said in, whatever the place.
        let roomID: String
        let place: Place
        let senderID: String
        var senderName: String
        let body: String
        /// The mentions in `body` ("@Name"), highlighted in the preview as in the room.
        var mentioned: [String] = []
        let date: Date
        /// The thread it was said in, if any.
        let threadRoot: String?
        /// No receipt of this account at or after it ("read up to here", Thorsten's decision A,
        /// 2026-11-17), as `ReadState` knows it (ios#412).
        var unread: Bool
        /// A mention of me or a reply to me (the push rule's highlight tweak); else a message of a
        /// room on "Alle", a reply in a followed thread, a new article.
        var highlight = true
        /// A new article on the Blog room's timeline; `place` is its discussion.
        var isArticle = false

        /// What a row of Für dich groups by: the thread, an article (each its own row), or nil for
        /// a room's own timeline.
        var conversationRoot: String? { threadRoot ?? (isArticle ? id : nil) }
    }

    /// What Für dich shows: the server's list without the people this account blocked, and without
    /// what no longer counts since a place is off Folgen (ForYouSteps).
    @Published private(set) var items: [Mention] = []
    @Published private(set) var hasLoaded = false
    /// **Blocked people's notifications are hidden, older ones too** (ios#492, App Review 1.2).
    /// Matrix's ignore list stops new messages from them, but `GET /notifications` still lists
    /// what arrived before the block, and the server's counts still hold its unread ones. The
    /// list leaves them out at once (`blockedChanged`, from BlockedPeople), and their unread
    /// ones come off the server's count (`hiddenUnread`, ForYouBadge).
    private(set) var hiddenUnread: [Mention] = []
    private var all: [Mention] = []
    @Published private(set) var blocked: Set<String> = []
    /// Für dich's number: its unread notifications, in messages (= its tab badge = the app icon).
    var unreadCount: Int { items.filter(\.unread).count }

    private weak var session: ChatSession?
    private var names: [String: String] = [:]
    private var watch: AnyCancellable?
    private var readWatch: AnyCancellable?
    private var conversationWatch: AnyCancellable?
    private var blockedWatch: AnyCancellable?
    private var loading: Task<Void, Never>?
    private let log = Logger(subsystem: Brand.bundleID, category: "mentions")

    /// Loads now and again whenever the room list moves (a new message, a read receipt).
    func attach(to session: ChatSession) {
        self.session = session
        // Only when a room's unread counts move: a new message or a read receipt, not every
        // room-list update (perf review, 2026-11-16).
        watch = session.rooms.$rooms
            .map { rooms in rooms.map { "\($0.id):\($0.sdkUnread):\($0.sdkMentions)" } }
            .removeDuplicates()
            .debounce(for: .seconds(1.5), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reload() }
        // A room is known as a conversation of two: its entries were left out until now (hub#234).
        conversationWatch = session.directMessages.$conversationIDs.dropFirst().removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reload() }
        // A receipt from anywhere, this device's at once: read or not follows without a reload
        // (ios#412; before, every receipt reloaded the list 1 s and 3 s later).
        readWatch = ReadState.shared.$revision.dropFirst().removeDuplicates()
            .sink { [weak self] _ in self?.applyReadState() }
        // The app's one list of blocked people, from here or another device (ios#609).
        blockedWatch = session.blocked.$ids.dropFirst().removeDuplicates()
            .sink { [weak self] ids in self?.blockedChanged(ids) }
        blocked = session.blocked.ids
        reload()
    }

    /// Reads these notifications: all that Für dich shows ("Alle gelesen", ForYouModel.unread;
    /// Thorsten, 2026-11-17: in build 133 it did nothing for thread replies) or one entry's. Under
    /// "read up to here": per thread a threaded receipt on its newest unread mention, per room's own
    /// timeline a "main" one on its newest unread mention, as the web chat sends them. Failures are
    /// said, and the list reloads.
    /// - Returns: whether every receipt went out.
    @discardableResult
    func markRead(_ mentions: [Mention]) async -> Bool {
        guard let session else { return true }
        let unread = mentions.filter(\.unread)
        guard !unread.isEmpty else { return true }
        let receipts = Self.receipts(for: unread, isConversation: SharedStorage.conversations.contains, isPrivate: { ReceiptRule.isPrivate($0) })
        // Read here at once (ReadState); a receipt the server did not take is put back.
        let state = ReadState.shared
        let sent = receipts.map { state.sending(roomID: $0.roomID, root: $0.root, upTo: $0.upTo) }
        let background = UIApplication.shared.beginBackgroundTask(withName: "mentions-read")
        var failed: [ChatReadUndo] = []
        for (receipt, pending) in zip(receipts, sent) {
            do {
                _ = try await session.api("POST", receipt.path, body: receipt.body)
            } catch {
                failed.append(pending)
            }
        }
        UIApplication.shared.endBackgroundTask(background)
        if !failed.isEmpty {
            for undo in failed { undo(nil) }
            session.router.notice = "Nicht alles ließ sich als gelesen markieren. Versuch es gleich noch einmal."
            log.error("mark all read: \(failed.count, privacy: .public) of \(receipts.count, privacy: .public) receipts failed")
        }
        return failed.isEmpty
    }

    struct Receipt: Equatable {
        let path: String
        let body: Data
        let roomID: String
        /// The thread, nil for the room's timeline ("main").
        let root: String?
        /// The time of the mention it is on: read up to there.
        let upTo: Date
    }

    /// The receipts that mark these mentions read: newest per thread, newest per room timeline.
    /// In a conversation of two a private one for all of it, by the rule of every other way (ReceiptRule).
    nonisolated static func receipts(for mentions: [Mention], isConversation: (String) -> Bool = { _ in false },
                                     isPrivate: (String) -> Bool = { _ in false }) -> [Receipt] {
        func path(_ room: String, _ event: String) -> String? {
            "/_matrix/client/v3/rooms/\(MatrixREST.segment(room))/receipt/\(isPrivate(room) || isConversation(room) ? "m.read.private" : "m.read")/\(MatrixREST.segment(event))"
        }
        func body(_ thread: String?) -> Data {
            (try? JSONSerialization.data(withJSONObject: thread.map { ["thread_id": $0] } ?? [:])) ?? Data("{}".utf8)
        }
        var newest: [String: Mention] = [:] // key: room + thread ("main" for the timeline)
        for mention in mentions {
            let key = mention.roomID + "|" + (mention.threadRoot ?? "main")
            if let known = newest[key], known.date >= mention.date { continue }
            newest[key] = mention
        }
        var result: [Receipt] = []
        for (_, mention) in newest.sorted(by: { $0.key < $1.key }) {
            guard let path = path(mention.roomID, mention.id) else { continue }
            result.append(Receipt(path: path, body: body(isConversation(mention.roomID) ? nil : mention.threadRoot ?? "main"), roomID: mention.roomID,
                                  root: mention.threadRoot, upTo: mention.date))
        }
        return result
    }

    // MARK: Read state

    /// Read or not, from the account's own receipts, as the web chat does (ReadState, ios#412).
    /// Synapse's own read flag in /notifications is not usable: it takes one receipt row per room,
    /// whichever the database returns last, of any thread (receipts.py,
    /// _get_receipts_for_user_with_orderings; measured by the web session, 2026-11-17). A mention
    /// is read once a receipt of this account (public or private, any device) is at or after it:
    /// the thread's or the unthreaded one for a thread reply, the main timeline's or the
    /// unthreaded one for a room message.
    private func withReadState(_ mentions: [Mention]) async -> [Mention] {
        let state = ReadState.shared
        var asked = Set<String>()
        for mention in mentions {
            state.noteEventTime(mention.id, mention.date)
            guard asked.insert(mention.roomID + "|" + (mention.threadRoot ?? "main")).inserted else { continue }
            await state.refresh(roomID: mention.roomID, root: mention.threadRoot)
        }
        return Self.withReadState(mentions, state: state)
    }

    static func withReadState(_ mentions: [Mention], state: ReadState) -> [Mention] {
        mentions.map { mention in
            var mention = mention
            mention.unread = state.isUnread(roomID: mention.roomID, root: mention.threadRoot, date: mention.date)
            return mention
        }
    }

    private func applyReadState() {
        all = Self.withReadState(all, state: .shared)
        publish()
    }

    /// A block set or lifted, here or on another device: the list follows at once, then the
    /// server's list.
    private func blockedChanged(_ ids: Set<String>) {
        guard ids != blocked else { return }
        blocked = ids
        publish()
        reload()
    }

    /// A step changed: what the list leaves out follows, without asking the server.
    func stepsChanged() { publish() }

    /// `items` and `hiddenUnread` from the whole list; `hiddenUnread` first, since the badge
    /// reads it when `items` changes.
    private func publish() {
        let split = Self.split(session?.forYouSteps.listed(all) ?? all, blocked: blocked)
        hiddenUnread = split.hiddenUnread
        if split.shown != items { items = split.shown }
    }

    /// The list without blocked senders, and the unread ones it left out.
    nonisolated static func split(_ all: [Mention], blocked: Set<String>) -> (shown: [Mention], hiddenUnread: [Mention]) {
        guard !blocked.isEmpty else { return (all, []) }
        let hidden = all.filter { blocked.contains($0.senderID) }
        return (all.filter { !blocked.contains($0.senderID) }, hidden.filter(\.unread))
    }

    func reload() {
        loading?.cancel()
        loading = Task { await load() }
    }

    /// Pages on while every notification of a page is unread, so all unread ones are in (the
    /// web's loadUnreadNotifications), at most `maxPages` pages of 50.
    static let maxPages = 4

    private func load() async {
        guard let session else { return }
        // Where a notification belongs depends on the Blog room and #one (`mention(from:)`).
        await session.waitForRooms()
        guard !Task.isCancelled, !session.stopped else { return }
        // No answer yet is not "Alles gelesen": the first load is asked again until the server
        // answers (ios#578). A later one that fails keeps the list there is.
        await session.askUntilAnswered(longest: .seconds(15)) { [weak self] in
            guard let self else { return true }
            return await loadOnce(session) || hasLoaded
        }
    }

    /// False when the server did not answer, or could not.
    private func loadOnce(_ session: ChatSession) async -> Bool {
        async let blockedIsKnown: Void = session.knowBlocked()
        do {
            var result: [Mention] = []
            var from: String?
            for _ in 0..<Self.maxPages {
                var path = "/_matrix/client/v3/notifications?limit=50"
                if let token = from?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { path += "&from=\(token)" }
                let data = try await session.api("GET", path)
                let page = try JSONDecoder().decode(NotificationPage.self, from: data)
                var fresh: [Mention] = []
                for entry in page.notifications {
                    guard let mention = await mention(from: entry, session: session) else { continue }
                    fresh.append(mention)
                }
                fresh = await withReadState(fresh)
                result += fresh
                guard !Task.isCancelled else { return true }
                from = page.nextToken
                if from == nil || fresh.contains(where: { !$0.unread }) { break }
            }
            await blockedIsKnown
            guard !Task.isCancelled else { return true }
            all = result
            publish()
            hasLoaded = true
            return true
        } catch {
            guard !Task.isCancelled else { return true }
            log.error("mentions failed: \(error.localizedDescription, privacy: .public)")
            // A refusal will not become an answer.
            if let status = MatrixREST.status(of: error), (400..<500).contains(status), status != 429 { hasLoaded = true }
            return false
        }
    }

    /// A notification Für dich lists: a message by someone else, not an edit (reactions, edits
    /// and notices stay quiet under the rules anyway; a rule written elsewhere may not).
    nonisolated static func isNotification(type: String?, relType: String?, sender: String, me: String) -> Bool {
        type == "m.room.message" && relType != "m.replace" && sender != me
    }

    /// The push rule set the highlight tweak: a mention of me or a reply to me.
    nonisolated static func isHighlight(_ actions: [Any]) -> Bool {
        actions.contains { action in
            guard let tweak = action as? [String: Any], tweak["set_tweak"] as? String == "highlight" else { return false }
            return (tweak["value"] as? Bool) ?? true
        }
    }

    private func mention(from entry: NotificationPage.Entry, session: ChatSession) async -> Mention? {
        let event = entry.event
        guard Self.isNotification(type: event.type, relType: event.content?.relatesTo?.relType,
                                  sender: event.sender, me: session.userID),
              let raw = event.content?.body ?? event.content?.article?.title else { return nil }
        // Any client's message as plain text, mentions as "@Name" (PushText, the one preview helper).
        let body = PushText.accepted(raw) ?? PushText.plain(body: raw, formattedBody: event.content?.formattedBody)
        // Of the rooms of two only the ones a request opened (hub#234); any other direct room, made
        // in Element, stays out (Thorsten, 2026-11-16).
        let isConversation = session.directMessages.isConversation(entry.roomId)
        if !isConversation, session.rooms.rooms.first(where: { $0.id == entry.roomId })?.isDirect == true { return nil }
        // A conversation has no threads: a reply in one, sent from Element, is a message like any other.
        let thread = !isConversation && event.content?.relatesTo?.relType == "m.thread" ? event.content?.relatesTo?.eventId : nil
        let place: Mention.Place
        var isArticle = false
        if entry.roomId == session.blogRoomID {
            if let root = thread {
                let title = await threadTitle(root)
                place = .discussion(rootEventID: root, title: title)
            } else if let article = event.content?.article {
                // A new article ("Neue Artikel" on): its row opens its discussion.
                isArticle = true
                place = .discussion(rootEventID: event.eventId, title: article.title)
            } else {
                return nil
            }
        } else if session.rooms.channelIDs.contains(entry.roomId) {
            let name = session.oneRooms.first { $0.id == entry.roomId }?.name
                ?? session.rooms.rooms.first { $0.id == entry.roomId }?.name
            place = .channel(roomID: entry.roomId, threadRoot: thread, name: name)
        } else {
            place = .room(roomID: entry.roomId, name: try? session.client.getRoom(roomId: entry.roomId)?.displayName())
        }
        return Mention(id: event.eventId, roomID: entry.roomId, place: place, senderID: event.sender,
                       senderName: await name(of: event.sender, session: session),
                       body: body,
                       mentioned: PushText.mentions(body: raw, formattedBody: event.content?.formattedBody),
                       date: Date(milliseconds: event.originServerTs ?? entry.ts),
                       threadRoot: thread, unread: !entry.read,
                       highlight: Self.isHighlight(entry.actions), isArticle: isArticle)
    }

    /// An article's title by its thread root, fetched once per app run.
    private var titles: [String: String] = [:]
    private func threadTitle(_ root: String) async -> String? {
        if let known = titles[root] { return known }
        guard let title = try? await DiscussionStore.shared.thread(root).root.title else { return nil }
        titles[root] = title
        return title
    }

    func name(of userID: String, session: ChatSession) async -> String {
        if DeletedAccountsStore.shared.isDeleted(userID) { return DeletedAccounts.anonName }
        if let known = names[userID] { return known }
        let name = DeletedAccounts.shownName(userID, given: (try? await session.client.getProfile(userId: userID))?.displayName)
        names[userID] = name
        return name
    }

    nonisolated static func localpart(_ userID: String) -> String {
        String(userID.dropFirst().prefix { $0 != ":" })
    }

    /// A user ID as the app shows it: the localpart with its at sign, without the server
    /// (#356). Mentions and copies keep the full ID.
    nonisolated static func shownID(_ userID: String) -> String {
        UserIDText.shownID(userID)
    }

    private struct NotificationPage: Decodable {
        struct Entry: Decodable {
            let event: Event
            let read: Bool
            let roomId: String
            let ts: Int64
            /// The push rule's actions, as JSON values ("notify", {"set_tweak": …}).
            let actions: [Any]

            enum CodingKeys: String, CodingKey { case event, read, roomId = "room_id", ts, actions }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                event = try container.decode(Event.self, forKey: .event)
                read = try container.decode(Bool.self, forKey: .read)
                roomId = try container.decode(String.self, forKey: .roomId)
                ts = try container.decode(Int64.self, forKey: .ts)
                actions = (try? container.decode([Action].self, forKey: .actions))?.map(\.value) ?? []
            }
        }

        /// One push action: a string, or a tweak object of strings and booleans.
        struct Action: Decodable {
            let value: Any

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let text = try? container.decode(String.self) {
                    value = text
                } else if let tweak = try? container.decode([String: Tweak].self) {
                    value = tweak.mapValues(\.value)
                } else {
                    value = NSNull()
                }
            }
        }

        struct Tweak: Decodable {
            let value: Any

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let flag = try? container.decode(Bool.self) { value = flag }
                else if let text = try? container.decode(String.self) { value = text }
                else if let number = try? container.decode(Double.self) { value = number }
                else { value = NSNull() }
            }
        }

        struct Event: Decodable {
            let eventId: String
            let sender: String
            let type: String?
            let originServerTs: Int64?
            let content: Content?

            enum CodingKeys: String, CodingKey {
                case eventId = "event_id", sender, type, originServerTs = "origin_server_ts", content
            }
        }

        struct Content: Decodable {
            let body: String?
            let formattedBody: String?
            let relatesTo: Relation?
            let article: Article?

            enum CodingKeys: String, CodingKey {
                case body, formattedBody = "formatted_body", relatesTo = "m.relates_to", article = "de.iphoneblog.article"
            }
        }

        /// The bot's field on an article (BlogAPI).
        struct Article: Decodable {
            let title: String?
        }

        struct Relation: Decodable {
            let relType: String?
            let eventId: String?

            enum CodingKeys: String, CodingKey { case relType = "rel_type", eventId = "event_id" }
        }

        let notifications: [Entry]
        let nextToken: String?

        enum CodingKeys: String, CodingKey { case notifications, nextToken = "next_token" }
    }
}

/// The switches under "Mitteilungen" on Ich (preview 5a), each one a push rule on the server so
/// every device of the account follows it.
@MainActor
final class NotificationPrefs: ObservableObject {
    enum ChannelMode: String, CaseIterable, Identifiable {
        case all = "Alle"
        case mentions = "Nur Erwähnungen"
        case mute = "Aus"
        var id: String { rawValue }
    }

    @Published private(set) var newArticles = true
    @Published private(set) var mentions = true
    /// Each #one room's push mode; "Nur Erwähnungen" unless someone chose otherwise.
    @Published private(set) var roomModes: [String: ChannelMode] = [:]
    /// `roomID|rootEventID` of every thread whose replies are all notifications (ios#418). Nil
    /// until the rules are read: the menus then grey the entry out (hub#197).
    @Published private(set) var followedThreads: Set<String>?
    @Published private(set) var hasLoaded = false

    /// An override rule: in the Blog room, an event that carries an article (only the bot posts
    /// those, 2026-11-14_interfaces.md). Replies there stay quiet unless they mention me.
    static let articleRuleID = "de.iphoneblog.new_articles"
    /// What "Neue Artikel" off means (`articleSilence`).
    static let articleSilenceID = "de.iphoneblog.no_new_articles"
    /// Per account: the device-wide flag left a second account on the same phone without the
    /// rule (it stayed "seeded" from the first).
    private static func articleRuleSeeded(_ userID: String) -> String { "articleRuleSeeded.\(userID)" }

    private weak var session: ChatSession?
    private let log = Logger(subsystem: Brand.bundleID, category: "push-rules")
    /// The modes chosen here, from the choice until a minute after the server took them. A read of the rules right after
    /// a change can still miss it (Alex, 2026-11-30: the server answered the PUT with 200, the
    /// next read had no such rule, and the row jumped back to "Nur Erwähnungen"); for a while
    /// the choice counts over what is read.
    private var confirmed: [String: (mode: ChannelMode, at: Date)] = [:]
    /// The same for the thread switches, by `roomID|rootEventID`.
    private var confirmedThreads: [String: ThreadChoice] = [:]
    /// Reads of the rules, numbered as they start: an answer that comes after a later read's is old.
    private var readsStarted = 0
    private var readTaken = 0
    /// Kept for its delegate: it says when the account's rules change, on another device too.
    private var settings: NotificationSettings?
    private var blogWatch: AnyCancellable?

    func attach(to session: ChatSession) {
        self.session = session
        let first = Task {
            let settings = await session.client.getNotificationSettings()
            settings.setDelegate(delegate: PushRulesObserver { [weak self] in
                Task { @MainActor in await self?.readThreads() }
            })
            self.settings = settings
            await loadUntilAnswered()
        }
        // At a first sign-in the Blog room comes later (ios#578): its rules are set then. After the
        // first load, whose older answers must not count over these.
        let known = session.blogRoomID
        blogWatch = session.$blogRoomID.removeDuplicates()
            .filter { $0 != nil && $0 != known }
            .sink { [weak self] _ in
                Task {
                    await first.value
                    await self?.loadUntilAnswered()
                }
            }
    }

    /// Again until the server has given the rules: until then the switches are grey, not wrong
    /// (ios#578).
    /// The defaults of a new account are written the same way (ios#607): one failed write left
    /// every message ringing until the next start.
    private func loadUntilAnswered() async {
        guard let session else { return }
        await session.askUntilAnswered(longest: .seconds(15)) { [weak self] in await self?.load() ?? true }
    }

    /// False when the rules were not read, or a default of the account could not be written and
    /// the server did not refuse it.
    @discardableResult
    func load() async -> Bool {
        guard let session else { return false }
        var hasRules = false
        var defaultsSet = true
        let settings = await session.client.getNotificationSettings()
        // One answer for the whole round: at a first sign-in the room may come while this runs, and
        // then the next round sets its rules (`attach`). **The article's rule first**: a quiet rule
        // for the Blog room without it reads as "switched off", here and in the web chat.
        let blog = session.blogRoomID
        var isArticleSettled = true
        if let blog {
            // New articles ring by default, once per account; after that the switch decides, also on
            // the next phone: an account with the silence was set up already (hub#279).
            // Builds up to 72 kept one flag for the device; it counts for the account signed in now,
            // so a switch someone turned off stays off.
            if UserDefaults.standard.bool(forKey: "articleRuleSeeded") {
                UserDefaults.standard.set(true, forKey: Self.articleRuleSeeded(session.userID))
                UserDefaults.standard.removeObject(forKey: "articleRuleSeeded")
            }
            if !UserDefaults.standard.bool(forKey: Self.articleRuleSeeded(session.userID)) {
                do {
                    if try await !hasArticleSilence(session) { try await putArticleRule(blogRoomID: blog, session: session) }
                    UserDefaults.standard.set(true, forKey: Self.articleRuleSeeded(session.userID))
                } catch {
                    if !Self.refused(error) {
                        defaultsSet = false
                        isArticleSettled = false
                    }
                }
            }
        }
        // Push only for @mentions of me (replies to me carry one) and new articles; every other
        // message is silent and counts towards the badge (for testers it rang all the time).
        // One account rule, as the server session advised: the default underride for messages
        // goes off, so rooms added later need nothing; a room set to "Alle" gets its own rule.
        // Once per account, marked in its account data (de.iphoneblog.push_defaults), so a choice
        // made later, here or in the web app, is never overwritten.
        // Only a "not found" is a new account (PushDefaults.Read).
        do {
            let marker = PushDefaults.path(userID: session.userID)
            switch await PushDefaults.read({ try await session.api("GET", marker) }) {
            case .missing:
                do {
                    _ = try await session.api("PUT", "/_matrix/client/v3/pushrules/global/underride/.m.rule.message/enabled",
                                              body: Data(#"{"enabled":false}"#.utf8))
                    _ = try await session.api("PUT", marker, body: PushDefaults.body([:], adding: "messages_quiet"))
                } catch {
                    if !Self.refused(error) { defaultsSet = false }
                }
            case .unknown: defaultsSet = false
            case .present: break
            }
        }
        // Without the Blog room a new account has no rule yet, and gets one with the room: on, as
        // it will be (the switch is grey until then).
        let comesLater = blog == nil && !UserDefaults.standard.bool(forKey: Self.articleRuleSeeded(session.userID))
        do {
            _ = try await session.api("GET", "/_matrix/client/v3/pushrules/global/override/\(Self.articleRuleID)")
            newArticles = true
        } catch where MatrixREST.status(of: error) == 404 {
            newArticles = comesLater
        } catch {
            // No answer: the switch stays as it was.
        }
        mentions = (try? await settings.isUserMentionEnabled()) ?? true
        let number = nextRead()
        if let data = try? await session.api("GET", "/_matrix/client/v3/pushrules/"),
           let rules = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["global"] as? [String: Any] {
            hasRules = true
            takeThreads(rules: rules, read: number)
            // Every reply in the Blog room would ring otherwise. Before `roomModes`, whose change makes
            // StepsModel read again and give the followed discussions their overrides (ios#567).
            if let blog, isArticleSettled,
               let silence = StepRules.silenceBlog(blog, rules: StepRules.rules(fromGlobal: rules)) {
                do {
                    _ = try await session.api("PUT", "/_matrix/client/v3/pushrules/global/\(silence.path)", body: Data(StepRules.silent.utf8))
                } catch {
                    if !Self.refused(error) { defaultsSet = false }
                }
            }
            if let blog, UserDefaults.standard.bool(forKey: Self.articleRuleSeeded(session.userID)),
               let silence = Self.articleSilence(blogRoomID: blog, rules: StepRules.rules(fromGlobal: rules)),
               case .put(_, _, let body, _) = silence {
                do {
                    _ = try await session.api("PUT", "/_matrix/client/v3/pushrules/global/\(silence.path)", body: Data(body.utf8))
                } catch {
                    if !Self.refused(error) { defaultsSet = false }
                }
            }
            // The rooms the rows show (the #one list), and the channels the space gave: the
            // list and the space come from different calls, and a row whose room was not read
            // showed "Nur Erwähnungen" whatever its rule.
            let rooms = Set(session.rooms.channelIDs).union(session.oneRooms.map(\.id))
            let read = Self.modes(rules: rules, rooms: Array(rooms))
            // The old form of "Alle", a room rule that counts every event: the underride first,
            // then the room rule goes (alle-notify-rule.md, "Migration").
            for roomID in read.legacy {
                do {
                    try await putAlleRule(roomID, session: session)
                    await delete("room", roomID, session: session)
                } catch {
                    log.error("Alle migration failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            // The old "Neue Artikel" rule rang for every article post, an old article's thread
            // too (ios#483): written again with the announced-only condition, for its own room.
            if let rule = Self.articleRuleToRewrite(rules: rules) {
                do {
                    _ = try await session.api("PUT", "/_matrix/client/v3/pushrules/global/override/\(Self.articleRuleID)",
                                              body: JSONSerialization.data(withJSONObject: rule))
                } catch {
                    log.error("article rule migration failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            confirmed = confirmed.filter { Date.now.timeIntervalSince($0.value.at) < Self.confirmedFor }
            roomModes = Self.merge(read: read.modes, confirmed: confirmed.mapValues(\.mode))
        }
        if hasRules { hasLoaded = true }
        return hasRules && defaultsSet
    }

    /// The server answered a write with a refusal it would give again (ios#607).
    nonisolated static func refused(_ error: Error) -> Bool {
        MatrixREST.status(of: error).map(ChatSession.answered(status:)) ?? ChatSession.isRefusal(error)
    }

    /// How long a choice the server took counts over the rules read back.
    nonisolated static let confirmedFor: TimeInterval = 60

    /// The modes to show: what was read, and over it the choices the server just took.
    nonisolated static func merge(read: [String: ChannelMode], confirmed: [String: ChannelMode]) -> [String: ChannelMode] {
        read.merging(confirmed) { _, chosen in chosen }
    }

    /// "Alle" for a #one room: an underride for its messages. It runs after the server's own
    /// overrides, so reactions, edits and notices stay silent and a mention keeps its highlight;
    /// redactions are not messages. The old room rule counted every event (Philip's #bugs badge).
    nonisolated static func alleRuleID(_ roomID: String) -> String { "de.iphoneblog.alle.\(roomID)" }

    /// Each room's mode from the account's push rules, and the rooms still on the old room rule.
    /// Aus: an override with the room's ID and no notify. Alle: the underride, or the old room rule
    /// with notify. Anything else: Nur Erwähnungen.
    nonisolated static func modes(rules: [String: Any], rooms: [String]) -> (modes: [String: ChannelMode], legacy: [String]) {
        func list(_ kind: String) -> [[String: Any]] {
            ((rules[kind] as? [[String: Any]]) ?? []).filter { ($0["enabled"] as? Bool) ?? true }
        }
        func notifies(_ rule: [String: Any]) -> Bool {
            ((rule["actions"] as? [Any]) ?? []).contains { ($0 as? String) == "notify" }
        }
        let overrides = list("override"), underrides = list("underride"), roomRules = list("room")
        var modes: [String: ChannelMode] = [:], legacy: [String] = []
        for room in rooms {
            let old = roomRules.first { $0["rule_id"] as? String == room }.map(notifies) ?? false
            if let mute = overrides.first(where: { $0["rule_id"] as? String == room }), !notifies(mute) {
                modes[room] = .mute
            } else if underrides.contains(where: { $0["rule_id"] as? String == alleRuleID(room) }) || old {
                modes[room] = .all
            } else {
                modes[room] = .mentions
            }
            if old, modes[room] == .all { legacy.append(room) }
        }
        return (modes, legacy)
    }

    func setNewArticles(_ on: Bool) {
        guard let session, let blog = session.blogRoomID else { return }
        newArticles = on
        Task {
            do {
                if on {
                    try await putArticleRule(blogRoomID: blog, session: session)
                } else {
                    _ = try await session.api("DELETE", "/_matrix/client/v3/pushrules/global/override/\(Self.articleRuleID)")
                }
            } catch {
                log.error("article rule failed: \(error.localizedDescription, privacy: .public)")
                await load()
            }
        }
    }

    func setMentions(_ on: Bool) {
        guard let session else { return }
        mentions = on
        Task {
            let settings = await session.client.getNotificationSettings()
            do {
                try await settings.setUserMentionEnabled(enabled: on)
                try await settings.setRoomMentionEnabled(enabled: on)
            } catch {
                log.error("mention rules failed: \(error.localizedDescription, privacy: .public)")
                await load()
            }
        }
    }

    /// One room's push mode, written as the web app writes it (alle-notify-rule.md, "The three
    /// modes"): the new rule first, then the others go.
    func setMode(_ mode: ChannelMode, roomID: String) {
        guard let session else { return }
        roomModes[roomID] = mode
        // Counts from now: a load while the rules are written reads the old mode.
        confirmed[roomID] = (mode, .now)
        Task {
            do {
                switch mode {
                case .all:
                    try await putAlleRule(roomID, session: session)
                    await delete("room", roomID, session: session)
                    await delete("override", roomID, session: session)
                case .mentions:
                    await delete("underride", Self.alleRuleID(roomID), session: session)
                    await delete("room", roomID, session: session)
                    await delete("override", roomID, session: session)
                case .mute:
                    let rule: [String: Any] = ["conditions": [["kind": "event_match", "key": "room_id", "pattern": roomID]], "actions": []]
                    _ = try await session.api("PUT", Self.rulePath("override", roomID), body: JSONSerialization.data(withJSONObject: rule))
                    await delete("underride", Self.alleRuleID(roomID), session: session)
                    await delete("room", roomID, session: session)
                }
                confirmed[roomID] = (mode, .now)
                await load()
            } catch {
                log.error("room mode failed: \(error.localizedDescription, privacy: .public)")
                confirmed[roomID] = nil
                await load()
            }
        }
    }

    // MARK: Per thread (ios#418)
    //
    // A thread's notifications switched on: every reply in the thread is a notification. The web
    // writes the same rule (chat-web#128). An underride, not an override: a user's override runs
    // before the server's own, so it took the highlight off a mention in the thread (checked on
    // Synapse 1.165, 2026-12-15); after them, a mention keeps it, and reactions, edits and notices
    // stay quiet. A room set to "Aus" (an override) silences its followed threads too.

    nonisolated static let threadRulePrefix = "de.iphoneblog.thread."

    nonisolated static func threadKey(_ roomID: String, _ rootEventID: String) -> String { "\(roomID)|\(rootEventID)" }

    /// `de.iphoneblog.thread.<room ID>.<root event ID>`, about 100 characters on our server.
    nonisolated static func threadRuleID(roomID: String, rootEventID: String) -> String {
        "\(threadRulePrefix)\(roomID).\(rootEventID)"
    }

    /// The rule's body: a reply in the thread (m.thread on its root) in its room rings like
    /// "Alle". The dotted key `m.relates_to` is escaped (Matrix 1.7).
    nonisolated static func threadRule(roomID: String, rootEventID: String) -> [String: Any] {
        [
            "conditions": [
                ["kind": "event_match", "key": "room_id", "pattern": roomID],
                ["kind": "event_match", "key": "content.m\\.relates_to.rel_type", "pattern": "m.thread"],
                ["kind": "event_match", "key": "content.m\\.relates_to.event_id", "pattern": rootEventID],
            ],
            "actions": ["notify", ["set_tweak": "sound", "value": "default"]],
        ]
    }

    /// The followed threads in the account's rules: enabled underrides with our prefix that
    /// notify, read by their conditions (a rule the web wrote counts the same).
    nonisolated static func followedThreads(rules: [String: Any]) -> Set<String> {
        var followed: Set<String> = []
        for rule in (rules["underride"] as? [[String: Any]]) ?? [] {
            guard (rule["rule_id"] as? String)?.hasPrefix(threadRulePrefix) == true,
                  (rule["enabled"] as? Bool) ?? true,
                  ((rule["actions"] as? [Any]) ?? []).contains(where: { ($0 as? String) == "notify" }) else { continue }
            var pattern: [String: String] = [:]
            for condition in (rule["conditions"] as? [[String: Any]]) ?? [] where condition["kind"] as? String == "event_match" {
                if let key = condition["key"] as? String, let value = condition["pattern"] as? String { pattern[key] = value }
            }
            guard let room = pattern["room_id"], let root = pattern["content.m\\.relates_to.event_id"],
                  pattern["content.m\\.relates_to.rel_type"] == "m.thread" else { continue }
            followed.insert(threadKey(room, root))
        }
        return followed
    }

    /// What was read, and over it the switches the server just took.
    nonisolated static func merge(followed: Set<String>, confirmed: [String: Bool]) -> Set<String> {
        var shown = followed
        for (key, on) in confirmed {
            if on { shown.insert(key) } else { shown.remove(key) }
        }
        return shown
    }

    /// A thread's switch as chosen here. It counts over what is read (a read right after a change
    /// can miss it) for a minute, and no longer than until a read shows it: from then on a change
    /// on another device counts at once (hub#197).
    struct ThreadChoice: Equatable {
        var on: Bool
        var at: Date
        /// The server took it.
        var taken = false
    }

    nonisolated static func pending(_ choices: [String: ThreadChoice], read: Set<String>, now: Date = .now) -> [String: ThreadChoice] {
        choices.filter { key, choice in
            now.timeIntervalSince(choice.at) < confirmedFor && !(choice.taken && read.contains(key) == choice.on)
        }
    }

    private func nextRead() -> Int {
        readsStarted += 1
        return readsStarted
    }

    private func takeThreads(rules: [String: Any], read number: Int) {
        guard number > readTaken else { return }
        readTaken = number
        let read = Self.followedThreads(rules: rules)
        confirmedThreads = Self.pending(confirmedThreads, read: read)
        followedThreads = Self.merge(followed: read, confirmed: confirmedThreads.mapValues(\.on))
    }

    /// Reads the thread switches alone, nothing written: a thread opens, the app comes to the
    /// front, or the rules changed, here or on another device (hub#197).
    func readThreads() async {
        guard let session else { return }
        let number = nextRead()
        guard let data = try? await session.api("GET", "/_matrix/client/v3/pushrules/"),
              let rules = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["global"] as? [String: Any] else { return }
        takeThreads(rules: rules, read: number)
    }

    /// Nil while the rules are not read yet.
    func isFollowing(roomID: String, rootEventID: String) -> Bool? {
        followedThreads?.contains(Self.threadKey(roomID, rootEventID))
    }

    func setFollowing(_ on: Bool, roomID: String, rootEventID: String) {
        guard let session, var followed = followedThreads else { return }
        let key = Self.threadKey(roomID, rootEventID)
        if on { followed.insert(key) } else { followed.remove(key) }
        followedThreads = followed
        confirmedThreads[key] = ThreadChoice(on: on, at: .now)
        let path = Self.rulePath("underride", Self.threadRuleID(roomID: roomID, rootEventID: rootEventID))
        Task {
            do {
                if on {
                    let rule = Self.threadRule(roomID: roomID, rootEventID: rootEventID)
                    _ = try await session.api("PUT", path, body: JSONSerialization.data(withJSONObject: rule))
                } else {
                    _ = try await session.api("DELETE", path)
                }
                confirmedThreads[key] = ThreadChoice(on: on, at: .now, taken: true)
            } catch {
                log.error("thread rule failed: \(error.localizedDescription, privacy: .public)")
                confirmedThreads[key] = nil
            }
            await load()
        }
    }

    private func putAlleRule(_ roomID: String, session: ChatSession) async throws {
        let rule: [String: Any] = [
            "conditions": [
                ["kind": "event_match", "key": "room_id", "pattern": roomID],
                ["kind": "event_match", "key": "type", "pattern": "m.room.message"],
            ],
            "actions": ["notify", ["set_tweak": "sound", "value": "default"]],
        ]
        _ = try await session.api("PUT", Self.rulePath("underride", Self.alleRuleID(roomID)),
                                  body: JSONSerialization.data(withJSONObject: rule))
    }

    /// Deletes a rule. Most are not there (a 404); a delete that failed for real shows when the
    /// rules are read back after a change.
    private func delete(_ kind: String, _ ruleID: String, session: ChatSession) async {
        _ = try? await session.api("DELETE", Self.rulePath(kind, ruleID))
    }

    nonisolated static func rulePath(_ kind: String, _ ruleID: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return "/_matrix/client/v3/pushrules/global/\(kind)/\(ruleID.addingPercentEncoding(withAllowedCharacters: allowed) ?? ruleID)"
    }


    private func putArticleRule(blogRoomID: String, session: ChatSession) async throws {
        _ = try await session.api("PUT", "/_matrix/client/v3/pushrules/global/override/\(Self.articleRuleID)",
                                  body: JSONSerialization.data(withJSONObject: Self.articleRule(blogRoomID: blogRoomID)))
    }

    /// The "Neue Artikel" rule: in the Blog room, an article the bot **announced**. The bot posts
    /// a new post with a room mention (`m.mentions.room: true`); an older article's thread, made
    /// when someone opens its discussion, carries `m.mentions: {}` and must ring nobody (ios#483:
    /// old articles rang as new). The same rule as chat-web's `articleRule` (chat-web#154).
    nonisolated static func articleRule(blogRoomID: String) -> [String: Any] {
        [
            "conditions": [
                ["kind": "event_match", "key": "room_id", "pattern": blogRoomID],
                ["kind": "event_match", "key": "content.de\\.iphoneblog\\.article.title", "pattern": "*"],
                ["kind": "event_property_is", "key": "content.m\\.mentions.room", "value": true],
            ],
            "actions": ["notify", ["set_tweak": "sound", "value": "default"]],
        ]
    }

    /// **"Neue Artikel" off is a rule too** (hub#279). An announced article mentions the whole room,
    /// so without the rule above Matrix's default rule for "@alle" rang for it, and it stood in Für
    /// dich: the switch only ever changed which rule rang. This one takes the same posts and says
    /// nothing. It stays for good, below the rule above, so that one decides while it is there, and
    /// older versions and the web chat, which only put and delete that one, switch right as well.
    /// The request for it, where the account has none yet.
    nonisolated static func articleSilence(blogRoomID: String, rules: StepRules.Rules) -> StepRules.Request? {
        let have = Set((rules["override"] ?? []).compactMap(StepRules.id))
        guard !have.contains(articleSilenceID) else { return nil }
        var rule = articleRule(blogRoomID: blogRoomID)
        rule["actions"] = [String]()
        return .put(kind: "override", id: articleSilenceID, body: StepRules.json(rule),
                    after: have.contains(articleRuleID) ? articleRuleID : nil)
    }

    private func hasArticleSilence(_ session: ChatSession) async throws -> Bool {
        do {
            _ = try await session.api("GET", "/_matrix/client/v3/pushrules/global/override/\(Self.articleSilenceID)")
            return true
        } catch where MatrixREST.status(of: error) == 404 {
            return false
        }
    }

    /// The "Neue Artikel" rule to write again on start, if any, as chat-web's `migrateArticles`
    /// (chat-web#154): a switched-on rule whose conditions are not today's (before ios#483 it rang
    /// for quiet posts too), written for the Blog room the rule itself names. A rule that is off
    /// (`enabled: false`), absent, or names no room stays as it is.
    nonisolated static func articleRuleToRewrite(rules: [String: Any]) -> [String: Any]? {
        guard let rule = ((rules["override"] as? [[String: Any]]) ?? []).first(where: { ($0["rule_id"] as? String) == articleRuleID }),
              (rule["enabled"] as? Bool) ?? true else { return nil }
        let have = (rule["conditions"] as? [[String: Any]]) ?? []
        guard let room = have.first(where: { ($0["kind"] as? String) == "event_match" && ($0["key"] as? String) == "room_id" })?["pattern"] as? String
        else { return nil }
        let want = articleRule(blogRoomID: room)
        let conditions = (want["conditions"] as? [[String: Any]]) ?? []
        let same = have.count == conditions.count && zip(have, conditions).allSatisfy { a, b in
            ["kind", "key", "pattern", "value"].allSatisfy { sameJSON(a[$0], b[$0]) }
        }
        return same ? nil : want
    }

    /// Two JSON values alike as chat-web's `===` sees them: `true` is not the number 1.
    nonisolated static func sameJSON(_ x: Any?, _ y: Any?) -> Bool {
        switch (x, y) {
        case (nil, nil): return true
        case let (a as String, b as String): return a == b
        case let (a as NSNumber, b as NSNumber):
            let bool = CFBooleanGetTypeID()
            return (CFGetTypeID(a) == bool) == (CFGetTypeID(b) == bool) && a == b
        default: return false
        }
    }
}

/// The Matrix SDK's word that the account's push rules changed, on this device or another.
private final class PushRulesObserver: NotificationSettingsDelegate {
    private let onChange: @Sendable () -> Void
    init(_ onChange: @escaping @Sendable () -> Void) { self.onChange = onChange }
    func settingsDidChange() { onChange() }
}
