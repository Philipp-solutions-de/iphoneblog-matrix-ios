import Foundation
import MatrixRustSDK
import OSLog
import UIKit

/// Which blog articles this account has read (ios#414, rules of hub#102 as decided 2026-12-15).
/// An article is read once its card was on screen in the Blog list and then left it upwards, or
/// once it was opened (its page from the list, a link or the search, or its discussion from a
/// push or a mention). Opening the Blog tab alone reads nothing. What is unread stays in this
/// model: no card shows it and no tab counts it (hub#183, hub#102).
///
/// Each article is an event on the Blog room's main timeline (the article bot's root, with the
/// `de.iphoneblog.article` field). What is read lives on the server, the same for the app and the
/// web chat (chat-web#125):
///
///     room account data of the Blog room
///     type     de.iphoneblog.read_articles
///     content  { "up_to": "$article", "read": ["$article", …] }   other keys stay
///
/// - An article is read when it is at or before `up_to` on the timeline, or listed in `read`.
/// - `up_to` moves to the newest article below which every article is read; IDs at or before it
///   leave `read`, so `read` holds only articles read out of order.
/// - The first client that finds no `up_to` sets it to the newest article there is: older articles
///   start read (counted from the account's first sign-in, rule 12).
/// - A **quiet** post counts as read, and `up_to` passes it (hub#166, as chat-web's
///   `articlereads.ts`): the bot posts an older article's thread start without the room mention,
///   mostly when someone first opens its discussion, and that is no new article. The "Neue
///   Artikel" push asks the same (`NotificationPrefs.articleRule`). Nothing new is stored; a
///   client without the rule only keeps a quiet post unread until `up_to` passes it.
///
/// Reading an article also sends the main read receipt in the Blog room on it, if it is newer
/// than the current receipt; so does `up_to`. That clears its notification and those of older
/// articles (#374; receipts cover everything older, accepted by Thorsten). The receipt runs ahead
/// of what was read, so it never says what is unread.
@MainActor
final class ArticleReads: ObservableObject {
    static let eventType = "de.iphoneblog.read_articles"
    /// The session's model while one is signed in; the Blog web views report to it.
    private(set) static weak var current: ArticleReads?

    /// Path keys (DiscussionStore.key) of the unread articles. No view shows them (hub#183).
    @Published private(set) var unreadKeys: Set<String> = []
    /// How many articles are unread. No tab shows it (hub#102).
    @Published private(set) var unreadCount = 0

    struct Article: Equatable {
        let id: String
        /// The event's server time, ms: the timeline's order.
        let ts: Int64
        /// DiscussionStore.key of the article's link; nil without a link.
        let key: String?
        /// Posted without the room mention (`isQuiet`): read from the start.
        var quiet = false
    }

    private weak var session: ChatSession?
    private var roomID: String?
    /// Newest first: the Blog room's articles after `up_to`.
    private var window: [Article] = []
    /// The window reaches `up_to` (or the room's start); only then may `up_to` move.
    private var windowComplete = false
    /// The account data as last read or written, so a write keeps keys we do not know.
    private var content: [String: Any]?
    private var receiptTs: Int64?
    /// Event times looked up, by ID.
    private var times: [String: Int64] = [:]
    /// Read here and not yet on the server.
    private var pending: [String] = []
    /// Read here but not in the window (newer than the last look, or at or before `up_to`):
    /// matched after the next load, by page key or event ID.
    private var pendingKeys: Set<String> = []
    private var pendingIDs: Set<String> = []
    private var loading: Task<Void, Never>?
    private var reloadAgain = false
    private var lastLoad: Date?
    private var flushTask: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var foreground: NSObjectProtocol?
    private let log = Logger(subsystem: Brand.bundleID, category: "article-reads")

    // MARK: Rules (pure, for the unit tests and the web chat to match)

    struct Stored: Equatable {
        var upTo: String?
        var read: [String]
    }

    /// The account data's content; junk is ignored, each ID once, in order.
    nonisolated static func parse(_ content: [String: Any]?) -> Stored {
        let upTo = (content?["up_to"] as? String).flatMap { $0.hasPrefix("$") ? $0 : nil }
        var seen = Set<String>()
        let read = (content?["read"] as? [Any] ?? []).compactMap { $0 as? String }
            .filter { $0.hasPrefix("$") && seen.insert($0).inserted }
        return Stored(upTo: upTo, read: read)
    }

    /// The content to write: other keys stay as they were.
    nonisolated static func content(_ base: [String: Any]?, _ stored: Stored) -> [String: Any] {
        var result = base ?? [:]
        if let upTo = stored.upTo { result["up_to"] = upTo } else { result.removeValue(forKey: "up_to") }
        result["read"] = stored.read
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
        return Article(id: id, ts: ts, key: key, quiet: isQuiet(content))
    }

    /// Whether an article's post told nobody: it says whom it mentions, and that is not the room.
    /// Every announced post has carried `room: true` since the bot's first one, every quiet one an
    /// empty `m.mentions`; a post without the field counts as announced, as before the rule.
    /// `content` is the post's own, as /messages gives it, not an edit's (that mentions nobody).
    nonisolated static func isQuiet(_ content: [String: Any]) -> Bool {
        guard let mentions = content["m.mentions"] as? [String: Any] else { return false }
        return !NotificationPrefs.sameJSON(mentions["room"], true)
    }

    /// The unread articles: after `up_to`, not read and not quiet.
    nonisolated static func unread(_ window: [Article], read: Set<String>) -> [Article] {
        window.filter { !$0.quiet && !read.contains($0.id) }
    }

    /// The newest article below which every article is read or quiet (itself included): where `up_to`
    /// goes. `newestFirst` holds every article after the current `up_to`; nil when its oldest is
    /// unread or there is none.
    nonisolated static func newUpTo(newestFirst: [Article], read: Set<String>) -> Article? {
        var target: Article?
        for article in newestFirst.reversed() {
            guard article.quiet || read.contains(article.id) else { break }
            target = article
        }
        return target
    }

    /// `read` after `up_to` moved to `target`: only articles newer than it stay. IDs the window
    /// does not hold are at or before `up_to`, or no article, and go too.
    nonisolated static func pruned(_ read: [String], newestFirst: [Article], target: String?) -> [String] {
        let newer: [Article]
        if let target, let index = newestFirst.firstIndex(where: { $0.id == target }) {
            newer = Array(newestFirst[..<index])
        } else {
            newer = newestFirst
        }
        let keep = Set(newer.map(\.id))
        return read.filter { keep.contains($0) }
    }

    /// Where the receipt goes: the newest of the articles read (`ids`, `up_to` among them), if
    /// newer than the current receipt. Nil: no receipt to send.
    nonisolated static func receiptTarget(read ids: [String], times: [String: Int64], current: Int64?) -> String? {
        let newest = ids.compactMap { id in times[id].map { (id, $0) } }.max { $0.1 < $1.1 }
        guard let newest, newest.1 > current ?? .min else { return nil }
        return newest.0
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
        guard var stored = await fetch(path: path, session: session) else { return }
        var parsed = Self.parse(stored)
        if parsed.upTo == nil {
            // The account's first count: every article so far starts read (rule 12).
            guard let newest = await articles(after: nil, session: session, roomID: roomID, first: true) else { return }
            if let top = newest.articles.first {
                times[top.id] = top.ts
                parsed = Stored(upTo: top.id, read: [])
                stored = Self.content(stored, parsed)
                guard await put(stored, path: path) else { return }
            }
        }
        content = stored
        var upTo: (id: String, ts: Int64)?
        if let id = parsed.upTo {
            guard let ts = await eventTime(id, roomID: roomID, session: session) else { return }
            upTo = (id, ts)
        }
        await loadReceipt(session: session, roomID: roomID)
        guard let found = await articles(after: upTo, session: session, roomID: roomID) else { return }
        window = found.articles
        windowComplete = found.complete
        for article in window { times[article.id] = article.ts }
        for article in window where pendingIDs.contains(article.id) || pendingKeys.contains(article.key ?? "") {
            if !pending.contains(article.id) { pending.append(article.id) }
        }
        pendingKeys = []
        pendingIDs = []
        publish()
        let receiptDue = upTo.map { $0.ts > receiptTs ?? .min } ?? false
        if !pending.isEmpty || receiptDue || (windowComplete && Self.newUpTo(newestFirst: window, read: readSet) != nil) {
            scheduleFlush(after: .zero)
        }
    }

    /// The account data; empty when the event does not exist, nil when the call failed.
    private func fetch(path: String, session: ChatSession) async -> [String: Any]? {
        do {
            let data = try await session.api("GET", path)
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        } catch {
            return MatrixREST.status(of: error) == 404 ? [:] : nil
        }
    }

    /// The newest of the account's receipts in the Blog room (main or unthreaded, public or
    /// private, any device): a receipt is sent only past it.
    private func loadReceipt(session: ChatSession, roomID: String) async {
        guard let room = try? session.client.getRoom(roomId: roomID) else { return }
        for type in [ReceiptType.read, .readPrivate] {
            for thread in [ReceiptThread.main, .unthreaded] {
                guard let receipt = try? await room.loadUserReceipt(receiptType: type, thread: thread, userId: session.userID),
                      let ts = await eventTime(receipt.eventId, roomID: roomID, session: session) else { continue }
                if ts > receiptTs ?? .min { receiptTs = ts }
            }
        }
    }

    private func eventTime(_ eventID: String, roomID: String, session: ChatSession) async -> Int64? {
        if let known = times[eventID] { return known }
        guard let room = Self.encode(roomID), let event = Self.encode(eventID),
              let data = try? await session.api("GET", "/_matrix/client/v3/rooms/\(room)/event/\(event)"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ts = (json["origin_server_ts"] as? NSNumber)?.int64Value else { return nil }
        times[eventID] = ts
        return ts
    }

    /// The Blog room's articles after `upTo` (its ID and time), newest first, and whether the walk
    /// back reached it or the room's start (else it stopped at its page limit). `first`: only the
    /// newest article. Nil when the server did not answer.
    private func articles(after upTo: (id: String, ts: Int64)?, session: ChatSession, roomID: String,
                          first: Bool = false) async -> (articles: [Article], complete: Bool)? {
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
                if let upTo {
                    let ts = (event["origin_server_ts"] as? NSNumber)?.int64Value ?? .max
                    if event["event_id"] as? String == upTo.id || ts < upTo.ts { return (result, true) }
                }
                if let article = Self.article(event) {
                    result.append(article)
                    if first { return (result, true) }
                }
            }
            guard !chunk.isEmpty, let end = json["end"] as? String else { return (result, true) }
            from = end
        }
        return (result, false)
    }

    private var readSet: Set<String> { Set(Self.parse(content).read + pending) }

    private func publish() {
        let unread = Self.unread(window, read: readSet)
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
            read(eventID: id)
        } else if opened || loading != nil {
            pendingKeys.insert(key)
            if opened { reload(force: true) }
        }
    }

    /// An article read by its root event: its card scrolled past, its page or its discussion
    /// opened (a push, a mention, a link).
    func read(eventID: String) {
        guard window.contains(where: { $0.id == eventID }) else {
            // Newer than the last look, or read already (at or before `up_to`).
            pendingIDs.insert(eventID)
            reload(force: true)
            return
        }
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

    /// The server's newest list plus the reads made here; `up_to` moves when it can, and the IDs
    /// at or before it go. Then the receipt on the newest article read. On failure the reads stay
    /// pending for the next try.
    private func flush() async {
        guard let session, let roomID, let path = Self.path(userID: session.userID, roomID: roomID) else { return }
        guard let base = await fetch(path: path, session: session) else { return retryLater() }
        let server = Self.parse(base)
        let sent = pending
        var stored = server
        // Another device may have moved `up_to` since: the newer one counts.
        let local = Self.parse(content).upTo
        if let local, local != server.upTo, let localTs = await eventTime(local, roomID: roomID, session: session) {
            var serverTs: Int64?
            if let other = server.upTo { serverTs = await eventTime(other, roomID: roomID, session: session) }
            if localTs > serverTs ?? .min { stored.upTo = local }
        }
        for id in sent where !stored.read.contains(id) { stored.read.append(id) }
        let bound = stored.upTo.flatMap { times[$0] }
        let after = window.filter { $0.ts >= bound ?? .min && $0.id != stored.upTo }
        var trimmed: [Article]?
        if windowComplete, let target = Self.newUpTo(newestFirst: after, read: Set(stored.read)) {
            stored.upTo = target.id
            stored.read = Self.pruned(stored.read, newestFirst: after, target: target.id)
            trimmed = Array(after[..<(after.firstIndex(of: target) ?? after.count)])
        }
        let new = Self.content(base, stored)
        if server != stored {
            guard await put(new, path: path) else { return retryLater() }
        }
        content = new
        if let trimmed { window = trimmed }
        pending.removeAll { sent.contains($0) }
        publish()
        // The receipt on the newest article read, ahead of `up_to` if need be (#374).
        let candidates = sent + [stored.upTo].compactMap { $0 }
        if let target = Self.receiptTarget(read: candidates, times: times, current: receiptTs),
           let room = try? session.client.getRoom(roomId: roomID) {
            do {
                try await room.sendSingleReceipt(receiptType: .read, thread: .main, eventId: target)
                receiptTs = times[target]
            } catch {
                log.error("receipt failed: \(error.localizedDescription, privacy: .public)")
            }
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

    nonisolated private static func encode(_ part: String) -> String? { MatrixREST.segment(part) }
}

