import Foundation
import MatrixRustSDK
import OSLog
import UIKit

/// Which blog articles this account has read (ios#414, rules 4 and 12 of hub#102). An article is
/// read once its card was on screen in the Blog list and then left it upwards, or once it was
/// opened (its page from the list, a link or the search, or its discussion from a push or a
/// mention). Opening the Blog tab alone reads nothing.
///
/// Each article is an event on the Blog room's main timeline (the article bot's root, with the
/// `de.iphoneblog.article` field). The state lives on the server, the same for the app and the
/// web chat (chat-web#125):
///
///     room account data of the Blog room
///     type     de.iphoneblog.read_articles
///     content  { "since": 1765790000000, "event_ids": ["$article", …] }   other keys stay
///
/// - `since`: when the account first counted articles (ms). Older articles start read. The first
///   client that finds no `since` writes the current time; nobody changes it afterwards.
/// - `event_ids`: articles read out of order, newer than the main read receipt.
/// - The account's main read receipt in the Blog room goes on the newest article below which
///   every article is read; every ID at or below it leaves the list. So the list stays small,
///   and the server's notification count for the Blog room reaches 0 once all are read (#374).
///
/// An article is unread when its event and its `published_ts` (if any) are no older than
/// `since`, it is newer than the main (or unthreaded) receipt, and its ID is not in the list.
@MainActor
final class ArticleReads: ObservableObject {
    static let eventType = "de.iphoneblog.read_articles"
    /// The session's model while one is signed in; the Blog web views report to it.
    private(set) static weak var current: ArticleReads?

    /// Path keys (DiscussionStore.key) of the unread articles: the dots on the cards.
    @Published private(set) var unreadKeys: Set<String> = []
    /// How many articles are unread: the Blog tab's number.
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
    /// Newest first: the Blog room's articles newer than the receipt and `since`.
    private var window: [Article] = []
    /// The window reaches the receipt or `since`; only then may the receipt move and IDs go.
    private var windowComplete = false
    private var receiptTs: Int64?
    private var receiptID: String?
    private var content: [String: Any]?
    /// Read here and not yet on the server.
    private var pending: [String] = []
    /// Opened pages not yet matched to an article (the window was still loading).
    private var pendingKeys: Set<String> = []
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
        var ids: [String]
    }

    /// The account data's content; junk is ignored, each ID once, in order.
    nonisolated static func parse(_ content: [String: Any]?) -> Stored {
        let since = (content?["since"] as? NSNumber)?.int64Value
        var seen = Set<String>()
        let ids = (content?["event_ids"] as? [Any] ?? []).compactMap { $0 as? String }
            .filter { $0.hasPrefix("$") && seen.insert($0).inserted }
        return Stored(since: since, ids: ids)
    }

    /// The content to write: other keys stay as they were.
    nonisolated static func content(_ base: [String: Any]?, since: Int64, ids: [String]) -> [String: Any] {
        var result = base ?? [:]
        result["since"] = NSNumber(value: since)
        result["event_ids"] = ids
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

    /// Read or not, by every rule but the receipt (the window holds only articles after it).
    nonisolated static func isRead(_ article: Article, since: Int64, read: Set<String>) -> Bool {
        article.ts < since || (article.published ?? article.ts) < since || read.contains(article.id)
    }

    /// The newest article below which every article is read (itself included): the main
    /// receipt's place. `newestFirst` is the whole window after the current receipt; nil when its
    /// oldest article is unread or there is none.
    nonisolated static func receiptTarget(newestFirst: [Article], since: Int64, read: Set<String>) -> String? {
        var target: String?
        for article in newestFirst.reversed() {
            guard isRead(article, since: since, read: read) else { break }
            target = article.id
        }
        return target
    }

    /// The list after the receipt moved to `target`: only articles newer than it stay. IDs the
    /// window does not hold are older than the receipt or no article, and go too.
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
        session?.router.blogBadge = 0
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
        if Self.parse(stored).since == nil {
            // The account's first count: every article so far starts read (rule 12).
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            stored = Self.content(stored, since: now, ids: Self.parse(stored).ids)
            guard await put(stored, path: path) else { return }
        }
        content = stored
        let since = Self.parse(stored).since ?? 0
        await loadReceipt(session: session, roomID: roomID)
        let bound = max(since, receiptTs ?? 0)
        guard let (articles, complete) = await articles(after: bound, session: session, roomID: roomID) else { return }
        window = articles
        windowComplete = complete
        for key in pendingKeys { if let id = articles.first(where: { $0.key == key })?.id { pending.append(id) } }
        pendingKeys = []
        publish()
        if !pending.isEmpty || (complete && Self.receiptTarget(newestFirst: articles, since: since, read: readSet) != nil) {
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
                if ts <= bound || event["event_id"] as? String == receiptID { return (result, true) }
                if let article = Self.article(event) { result.append(article) }
            }
            guard !chunk.isEmpty, let end = json["end"] as? String else { return (result, true) }
            from = end
        }
        return (result, false)
    }

    private var readSet: Set<String> { Set(Self.parse(content).ids + pending) }

    private func publish() {
        let since = Self.parse(content).since ?? .max
        let read = readSet
        let unread = window.filter { !Self.isRead($0, since: since, read: read) }
        let keys = Set(unread.compactMap(\.key))
        if keys != unreadKeys { unreadKeys = keys }
        if unread.count != unreadCount { unreadCount = unread.count }
        if let router = session?.router, router.blogBadge != unread.count { router.blogBadge = unread.count }
    }

    // MARK: Marking read

    /// A card left the screen upwards (`opened` false), or an article's page opened: by its
    /// address. An article the window does not hold is read already, or newer than the last look:
    /// an opened one is looked for again.
    func read(article url: URL, opened: Bool) {
        let key = DiscussionStore.key(for: url)
        guard key != "/" else { return }
        if let id = window.first(where: { $0.key == key })?.id {
            read(eventID: id)
        } else if opened || loading != nil {
            pendingKeys.insert(key)
            if opened { reload(force: true) }
        }
    }

    /// An article's discussion opened (a push, a mention, a link): by its root event.
    func read(eventID: String) {
        guard !readSet.contains(eventID) else { return }
        pending.append(eventID)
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
        let since = server.since ?? Self.parse(content).since ?? Int64(Date().timeIntervalSince1970 * 1000)
        let sent = pending
        var ids = server.ids
        for id in sent where !ids.contains(id) { ids.append(id) }
        var receiptMoved = false
        if windowComplete, let target = Self.receiptTarget(newestFirst: window, since: since, read: Set(ids)) {
            if let room = try? session.client.getRoom(roomId: roomID) {
                do {
                    try await room.sendSingleReceipt(receiptType: .read, thread: .main, eventId: target)
                    receiptMoved = true
                    if let index = window.firstIndex(where: { $0.id == target }) {
                        receiptID = target
                        receiptTs = window[index].ts
                        ids = Self.pruned(ids, newestFirst: window, target: target)
                        window = Array(window[..<index])
                    }
                } catch {
                    log.error("receipt failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        let new = Self.content(base, since: since, ids: ids)
        if Self.parse(base) != Self.parse(new) {
            guard await put(new, path: path) else { return retryLater() }
        }
        content = new
        pending.removeAll { sent.contains($0) }
        publish()
        if receiptMoved { log.info("receipt moved, \(ids.count, privacy: .public) read out of order") }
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
