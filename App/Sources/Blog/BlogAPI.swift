import CryptoKit
import Foundation
import IBChatKit
import UIKit

/// The JSON the article bot writes on the Matrix host (2026-11-14_interfaces.md, "Matrix Blog
/// feed" and "Matrix at chat.iphoneblog.de"). Read with the account's Matrix token since
/// 2026-11-30; signed out there is no blog.
enum GuestAPI {
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    /// links.json: every article thread ever posted, by the article's URL.
    struct Links: Decodable {
        let links: [String: String]
    }

    struct ThreadPage: Decodable {
        let root: Thread
        let replies: [Reply]
        let next: String?
    }

    /// One article thread, as in threads.json.
    struct Thread: Decodable {
        let rootEventId: String
        let title: String
        let link: String?
        let imageUrl: String?
        let teaser: String?
        let publishedTs: Int64
        let replyCount: Int
        let latestReplyTs: Int64?
        let lastRepliers: [Replier]?
        /// The article's video, played in the card (blog-card-video.md); nil without one. The
        /// files carry the backfilled cards' videos too, so no Matrix edit needs reading here.
        let video: CardVideo?

        /// Names only: the server shows no avatars (Synapse's media needs a token).
        struct Replier: Decodable {
            let name: String
        }

    }

    /// A reply in a thread file, oldest first.
    struct Reply: Decodable {
        let eventId: String
        let ts: Int64
        let senderName: String
        let body: String
        /// "m.text", "m.image", …; a picture's or file's body says to see it in the app.
        let msgtype: String?
        /// Sanitized on the server with the website's allowlist (ReplyHTML).
        let formattedBody: String?
        /// A picture, copied by the server to a public address (EXIF stripped, max 800×600).
        let media: Media?
        /// A reply the bot erased with its account (DeletedAccounts): `{"event_id", "ts",
        /// "deleted": true}`, no sender and no body. It reads "Account wurde gelöscht".
        let deleted: Bool
        /// Who wrote it, as the export hashes the account with the thread's root (ios#490):
        /// `DiscussionStore.senderHash`. Nil in a file from before, and for a deleted reply.
        let senderHash: String?

        private enum CodingKeys: String, CodingKey {
            case eventId, ts, senderName, body, msgtype, formattedBody, media, deleted, senderHash
        }

        /// A reply of the reader's own, shown before the server has it (EpisodeCommentsSheet).
        init(eventId: String, ts: Int64, senderName: String, body: String, msgtype: String?,
             formattedBody: String?, media: Media?, deleted: Bool = false, senderHash: String? = nil) {
            self.eventId = eventId
            self.ts = ts
            self.senderName = senderName
            self.body = body
            self.msgtype = msgtype
            self.formattedBody = formattedBody
            self.media = media
            self.deleted = deleted
            self.senderHash = senderHash
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            eventId = try c.decode(String.self, forKey: .eventId)
            ts = try c.decode(Int64.self, forKey: .ts)
            deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
            senderHash = deleted ? nil : try c.decodeIfPresent(String.self, forKey: .senderHash)
            if deleted {
                senderName = DeletedAccounts.anonName
                body = DeletedAccounts.placeholder
                msgtype = nil
                formattedBody = nil
                media = nil
            } else {
                // The writer's name never with the server part (#456): the server writes the full
                // user ID when it finds no display name (right after a first comment, until the
                // file is written again). A full ID reads "@name"; a real name stays as it is.
                senderName = UserIDText.shortening(try c.decode(String.self, forKey: .senderName))
                body = try c.decode(String.self, forKey: .body)
                msgtype = try c.decodeIfPresent(String.self, forKey: .msgtype)
                formattedBody = try c.decodeIfPresent(String.self, forKey: .formattedBody)
                media = try c.decodeIfPresent(Media.self, forKey: .media)
            }
        }
    }

    struct Media: Decodable, Equatable {
        let url: URL
        let w: Int?
        let h: Int?
        let thumbnailUrl: URL?
        let thumbnailW: Int?
        let thumbnailH: Int?
    }
}

extension Date {
    init(milliseconds: Int64) { self.init(timeIntervalSince1970: TimeInterval(milliseconds) / 1000) }
}


/// Finds and reads an article's discussion: the article URL's PATH leads through links.json to
/// the thread's root event, the thread file holds the title, the count and the replies.
/// Signed in or not, the header comes from here; signed in, the replies come from Matrix.
@MainActor
final class DiscussionStore {
    static let shared = DiscussionStore()

    private var byPath: [String: String] = [:]

    /// Comments deleted on this phone, by event ID, with when: the bot writes the thread file
    /// anew within a minute, and until then the file still holds them. A deleted comment showed
    /// again under the article (ios#476, testers 2026-12-19). Kept for `deletedFor`, then the
    /// file has caught up.
    private var deleted: [String: Date] = [:]
    static let deletedFor: TimeInterval = 10 * 60
    /// A comment was deleted here or a discussion closed: a comments list reads its thread again.
    static let changed = Notification.Name("DiscussionStore.changed")

    func noteDeleted(_ eventID: String, now: Date = .now) {
        deleted[eventID] = now
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    /// A discussion closed: what was written or deleted in it shows under the article.
    func discussionClosed() { NotificationCenter.default.post(name: Self.changed, object: self) }

    /// **The people this account blocked** (Matrix's ignore list), by user ID: their comments
    /// leave every list drawn from the public files too (ios#490, App Review 1.2), as the
    /// server already leaves them out of the conversation views. Empty while signed out.
    private(set) var blocked: Set<String> = []

    func setBlocked(_ userIDs: Set<String>) {
        guard userIDs != blocked else { return }
        blocked = userIDs
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    /// The export's `sender_hash` (decision, 2026-12-19): the first 16 hex characters of
    /// SHA-256(thread root + "\n" + user ID). Salted per thread, so the public files carry no
    /// account and no hash that follows a person across articles.
    nonisolated static func senderHash(root: String, userID: String) -> String {
        SHA256.hash(data: Data("\(root)\n\(userID)".utf8)).map { String(format: "%02x", $0) }.joined().prefix(16).lowercased()
    }

    /// The file's replies without those deleted on this phone in the last `deletedFor`, and
    /// without those of the people blocked here. A reply without a hash (a file from before the
    /// export had one) is never hidden as blocked.
    nonisolated static func shown(_ replies: [GuestAPI.Reply], deleted: [String: Date], blocked: Set<String> = [],
                                  root: String = "", now: Date = .now) -> [GuestAPI.Reply] {
        let hidden = Set(blocked.map { senderHash(root: root, userID: $0) })
        return replies.filter { reply in
            if let hash = reply.senderHash, hidden.contains(hash) { return false }
            return deleted[reply.eventId].map { now.timeIntervalSince($0) >= deletedFor } ?? true
        }
    }

    /// The file's replies, without the ones deleted here or by people blocked here.
    func replies(_ page: GuestAPI.ThreadPage, now: Date = .now) -> [GuestAPI.Reply] {
        deleted = deleted.filter { now.timeIntervalSince($0.value) < Self.deletedFor }
        return Self.shown(page.replies, deleted: deleted, blocked: blocked, root: page.root.rootEventId, now: now)
    }

    /// How many of the file's replies are hidden here, for the count beside them.
    func hiddenCount(_ page: GuestAPI.ThreadPage, now: Date = .now) -> Int {
        page.replies.count - Self.shown(page.replies, deleted: deleted, blocked: blocked, root: page.root.rootEventId, now: now).count
    }

    /// An article's comments as every list shows them (the end of the article, the comments
    /// screen, a video's comments box and sheet): one loader for all four (ios#396).
    struct Comments {
        let root: String
        /// Nil while the thread has no file yet: the bot writes it within a minute.
        let page: GuestAPI.ThreadPage?
        /// The file's comments, oldest first, without those deleted on this phone.
        let replies: [GuestAPI.Reply]
        /// The file's count, less those deleted on this phone.
        let count: Int
    }

    /// The article's comments. Nil: the article has no thread (only a member's token makes
    /// one); throws when the lookup failed, which is not the same as no comments.
    func comments(for article: URL, token: String?) async throws -> Comments? {
        guard let root = try await rootEventID(for: article, token: token) else { return nil }
        return await comments(root: root)
    }

    /// A thread's comments, by its root.
    func comments(root: String) async -> Comments {
        guard let page = try? await thread(root) else { return Comments(root: root, page: nil, replies: [], count: 0) }
        let replies = replies(page)
        return Comments(root: root, page: page, replies: replies, count: max(replies.count, page.root.replyCount - hiddenCount(page)))
    }
    private var loadedAt: Date?
    /// The account's Matrix token, nil while signed out. The server answers the Blog files
    /// (links.json, threads/, media/) only with one (Thorsten, 2026-11-30: signed out, no blog).
    var token: () -> String? = { nil }
    /// A fresh token after a Blog file refused one, once (#328).
    var refresh: TokenRetry.Refresh = { _ in .refused }
    private let base: URL
    private let session: URLSession

    init(base: URL = DiscussionStore.defaultBase, session: URLSession = .shared) {
        self.base = base
        self.session = session
        NotificationCenter.default.addObserver(forName: ChatKitEvents.messageDeleted, object: nil, queue: .main) { [weak self] note in
            guard let eventID = note.userInfo?["eventID"] as? String else { return }
            MainActor.assumeIsolated { self?.noteDeleted(eventID) }
        }
    }

    /// The API; debug builds may point elsewhere for screenshots and tests.
    nonisolated static var defaultBase: URL {
        #if DEBUG
        if let override = TestSwitches.value("IPHONEBLOG_BLOG_API"), let url = URL(string: override) {
            return url
        }
        #endif
        return URL(string: Brand.blogAPIURL)! // swiftlint:disable:this force_unwrapping
    }

    /// The path an article is matched by: the permalink's decoded path, lower case, with one
    /// trailing slash. Host, query (app=1) and fragment do not count; beta and www lead to the
    /// same thread.
    nonisolated static func key(for url: URL) -> String {
        var path = url.path(percentEncoded: false).lowercased()
        if path.isEmpty { path = "/" }
        while path.hasSuffix("//") { path.removeLast() }
        if !path.hasSuffix("/") { path += "/" }
        return path
    }

    /// The thread's root event for an article. Signed in (`token`), the server makes the thread
    /// if the article has none yet (`POST article-thread`, idempotent per post); signed out, the
    /// app tries the same call without a token and else reads links.json. Nil: no thread, and
    /// none could be made. Throws when neither answers.
    /// 2026-11-14_interfaces.md, "article-thread".
    func rootEventID(for articleURL: URL, token: String?) async throws -> String? {
        let key = Self.key(for: articleURL)
        if let root = byPath[key] { return root }
        do {
            if let root = try await articleThread(articleURL, token: token) {
                byPath[key] = root
                return root
            }
        } catch {
            // Signed in, the server's answer counts; links.json is only the reader's way in.
            if token != nil, (error as? URLError)?.code != .notConnectedToInternet { throw error }
        }
        if let loadedAt, Date().timeIntervalSince(loadedAt) < 60 { return byPath[key] }
        try await loadLinks()
        return byPath[key]
    }

    /// `POST article-thread`. Nil when the server refuses the call (no token) or knows no such
    /// article; throws on a network or server error.
    private func articleThread(_ articleURL: URL, token: String?) async throws -> String? {
        var request = URLRequest(url: Self.articleThreadURL(base: base))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(["url": Self.canonical(articleURL).absoluteString])
        for attempt in 0..<3 {
            let (data, response) = try await send(request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200:
                return try GuestAPI.decoder.decode(ArticleThread.self, from: data).rootEventId
            case 401, 403, 404:
                return nil
            case 429, 502, 503:
                guard attempt < 2 else { throw URLError(.badServerResponse) }
                let wait = (try? JSONDecoder().decode(RetryAfter.self, from: data))?.retryAfterMs ?? 1000
                try await Task.sleep(for: .milliseconds(min(wait, 5000)))
            default:
                throw URLError(.badServerResponse)
            }
        }
        throw URLError(.badServerResponse)
    }

    private struct ArticleThread: Decodable { let rootEventId: String }
    private struct RetryAfter: Decodable {
        let retryAfterMs: Int
        enum CodingKeys: String, CodingKey { case retryAfterMs = "retry_after_ms" }
    }

    /// `…/_iphoneblog/v1/blog` → `…/_iphoneblog/v1/article-thread`.
    nonisolated static func articleThreadURL(base: URL) -> URL {
        base.deletingLastPathComponent().appending(path: "article-thread")
    }

    /// The article's own address, as the server wants it: www.iphoneblog.de, no query, no
    /// fragment. The web view may be on beta with app=1.
    nonisolated static func canonical(_ url: URL) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.iphoneblog.de"
        components.path = key(for: url)
        return components.url ?? url
    }

    private func loadLinks() async throws {
        let (data, response) = try await send(authorized(base.appending(path: "links.json")))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let links = try GuestAPI.decoder.decode(GuestAPI.Links.self, from: data)
        byPath = Self.index(links)
        loadedAt = Date()
    }

    /// A request for a Blog file (or a reply's picture), with the token when there is one.
    func authorized(_ url: URL) -> URLRequest {
        Self.request(url, token: token())
    }

    /// A Blog file request; with a token, an expired one gets one fresh one (#328).
    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard let header = request.value(forHTTPHeaderField: "Authorization"), header.hasPrefix("Bearer ") else {
            return try await session.data(for: request)
        }
        return try await TokenRetry.send(token: String(header.dropFirst(7)), refresh: refresh,
                                         status: { ($0.1 as? HTTPURLResponse)?.statusCode ?? 0 }) { [session] token in
            var request = request
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return try await session.data(for: request)
        }
    }

    nonisolated static func request(_ url: URL, token: String?) -> URLRequest {
        var request = URLRequest(url: url)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// A reply's picture from the Blog files, with the token.
    func image(_ url: URL) async -> UIImage? {
        guard let (data, response) = try? await send(authorized(url)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return UIImage(data: data)
    }

    /// links.json → path key → root event.
    nonisolated static func index(_ links: GuestAPI.Links) -> [String: String] {
        var map: [String: String] = [:]
        for (article, root) in links.links {
            if let url = URL(string: article) { map[key(for: url)] = root }
        }
        return map
    }

    /// The thread file: title, link, count and the newest replies, oldest first.
    func thread(_ rootEventID: String) async throws -> GuestAPI.ThreadPage {
        guard let url = Self.threadURL(base: base, rootEventID: rootEventID) else { throw URLError(.badURL) }
        // Never the phone's copy: the server writes the file anew a few seconds after a reply,
        // and a cached copy hid a comment just sent (Thorsten, 2026-12-09).
        var request = authorized(url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await send(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.fileDoesNotExist) }
        return try GuestAPI.decoder.decode(GuestAPI.ThreadPage.self, from: data)
    }

    /// Validated thread JSON URL: rejects path traversal or malformed event IDs.
    nonisolated static func threadURL(base: URL, rootEventID: String) -> URL? {
        guard ChatLink.isValidEventID(rootEventID) else { return nil }
        // appending(path:) encodes the event ID's "$" as %24; isValidEventID forbids "/" and "..".
        return base.appending(path: "threads").appending(path: "\(rootEventID).json")
    }
}
