import Foundation
import OSLog
import SwiftUI

/// One search for the blog and #one (ADR-0010 in the WordPress repository): posts, #one posts,
/// links, video passages, chat messages and the Blog's discussions, ranked against each other by
/// the server. `GET <homeserver>/_iphoneblog/v1/search`, with the app's Matrix token when signed
/// in; the server decides from the token what the reader may see. Anonymous readers get posts,
/// links, discussions and #one posts by their teaser ("Nur für #one").

/// One hit, ready to draw: every string and highlight is built off the main thread when the
/// answer arrives, so a row only lays out text while the list scrolls (docs/performance.md).
struct SiteSearchHit: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case post, one, video, link, chat, discussion
        /// The search API's older type for messages imported from Slack; shown like a chat hit
        /// labelled "Slack". Newer answers send `chat` with `origin` "slack" instead.
        case archive
    }

    let id: String
    let kind: Kind
    /// The server's German label: Beitrag, #one, Video, Link, Chat, Diskussion.
    let label: String
    let title: AttributedString
    let snippet: AttributedString
    /// The line under the snippet: who, where, when.
    let meta: String
    let url: URL?
    let deepLink: URL?
    /// For a video: the passage's first second.
    let seconds: Int?
    let roomID: String?
    let eventID: String?
    let threadRoot: String?
    let postID: Int?
    /// A #one post found by someone outside #one: title and teaser only.
    let locked: Bool
    /// "und 3 weitere Antworten" under a thread's hit, "und 1 weitere Stelle" under a video's;
    /// empty when the group has no other match (ADR-0010, "Distinct results").
    var more: String = ""
    /// A post merged with its own video (ADR-0010, "one thing"): the best passage's second and
    /// address. nil for anything else.
    var videoSeconds: Int?
    var videoLink: URL?
    /// The same post's matching discussion replies and the link to one of them; 0 when none.
    var discussionCount: Int = 0
    var discussionLink: URL?
    var discussionRoot: String?
    /// A post that is a #one episode: "video" or "podcast" from the server (ADR-0010,
    /// "Episodes"), or "video" for a post merged with its own video. nil for an article.
    var episode: String?
    /// A chat message imported from Slack (`origin` "slack"): labelled "Slack".
    var isSlack = false

    /// "Im Video ab 12:34" under a merged post; empty without a video.
    var videoLine: String {
        guard let videoSeconds else { return "" }
        return "Im Video ab \(Self.clock(videoSeconds))"
    }

    /// "3 Kommentare" under a merged post; empty without comments (one word, ios#396).
    var discussionLine: String {
        switch discussionCount {
        case ...0: return ""
        case 1: return "1 Kommentar"
        default: return "\(discussionCount) Kommentare"
        }
    }

    /// The merged video as a hit of its own, so a tap opens it the way a video hit opens: an
    /// episode's passage in its episode page, an article's video in the article (ios#479).
    var videoHit: SiteSearchHit? {
        guard let videoSeconds else { return nil }
        var hit = SiteSearchHit(id: id + "#video", kind: .video, label: "Video", title: title, snippet: AttributedString(),
                                meta: "", url: url, deepLink: videoLink ?? url, seconds: videoSeconds, roomID: nil,
                                eventID: nil, threadRoot: nil, postID: postID, locked: locked)
        hit.episode = episode
        return hit
    }

    /// The merged discussion as a hit of its own. Its link names the room and a reply:
    /// `https://chat.iphoneblog.de/#/room/<room_id>/<event_id>` (ADR-0010).
    var discussionHit: SiteSearchHit? {
        guard discussionCount > 0, let link = discussionLink else { return nil }
        let parts = (link.fragment ?? "").split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[0] == "room" else { return nil }
        return SiteSearchHit(id: id + "#discussion", kind: .discussion, label: "Kommentare", title: title,
                             snippet: AttributedString(), meta: "", url: url, deepLink: link, seconds: nil,
                             roomID: parts[1].removingPercentEncoding ?? parts[1],
                             eventID: parts[2].removingPercentEncoding ?? parts[2], threadRoot: discussionRoot,
                             postID: postID, locked: locked)
    }

    /// 754 → "12:34", 3_725 → "1:02:05".
    static func clock(_ seconds: Int) -> String {
        let hours = seconds / 3600, minutes = seconds / 60 % 60, rest = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

/// The filter chips over the list. Each names the server's types it shows. Messages imported
/// from Slack are chat in the community's rooms, so Foyer finds them; they keep their "Slack"
/// label (#310, reversing the separate Slack chip of #273).
enum SiteSearchFilter: String, CaseIterable, Identifiable, Sendable {
    /// The pills' order. Mitglieder stands last (decided 2026-12-29); where the row
    /// is wider than the screen it fades out at its end (SiteSearchScopePills).
    case all, posts, videos, links, chat, members

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Alle"
        case .posts: return "Beiträge"
        // Video and audio: episodes, Kalenderwochen, series; no pictures (#473).
        case .videos: return "Medien"
        case .links: return "Links"
        case .chat: return "Foyer"
        case .members: return "Mitglieder"
        }
    }

    /// Nil: every type the reader may see (the server's default).
    var types: [SiteSearchHit.Kind]? {
        switch self {
        case .all: return nil
        case .posts: return [.post, .one]
        case .videos: return [.video]
        case .links: return [.link]
        // The Blog's discussions are chat too: replies under an article. No `origin`: the
        // imported Slack messages are in (#310).
        case .chat: return [.chat, .discussion]
        // People come from the chat server's directory, not from this search (MemberSearch).
        case .members: return []
        }
    }

    /// The chips a reader sees. In one room (`inRoom`) only Alle: posts, videos and links carry
    /// no room, and Foyer would show what Alle shows. Mitglieder is for #one members, where
    /// the chat server offers it (hub#206).
    static func visible(findsMembers: Bool, inRoom: Bool = false) -> [SiteSearchFilter] {
        inRoom ? [.all] : allCases.filter { $0 != .members || findsMembers }
    }

    /// The chip's number from the answer's per-type counts.
    func count(in counts: [String: Int]) -> Int {
        guard let types else { return counts.filter { $0.key != "slack" }.values.reduce(0, +) }
        return types.reduce(0) { $0 + (counts[$1.rawValue] ?? 0) }
    }
}

/// One answer, decoded and prepared.
struct SiteSearchPage: Sendable, Equatable {
    let total: Int
    let counts: [String: Int]
    let hits: [SiteSearchHit]
}

enum SiteSearchError: Error, Equatable {
    /// 429: more than the server allows from one address.
    case rate
    /// 503: Typesense does not answer.
    case down
    case failed
}

// MARK: - The wire format

/// The answer as the server sends it (ADR-0010, "The public API").
struct SiteSearchResponse: Decodable {
    struct Hit: Decodable { // swiftlint:disable identifier_name
        let id: String
        let type: String
        let label: String?
        let title: String?
        let snippet: String?
        let url: String?
        let deep_link: String?
        let t: Int?
        let room_id: String?
        let event_id: String?
        let thread_root: String?
        let room_name: String?
        let sender_name: String?
        let domain: String?
        let post_id: Int?
        let published: String?
        let locked: Bool?
        /// Other matching documents in this hit's group: replies, video passages (ADR-0010,
        /// "Distinct results"); 0 or missing for posts and links.
        let more: Int?
        /// A post merged with its own video and discussion (ADR-0010, "one thing"); null otherwise.
        let video: MergedVideo?
        /// "video" or "podcast" on an episode's hit (ADR-0010, "Episodes").
        let episode: String?
        let discussion: MergedDiscussion?
        /// "slack" on a chat message imported from Slack (hub#50); missing otherwise.
        let origin: String?
    } // swiftlint:enable identifier_name

    struct MergedVideo: Decodable { // swiftlint:disable identifier_name
        let t: Int?
        let deep_link: String?
        let more: Int?
    }

    struct MergedDiscussion: Decodable {
        let count: Int?
        let deep_link: String?
        /// The article's root event, when the server names it; the link names a reply.
        let thread_root: String?
    } // swiftlint:enable identifier_name

    let total: Int
    let counts: [String: Int]?
    let hits: [Hit]
}

// MARK: - Highlights

/// The server's snippet is HTML-escaped text with `<mark>` around the matched words and nothing
/// else (ADR-0010). This turns it into attributed text: the marks teal and semibold, every
/// other tag dropped, the entities decoded. Pure and Sendable, so it runs off the main thread.
enum SearchMarkup {
    static let markFont = Font.system(size: 15.5, weight: .semibold)

    static func attributed(_ html: String, markFont: Font = markFont) -> AttributedString {
        var result = AttributedString()
        var marked = false
        var rest = Substring(html)
        func append(_ raw: Substring) {
            guard !raw.isEmpty else { return }
            var piece = AttributedString(decode(String(raw)))
            if marked {
                piece.foregroundColor = Theme.teal
                piece.font = markFont
            }
            result.append(piece)
        }
        while let open = rest.firstIndex(of: "<") {
            append(rest[..<open])
            guard let close = rest[open...].firstIndex(of: ">") else {
                append(rest[open...])
                rest = ""
                break
            }
            let tag = rest[rest.index(after: open)..<close].lowercased().trimmingCharacters(in: .whitespaces)
            if tag == "mark" { marked = true } else if tag == "/mark" { marked = false }
            rest = rest[rest.index(after: close)...]
        }
        append(rest)
        return result
    }

    /// The text without its marks, for titles and accessibility.
    static func plain(_ html: String) -> String {
        String(attributed(html).characters)
    }

    static func decode(_ text: String) -> String { HTMLEntities.decode(text, nbsp: " ") }
}

// MARK: - Preparing an answer

extension SiteSearchPage {
    /// Decodes and prepares a page; runs where it is called, so the client calls it off the
    /// main thread.
    static func prepare(_ data: Data) throws -> SiteSearchPage {
        let response = try JSONDecoder().decode(SiteSearchResponse.self, from: data)
        return SiteSearchPage(total: response.total, counts: response.counts ?? [:], hits: prepare(response.hits))
    }

    /// Ready to draw, each once; also for one person's messages (PersonPosts).
    static func prepare(_ hits: [SiteSearchResponse.Hit]) -> [SiteSearchHit] {
        var seen = Set<String>()
        return hits.compactMap { hit -> SiteSearchHit? in
            guard let kind = SiteSearchHit.Kind(rawValue: hit.type), seen.insert(hit.id).inserted else { return nil }
            let isSlack = kind == .archive || (kind == .chat && hit.origin == "slack")
            return SiteSearchHit(
                id: hit.id,
                kind: kind,
                // The server still says "Diskussion"; the app says "Kommentare" (ios#396).
                label: isSlack ? "Slack" : kind == .discussion ? kind.fallbackLabel : hit.label ?? kind.fallbackLabel,
                title: SearchMarkup.attributed(hit.title ?? "", markFont: .system(size: 16, weight: .bold)),
                snippet: SearchMarkup.attributed(hit.snippet ?? ""),
                meta: meta(hit, kind: kind),
                url: hit.url.flatMap(URL.init(string:)),
                deepLink: hit.deep_link.flatMap(URL.init(string:)),
                seconds: hit.t,
                roomID: hit.room_id,
                eventID: hit.event_id,
                threadRoot: hit.thread_root,
                postID: hit.post_id,
                locked: hit.locked ?? false,
                more: moreLine(hit.more ?? 0, kind: kind),
                videoSeconds: hit.video?.t,
                videoLink: hit.video?.deep_link.flatMap(URL.init(string:)),
                discussionCount: hit.discussion?.count ?? 0,
                discussionLink: hit.discussion?.deep_link.flatMap(URL.init(string:)),
                discussionRoot: hit.discussion?.thread_root,
                // Only the server's field (ADR-0010, "Episodes"): an article with its own video,
                // such as "24 Tage im Dezember", is no #one episode and is not in the episode list
                // (ios#479: "Video nicht gefunden").
                episode: hit.episode,
                isSlack: isSlack)
        }
    }

    /// The group's other matches under the hit: replies for chat and discussions, passages for
    /// a video; nothing at 0 or for other kinds (the search session, 2026-11-21).
    static func moreLine(_ count: Int, kind: SiteSearchHit.Kind) -> String {
        guard count > 0 else { return "" }
        switch kind {
        case .chat, .discussion, .archive:
            return count == 1 ? "und 1 weitere Antwort" : "und \(count) weitere Antworten"
        case .video:
            return count == 1 ? "und 1 weitere Stelle" : "und \(count) weitere Stellen"
        case .post, .one, .link:
            return ""
        }
    }

    private static let dateStyle = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: Locale(identifier: "de_DE"))

    /// "Jana · #one-chat · 17. Nov. 2026", "apple.com · in 4 Beiträgen", "ab 12:34 · 15. Okt. 2026".
    static func meta(_ hit: SiteSearchResponse.Hit, kind: SiteSearchHit.Kind) -> String {
        var parts: [String] = []
        switch kind {
        case .chat, .archive:
            if let name = hit.sender_name, !name.isEmpty { parts.append(name) }
            if let room = hit.room_name, !room.isEmpty { parts.append("#" + room) }
        case .discussion:
            if let name = hit.sender_name, !name.isEmpty { parts.append(name) }
        case .link:
            if let domain = hit.domain, !domain.isEmpty { parts.append(domain) }
        case .video:
            if let seconds = hit.t { parts.append("ab " + Episode.duration(Double(seconds))) }
        case .post, .one:
            break
        }
        if let raw = hit.published, let date = try? Date(raw, strategy: .iso8601) {
            parts.append(date.formatted(dateStyle))
        }
        return parts.joined(separator: " · ")
    }
}

extension SiteSearchHit.Kind {
    var fallbackLabel: String {
        switch self {
        case .post: return "Beitrag"
        case .one: return "#one"
        case .video: return "Video"
        case .link: return "Link"
        case .chat: return "Foyer"
        case .discussion: return "Kommentare"
        case .archive: return "Slack"
        }
    }
}

// MARK: - The client

/// One request to the search API. A token the server refuses (401) is refreshed once; refused
/// again, the search goes out without it, as an anonymous reader's (ADR-0010: "send none to
/// search as anonymous").
struct SiteSearchClient: Sendable {
    let endpoint: URL
    /// The Matrix access token, nil when signed out.
    let token: @Sendable () async -> String?
    /// Makes the SDK refresh an expired token.
    let refresh: @Sendable () async -> Void
    var transport: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await SiteSearchClient.session.data(for: $0) }

    static let limit = 20
    /// The server serves at most five pages (page × limit ≤ 100).
    static let maxPage = 5

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        return URLSession(configuration: config)
    }()

    /// `<homeserver>/_iphoneblog/v1/search`; a debug run may point it at a fixture
    /// (IPHONEBLOG_SEARCH_URL).
    static var defaultEndpoint: URL {
        #if DEBUG
        if let override = TestSwitches.value("IPHONEBLOG_SEARCH_URL"), let url = URL(string: override) {
            return url
        }
        #endif
        let base = MatrixClientFactory.homeserverURL().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return URL(string: base + "/_iphoneblog/v1/search")! // swiftlint:disable:this force_unwrapping
    }

    static let anonymous = SiteSearchClient(endpoint: defaultEndpoint, token: { nil }, refresh: { })

    /// `rooms`: `room=<id>` for each, so the hits come from those rooms only (hub#53; the server
    /// narrows the reader's rights to them and drops posts, videos and links).
    func request(query: String, types: [SiteSearchHit.Kind]?, origin: String? = nil, rooms: [String] = [], page: Int, token: String?) -> URLRequest? {
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return nil }
        var items = [URLQueryItem(name: "q", value: String(query.prefix(200))),
                     URLQueryItem(name: "page", value: String(page)),
                     URLQueryItem(name: "limit", value: String(Self.limit))]
        if let types { items.append(URLQueryItem(name: "types", value: types.map(\.rawValue).joined(separator: ","))) }
        if let origin { items.append(URLQueryItem(name: "origin", value: origin)) }
        items += rooms.prefix(20).map { URLQueryItem(name: "room", value: $0) }
        components.queryItems = items
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    func search(_ query: String, types: [SiteSearchHit.Kind]?, origin: String? = nil, rooms: [String] = [], page: Int) async throws -> SiteSearchPage {
        var token = await token()
        for attempt in 0..<3 {
            guard let request = request(query: query, types: types, origin: origin, rooms: rooms, page: page, token: token) else { throw SiteSearchError.failed }
            let (data, response) = try await transport(request)
            try Task.checkCancellation()
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200:
                return try Self.prepareOffMain(data)
            case 401 where token != nil:
                if attempt == 0 {
                    await refresh()
                    token = await self.token()
                } else {
                    token = nil
                }
            case 429: throw SiteSearchError.rate
            case 503: throw SiteSearchError.down
            default: throw SiteSearchError.failed
            }
        }
        throw SiteSearchError.failed
    }

    /// Not on the main actor: decoding and building the highlights of 20 hits is the one piece of
    /// work per answer worth a frame.
    private static func prepareOffMain(_ data: Data) throws -> SiteSearchPage {
        assert(!Thread.isMainThread, "search answers are prepared off the main thread")
        do { return try SiteSearchPage.prepare(data) } catch { throw SiteSearchError.failed }
    }
}

// MARK: - The model

/// A room the search can be narrowed to (hub#53).
struct SearchRoom: Equatable, Sendable {
    let id: String
    /// Without the "#".
    let name: String
}

/// The search screen's state: the query, the chip, the hits. One per app (AppModel), so the
/// search shows what it showed when it opens again after a hit was opened.
@MainActor
final class SiteSearchModel: ObservableObject {
    enum State: Equatable { case idle, searching, done, failed(SiteSearchError) }

    /// The pause after the last keystroke before a request goes out (ADR-0010, "Speed").
    static let typingPause: Duration = .milliseconds(120)
    static let minimumLength = 2

    @Published var query = "" {
        didSet { if oldValue != query { schedule(pause: true) } }
    }
    @Published var filter: SiteSearchFilter = .all {
        didSet { if oldValue != filter { schedule(pause: false) } }
    }
    /// The room the search was opened from (hub#53): the "Nur dieser Raum" switch narrows the
    /// search to it. nil when it was opened anywhere else; the switch is not shown then.
    @Published private(set) var fromRoom: SearchRoom?
    /// The switch: only hits from `fromRoom`. Off again whenever the search opens from elsewhere.
    @Published var onlyRoom = false {
        didSet {
            guard oldValue != onlyRoom else { return }
            // Posts, videos and links carry no room: in one room only chat is left to filter.
            if onlyRoom, !SiteSearchFilter.visible(findsMembers: findsMembers, inRoom: true).contains(filter) { filter = .all }
            schedule(pause: false)
        }
    }
    @Published private(set) var hits: [SiteSearchHit] = []
    @Published private(set) var counts: [String: Int] = [:]
    @Published private(set) var state: State = .idle
    @Published private(set) var loadingMore = false
    /// Whether the reader is signed in: the empty screen says what the search covers.
    @Published private(set) var signedIn = false
    /// The people found under Mitglieder; `hits` is empty then.
    @Published private(set) var members = MemberSearchPage()
    @Published private var searchMembers: ((String) async throws -> MemberSearchPage)?
    /// Whether the reader can search for people: in #one, and the chat server offers it.
    var findsMembers: Bool { searchMembers != nil }

    private(set) var client: SiteSearchClient
    private var total = 0
    private var page = 1
    private var task: Task<Void, Never>?
    private var moreTask: Task<Void, Never>?
    /// Counts every new search; an answer to an older one is dropped.
    private var generation = 0
    private let log = Logger(subsystem: Brand.bundleID, category: "site-search")

    init(client: SiteSearchClient = .anonymous) {
        self.client = client
    }

    /// The search tab opened; `room` is the room on screen before it, or nil. Another room, or
    /// none, turns the switch off.
    func opened(from room: SearchRoom?) {
        guard room != fromRoom else { return }
        fromRoom = room
        if onlyRoom { onlyRoom = false }
    }

    /// The search button chosen from another tab: a new search, an empty field and no hits
    /// (hub#207, Thorsten 2026-12-24, no "recent searches"). Going back from a hit stays on the
    /// search tab and keeps them.
    func startOver() {
        query = ""
        filter = .all
    }

    /// What `room=` carries: the room, while the switch is on.
    var rooms: [String] {
        guard onlyRoom, let fromRoom else { return [] }
        return [fromRoom.id]
    }

    /// Signed in or out: what the reader may see changes, so the hits go.
    func setAccount(token: (@Sendable () async -> String?)?, refresh: @escaping @Sendable () async -> Void) {
        client = SiteSearchClient(endpoint: client.endpoint, token: token ?? { nil }, refresh: refresh, transport: client.transport)
        signedIn = token != nil
        if !trimmed.isEmpty { schedule(pause: false) }
    }

    /// The search for people; nil outside #one and where the server does not offer it.
    func setMemberSearch(_ search: ((String) async throws -> MemberSearchPage)?) {
        searchMembers = search
        guard filter == .members else { return }
        if search == nil { filter = .all } else { schedule(pause: false) }
    }

    /// Someone blocked from the profile a hit opened goes at once.
    func leaveOut(_ blocked: Set<String>) {
        if members.hits.contains(where: { blocked.contains($0.id) }) { members.hits.removeAll { blocked.contains($0.id) } }
    }

    /// For tests: another transport.
    func setTransport(_ transport: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)) {
        client.transport = transport
    }

    var canLoadMore: Bool { state == .done && hits.count < total && page < SiteSearchClient.maxPage && !loadingMore }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A new search: the older one is cancelled (its request too) and its answer dropped.
    private func schedule(pause: Bool) {
        task?.cancel()
        moreTask?.cancel()
        loadingMore = false
        generation += 1
        if filter == .members { return findMembers(pause: pause) }
        members = MemberSearchPage()
        let term = trimmed
        guard term.count >= Self.minimumLength else {
            hits = []
            counts = [:]
            total = 0
            state = .idle
            return
        }
        state = .searching
        let generation = generation, types = filter.types, rooms = rooms, client = client
        task = Task { [weak self] in
            if pause {
                do { try await Task.sleep(for: Self.typingPause) } catch { return }
            }
            let result: Result<SiteSearchPage, Error>
            do { result = .success(try await client.search(term, types: types, rooms: rooms, page: 1)) } catch { result = .failure(error) }
            self?.finish(result, generation: generation, page: 1)
        }
    }

    private func findMembers(pause: Bool) {
        hits = []
        counts = [:]
        total = 0
        guard let term = MemberSearch.term(query), let search = searchMembers else {
            members = MemberSearchPage()
            state = .idle
            return
        }
        state = .searching
        let generation = generation
        task = Task { [weak self] in
            if pause {
                do { try await Task.sleep(for: MemberSearch.typingPause) } catch { return }
            }
            let result: Result<MemberSearchPage, Error>
            do { result = .success(try await search(term)) } catch { result = .failure(error) }
            guard let self, generation == self.generation else { return }
            switch result {
            case .success(let page):
                members = page
                state = .done
            case .failure(let error):
                if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
                log.error("member search failed: \(String(describing: error), privacy: .public)")
                members = MemberSearchPage()
                state = .failed(error as? SiteSearchError ?? .failed)
            }
        }
    }

    func loadMore() {
        guard canLoadMore else { return }
        loadingMore = true
        let generation = generation, types = filter.types, rooms = rooms, client = client, term = trimmed, next = page + 1
        moreTask = Task { [weak self] in
            let result: Result<SiteSearchPage, Error>
            do { result = .success(try await client.search(term, types: types, rooms: rooms, page: next)) } catch { result = .failure(error) }
            self?.finish(result, generation: generation, page: next)
        }
    }

    private func finish(_ result: Result<SiteSearchPage, Error>, generation: Int, page: Int) {
        guard generation == self.generation else { return }
        if page > 1 { loadingMore = false }
        switch result {
        case .success(let answer):
            self.page = page
            total = answer.total
            counts = answer.counts
            if page == 1 {
                hits = answer.hits
            } else {
                let known = Set(hits.map(\.id))
                hits += answer.hits.filter { !known.contains($0.id) }
            }
            state = .done
        case .failure(let error):
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            log.error("search failed: \(String(describing: error), privacy: .public)")
            if page == 1 {
                hits = []
                state = .failed(error as? SiteSearchError ?? .failed)
            }
        }
    }
}
