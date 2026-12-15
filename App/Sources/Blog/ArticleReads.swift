import Foundation
import MatrixRustSDK
import OSLog
import UIKit

/// Which blog articles this account has read (ios#414; rules 4, 15 and 17 of hub#102, v2). An
/// article is read once its card was on screen in the Blog list and then left it upwards, or once
/// it was opened (its page from the list, a link or the search, or its discussion from a push or
/// a mention). Opening the Blog tab alone reads nothing. An unread article has a dot ("Neu") on its
/// card; no tab counts them.
///
/// Each article is an event on the Blog room's main timeline (the article bot's root, with the
/// `de.iphoneblog.article` field). The state lives on the server, the same for the app and the
/// web chat (chat-web#125):
///
///     room account data of the Blog room
///     type     de.iphoneblog.read_articles
///     content  { "since": 1765790000000, "read_up_to_ts": 1765800000000,
///                "event_ids": ["$article", …] }                        other keys stay
///
/// - `since`: when the account first counted articles (ms). Articles older than it, by event or
///   by `published_ts`, start read. The first client that finds no `since` writes the current
///   time; nobody changes it afterwards.
/// - `read_up_to_ts`: every article whose event is no newer than this (ms) is read. It moves to
///   the newest article below which every article is read; IDs at or below it leave the list.
/// - `event_ids`: articles read out of order, newer than `read_up_to_ts`.
///
/// The main read receipt in the Blog room is what clears an article's notification (#374). It
/// follows `read_up_to_ts`, and opening an article sends it on that article at once. A receipt
/// covers everything older, so opening clears older articles' notifications too (Matrix allows no
/// other way), while their dots stay until each is scrolled past or opened. So the receipt does
/// not say what is read; the account data does. A receipt never moves back.
@MainActor
final class ArticleReads: ObservableObject {
    static let eventType = "de.iphoneblog.read_articles"
    /// The session's model while one is signed in; the Blog web views report to it.
    private(set) static weak var current: ArticleReads?

    /// Path keys (DiscussionStore.key) of the unread articles: the dots on the cards.
    @Published private(set) var unreadKeys: Set<String> = []
    /// How many articles are unread. No tab shows it (hub#102: the dots only); kept for the
    /// notification work that follows.
    @Published private(set) var unreadCount = 0

    struct Article: Equatable {
        let id: String
        /// The event's server time, ms.
        let ts: Int64
        /// When the article was published (the bot's field), ms; nil when the field lacks it.
        let published: Int64?
        /// DiscussionStore.key of the article's link; nil without a link.
        let key: String?
    }

    private weak var session: ChatSession?
    private var roomID: String?
    /// Newest first: the Blog room's articles newer than `since` and `read_up_to_ts`.
    private var window: [Article] = []
    /// The window reaches `since` or `read_up_to_ts`; only then may that move and IDs go.
    private var windowComplete = false
    private var receiptTs: Int64?
    private var receiptID: String?
    private var content: [String: Any]?
    /// Read here and not yet on the server.
    private var pending: [String] = []
    /// Opened here: the receipt goes on the newest of them.
    private var opened: [String] = []
    /// Opened pages not yet matched to an article (the window was still loading).
    private var pendingKeys: [String: Bool] = [:]
    private var loading: Task<Void, Never>?
    private var reloadAgain = false
    private var lastLoad: Date?
    private var flushTask: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var foreground: NSObjectProtocol?
    private let log = Logger(subsystem: Brand.bundleID, category: "article-reads")

    // MARK: Rules (pure, for the unit tests and the web chat to match)

    struct Stored: Equatable {
        var since: Int64?
        var readUpTo: Int64?
        var ids: [String]
    }

    /// The account data's content; junk is ignored, each ID once, in order.
    nonisolated static func parse(_ content: [String: Any]?) -> Stored {
        let since = (content?["since"] as? NSNumber)?.int64Value
        let readUpTo = (content?["read_up_to_ts"] as? NSNumber)?.int64Value
        var seen = Set<String>()
        let ids = (content?["event_ids"] as? [Any] ?? []).compactMap { $0 as? String }
            .filter { $0.hasPrefix("$") && seen.insert($0).inserted }
        return Stored(since: since, readUpTo: readUpTo, ids: ids)
    }

    /// The content to write: other keys stay as they were.
    nonisolated static func content(_ base: [String: Any]?, _ stored: Stored) -> [String: Any] {
        var result = base ?? [:]
        if let since = stored.since { result["since"] = NSNumber(value: since) }
        if let readUpTo = stored.readUpTo { result["read_up_to_ts"] = NSNumber(value: readUpTo) }
        result["event_ids"] = stored.ids
        return result
    }

    /// An article on the Blog room's main timeline, from a /messages event; nil for anything else
    /// (a thread reply, an edit, a redacted or plain message).
    nonisolated static func article(_ event: [String: Any]) -> Article? {
        guard let id = event["event_id"] as? String,
              let content = event["content"] as? [String: Any],
              let field = content["de.iphoneblog.article"] as? [String: Any],
              content["m.relates_to"] == nil,
              let ts = (event["origin_server_ts"] as? NSNumber)?.int64Value else { return nil }
        let key = (field["link"] as? String).flatMap(URL.init(string:)).map(DiscussionStore.key(for:))
        return Article(id: id, ts: ts, published: (field["published_ts"] as? NSNumber)?.int64Value, key: key)
    }

    nonisolated static func isRead(_ article: Article, _ stored: Stored, read: Set<String>) -> Bool {
        let since = stored.since ?? .max
        return article.ts < since || (article.published ?? article.ts) < since
            || article.ts <= stored.readUpTo ?? .min || read.contains(article.id)
    }

    /// The newest article below which every article is read (itself included): where
    /// `read_up_to_ts` and the receipt go. `newestFirst` is the whole window after the current
    /// `read_up_to_ts`; nil when its oldest article is unread or there is none.
    nonisolated static func allReadUpTo(newestFirst: [Article], _ stored: Stored, read: Set<String>) -> Article? {
        var target: Article?
        for article in newestFirst.reversed() {
            guard isRead(article, stored, read: read) else { break }
            target = article
        }
        return target
    }

    /// The list after `read_up_to_ts` moved to `target`: only articles newer than it stay. IDs
    /// the window does not hold are older or no article, and go too.
    nonisolated static func pruned(_ ids: [String], newestFirst: [Article], target: String?) -> [String] {
        let newer: [Article]
        if let target, let index = newestFirst.firstIndex(where: { $0.id == target }) {
            newer = Array(newestFirst[..<index])
        } else {
            newer = newestFirst
        }
        let keep = Set(newer.map(\.id))
        return ids.filter { keep.contains($0) }
    }

    // MARK: Session

    func attach(to session: ChatSession, roomID: String) {
        guard self.session !== session || self.roomID != roomID else { return }
        self.session = session
        self.roomID = roomID
        Self.current = self
        reload(force: true)
        // A new article may come while the app is open; the tab, the foreground and a page load
        // also look again.
        foreground = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                self?.reload(force: true)
            }
        }
    }

    func stop() {
        timer?.cancel()
        if let foreground { NotificationCenter.default.removeObserver(foreground) }
        foreground = nil
        loading?.cancel()
        flushTask?.cancel()
        if Self.current === self { Self.current = nil }
        session = nil
        unreadKeys = []
        unreadCount = 0
    }

    // MARK: Reading what is read

    /// Reads the list, the receipt and the newest articles again: at most every 10 seconds
    /// unless forced.
    func reload(force: Bool = false) {
        if !force, let lastLoad, Date().timeIntervalSince(lastLoad) < 10 { return }
        if loading != nil { if force { reloadAgain = true }; return }
        lastLoad = Date()
        loading = Task { [weak self] in
            await self?.load()
            guard let self else { return }
            loading = nil
            if reloadAgain { reloadAgain = false; reload(force: true) }
        }
    }

    private func load() async {
        guard let session, let roomID, let path = Self.path(userID: session.userID, roomID: roomID) else { return }
        // The list first: `since` bounds how far back the articles are read.
        var stored: [String: Any]
        do {
            let data = try await session.api("GET", path)
            stored = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        } catch {
            guard session.lastAPIStatus == 404 else { return }
            stored = [:]
        }
        var parsed = Self.parse(stored)
        if parsed.since == nil {
            // The account's first count: every article so far starts read (rule 12).
            parsed.since = Int64(Date().timeIntervalSince1970 * 1000)
            stored = Self.content(stored, parsed)
            guard await put(stored, path: path) else { return }
        }
        content = stored
        await loadReceipt(session: session, roomID: roomID)
        let bound = max(parsed.since ?? 0, parsed.readUpTo ?? 0)
        guard let (articles, complete) = await articles(after: bound, session: session, roomID: roomID) else { return }
        window = articles
        windowComplete = complete
        for (key, wasOpened) in pendingKeys {
            guard let id = articles.first(where: { $0.key == key })?.id else { continue }
            if !pending.contains(id) { pending.append(id) }
            if wasOpened, !opened.contains(id) { opened.append(id) }
        }
        pendingKeys = [:]
        publish()
        if !pending.isEmpty || !opened.isEmpty || (complete && Self.allReadUpTo(newestFirst: articles, parsed, read: readSet) != nil) {
            scheduleFlush(after: .zero)
        }
    }

    /// The newer of the account's main and unthreaded receipts in the Blog room, public or
    /// private, any device.
    private func loadReceipt(session: ChatSession, roomID: String) async {
        guard let room = try? session.client.getRoom(roomId: roomID) else { return }
        var best: (String, Int64)?
        for type in [ReceiptType.read, .readPrivate] {
            for thread in [ReceiptThread.main, .unthreaded] {
                guard let receipt = try? await room.loadUserReceipt(receiptType: type, thread: thread, userId: session.userID),
                      let ts = await eventTime(receipt.eventId, roomID: roomID, session: session) else { continue }
                if ts > best?.1 ?? .min { best = (receipt.eventId, ts) }
            }
        }
        if let best {
            receiptID = best.0
            receiptTs = best.1
        }
    }

    private func eventTime(_ eventID: String, roomID: String, session: ChatSession) async -> Int64? {
        if eventID == receiptID, let receiptTs { return receiptTs }
        if let known = window.first(where: { $0.id == eventID }) { return known.ts }
        guard let room = Self.encode(roomID), let event = Self.encode(eventID),
              let data = try? await session.api("GET", "/_matrix/client/v3/rooms/\(room)/event/\(event)"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (json["origin_server_ts"] as? NSNumber)?.int64Value
    }

    /// The Blog room's articles newer than `bound`, newest first, and whether the walk back reached
    /// `bound` (else it stopped at its page limit). Nil when the server did not answer.
    private func articles(after bound: Int64, session: ChatSession, roomID: String) async -> ([Article], Bool)? {
        guard let room = Self.encode(roomID) else { return nil }
        let filter = #"{"types":["m.room.message"],"lazy_load_members":true}"#
        let encodedFilter = filter.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        var from: String?
        var result: [Article] = []
        for _ in 0..<20 {
            var path = "/_matrix/client/v3/rooms/\(room)/messages?dir=b&limit=100&filter=\(encodedFilter)"
            if let from, let token = from.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { path += "&from=\(token)" }
            guard let data = try? await session.api("GET", path),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            let chunk = json["chunk"] as? [[String: Any]] ?? []
            for event in chunk {
                let ts = (event["origin_server_ts"] as? NSNumber)?.int64Value ?? .max
                if ts <= bound { return (result, true) }
                if let article = Self.article(event) { result.append(article) }
            }
            guard !chunk.isEmpty, let end = json["end"] as? String else { return (result, true) }
            from = end
        }
        return (result, false)
    }

    private var readSet: Set<String> { Set(Self.parse(content).ids + pending) }

    private func publish() {
        let stored = Self.parse(content)
        let read = readSet
        let unread = window.filter { !Self.isRead($0, stored, read: read) }
        let keys = Set(unread.compactMap(\.key))
        if keys != unreadKeys { unreadKeys = keys }
        if unread.count != unreadCount { unreadCount = unread.count }
    }

    // MARK: Marking read

    /// A card left the screen upwards (`opened` false), or an article's page opened: by its
    /// address. An article the window does not hold is read already, or newer than the last look:
    /// an opened one is looked for again.
    func read(article url: URL, opened: Bool) {
        let key = DiscussionStore.key(for: url)
        guard key != "/" else { return }
        if let id = window.first(where: { $0.key == key })?.id {
            read(eventID: id, opened: opened)
        } else if opened || loading != nil {
            pendingKeys[key] = opened || pendingKeys[key] == true
            if opened { reload(force: true) }
        }
    }

    /// An article read by its root event: its discussion opened (a push, a mention, a link) or
    /// its card scrolled past (`opened` false). Opened, the receipt goes on it.
    func read(eventID: String, opened: Bool = true) {
        if opened, !self.opened.contains(eventID) { self.opened.append(eventID) }
        guard opened || !readSet.contains(eventID) else { return }
        if !readSet.contains(eventID) { pending.append(eventID) }
        publish()
        scheduleFlush(after: .seconds(1))
    }

    /// Several reads in a row (scrolling) go to the server as one write.
    private func scheduleFlush(after delay: Duration) {
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    /// The server's newest list plus the reads made here; the receipt moves when it can, and the
    /// IDs at or below it go. On failure the reads stay pending for the next try.
    private func flush() async {
        guard let session, let roomID, let path = Self.path(userID: session.userID, roomID: roomID) else { return }
        let base: [String: Any]
        do {
            let data = try await session.api("GET", path)
            base = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        } catch {
            guard session.lastAPIStatus == 404 else { return retryLater() }
            base = [:]
        }
        let server = Self.parse(base)
        let local = Self.parse(content)
        var stored = Stored(since: server.since ?? local.since ?? Int64(Date().timeIntervalSince1970 * 1000),
                            readUpTo: [server.readUpTo, local.readUpTo].compactMap { $0 }.max(), ids: server.ids)
        let sent = pending
        let openedNow = opened
        for id in sent where !stored.ids.contains(id) { stored.ids.append(id) }
        // Where the receipt goes: the newest of the article all below which are read and the
        // articles opened here.
        var trim: Int?
        if windowComplete, let target = Self.allReadUpTo(newestFirst: window, stored, read: Set(stored.ids)) {
            stored.readUpTo = max(stored.readUpTo ?? .min, target.ts)
            stored.ids = Self.pruned(stored.ids, newestFirst: window, target: target.id)
            trim = window.firstIndex(of: target)
            want(receiptOn: target.id, ts: target.ts)
        }
        for id in openedNow {
            if let ts = await eventTime(id, roomID: roomID, session: session) { want(receiptOn: id, ts: ts) }
        }
        let new = Self.content(base, stored)
        if server != stored {
            guard await put(new, path: path) else { return retryLater() }
        }
        content = new
        if let trim { window = Array(window[..<trim]) }
        pending.removeAll { sent.contains($0) }
        opened.removeAll { openedNow.contains($0) }
        publish()
        await sendReceipt(session: session, roomID: roomID)
    }

    /// The receipt still to send, if newer than the one on the server.
    private var wantedReceipt: (id: String, ts: Int64)?

    private func want(receiptOn id: String, ts: Int64) {
        if ts > max(wantedReceipt?.ts ?? .min, receiptTs ?? .min) { wantedReceipt = (id, ts) }
    }

    /// A receipt never moves back; a failed one is tried again with the next write.
    private func sendReceipt(session: ChatSession, roomID: String) async {
        guard let wanted = wantedReceipt else { return }
        guard wanted.ts > receiptTs ?? .min else { wantedReceipt = nil; return }
        guard let room = try? session.client.getRoom(roomId: roomID) else { return }
        do {
            try await room.sendSingleReceipt(receiptType: .read, thread: .main, eventId: wanted.id)
            receiptID = wanted.id
            receiptTs = wanted.ts
            if wantedReceipt?.id == wanted.id { wantedReceipt = nil }
        } catch {
            log.error("receipt failed: \(error.localizedDescription, privacy: .public)")
            retryLater()
        }
    }

    private func retryLater() { scheduleFlush(after: .seconds(30)) }

    private func put(_ content: [String: Any], path: String) async -> Bool {
        guard let session, let body = try? JSONSerialization.data(withJSONObject: content) else { return false }
        do {
            _ = try await session.api("PUT", path, body: body)
            return true
        } catch {
            log.error("account data write failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    nonisolated static func path(userID: String, roomID: String) -> String? {
        guard let user = encode(userID), let room = encode(roomID) else { return nil }
        return "/_matrix/client/v3/user/\(user)/rooms/\(room)/account_data/\(eventType)"
    }

    nonisolated private static func encode(_ part: String) -> String? {
        part.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#")))
    }
}
