import Foundation
import Network
import os
import UIKit
import WebKit

/// One #one episode, as the WordPress route answers it (spec-ios.md "Data",
/// episodes-route-notes.md): a video, or since 2026-12-04 an audio item, the Sunday
/// "Kalenderwochen" podcast (Thorsten: "Yes" to audio in the Cover Flow), with the blog post's wide
/// image as its poster. The route (agreed with chat-web): video items carry no `kind`; a podcast
/// has `"kind": "podcast"`, `"week"` from its title, `"video_id": null`. An item whose files are
/// all audio is audio too.
struct Episode: Decodable, Identifiable, Equatable, Hashable {
    struct File: Decodable, Equatable, Hashable {
        let url: URL
        let width: Int?
        let height: Int?
        let mime: String?
        let bytes: Int?
        let list: Bool
    }

    struct Caption: Decodable, Equatable, Hashable {
        let lang: String
        let label: String?
        let url: URL
    }

    let postID: Int
    /// Nil for an item without a number (a "Kalenderwoche" item).
    let number: Int?
    let title: String
    let published: String
    let durationS: Int?
    /// The key for "Weiter ab": the video's ID, or "podcast-<post_id>" for a podcast (null there).
    let videoID: String
    let poster: URL?
    let link: URL?
    let notesHTML: String?
    let manifest: URL?
    let files: [File]
    let captions: [Caption]
    let chapters: URL?
    /// Missing for a video; "podcast" (or "audio") for a podcast.
    let kind: String?
    /// A podcast's calendar week ("Kalenderwoche 42: …"), from the route.
    let week: Int?
    /// How many listeners played it in the last 30 days (WordPress #408); nil before the server
    /// holds any numbers, or from a route without them.
    let plays30d: Int?
    /// A blog article's own video that is no #one episode (ios#369): it opens the same video page
    /// and player as an episode, but has no number, no show notes, no "Als Nächstes" and no gate.
    private(set) var isArticleVideo = false

    var id: String { videoID }

    /// A podcast: played as sound, its poster stands where the picture would be.
    var isAudio: Bool {
        kind == "podcast" || kind == "audio" || (!files.isEmpty && files.allSatisfy { $0.mime?.hasPrefix("audio/") == true })
    }

    /// The small line above the title: "KW 42/2026", "Folge 527", or nothing. No "Podcast" on
    /// screen (decided 2026-12-08); the headphones badge and the filter "Audio" say it.
    var kindLabel: String? { isAudio ? weekLabel : numberLabel }

    /// What VoiceOver reads for the kind: "Podcast · KW 42/2026", "Folge 527". The screen drops
    /// "Podcast", the ear still needs it.
    var spokenKindLabel: String? { isAudio ? (["Podcast"] + [weekLabel].compactMap { $0 }).joined(separator: " · ") : numberLabel }

    /// "KW 48/2026", as the web chat writes it (#314): a week number alone is ambiguous. The year
    /// is the ISO week-based year, so the week of 29 Dec 2025 reads "KW 1/2026".
    var weekLabel: String? {
        guard let week else { return nil }
        guard let date = publishedDate else { return "KW \(week)" }
        return "KW \(week)/\(Self.weekYear(week: week, published: date))"
    }

    /// The ISO week-based year of `week`, from the date the episode came out. The route's week is
    /// the title's; a podcast for week 52 that came out in the first days of January belongs to
    /// the year before, and one for week 1 out in late December to the year after.
    static func weekYear(week: Int, published date: Date, calendar: Calendar = isoCalendar) -> Int {
        let parts = calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: date)
        let year = parts.yearForWeekOfYear ?? calendar.component(.year, from: date)
        let dateWeek = parts.weekOfYear ?? week
        if week >= 50, dateWeek <= 3 { return year - 1 }
        if week <= 3, dateWeek >= 50 { return year + 1 }
        return year
    }

    /// ISO 8601 weeks (Monday first, week 1 holds the first Thursday) in Germany's time zone.
    static let isoCalendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }()

    enum CodingKeys: String, CodingKey {
        case postID = "post_id", number, title, published, durationS = "duration_s", videoID = "video_id"
        case poster, link, notesHTML = "notes_html", manifest, files, captions, chapters, kind, week
        case plays30d = "plays_30d"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        postID = try c.decode(Int.self, forKey: .postID)
        number = try c.decodeIfPresent(Int.self, forKey: .number)
        title = try c.decode(String.self, forKey: .title)
        published = try c.decode(String.self, forKey: .published)
        durationS = try c.decodeIfPresent(Int.self, forKey: .durationS)
        videoID = try c.decodeIfPresent(String.self, forKey: .videoID) ?? "podcast-\(postID)"
        poster = try c.decodeIfPresent(URL.self, forKey: .poster)
        link = try c.decodeIfPresent(URL.self, forKey: .link)
        notesHTML = try c.decodeIfPresent(String.self, forKey: .notesHTML)
        manifest = try c.decodeIfPresent(URL.self, forKey: .manifest)
        files = try c.decodeIfPresent([File].self, forKey: .files) ?? []
        captions = try c.decodeIfPresent([Caption].self, forKey: .captions) ?? []
        chapters = try c.decodeIfPresent(URL.self, forKey: .chapters)
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        week = try c.decodeIfPresent(Int.self, forKey: .week)
        plays30d = try c.decodeIfPresent(Int.self, forKey: .plays30d)
    }

    /// A video of a blog article, from what its page reports (`BlogMedia`): the file it plays,
    /// its WebVTT captions, its picture and length. The key starts with "card-": its place is kept
    /// on this device only, never sent to the #one progress service (PlaybackProgress.syncs).
    init(articleVideo src: URL, title: String, article: URL?, poster: URL?, captions: [Caption],
         durationS: Int?, width: Int?, height: Int?) {
        postID = 0
        number = nil
        self.title = title
        published = ""
        self.durationS = durationS
        videoID = "card-article-" + src.absoluteString
        self.poster = poster
        link = article
        notesHTML = nil
        manifest = nil
        files = [File(url: src, width: width, height: height, mime: "video/mp4", bytes: nil, list: true)]
        self.captions = captions
        chapters = nil
        kind = nil
        week = nil
        plays30d = nil
        isArticleVideo = true
    }

    var publishedDate: Date? { Self.iso.date(from: published) }

    /// "Folge 527", or nothing for an item without a number.
    var numberLabel: String? { number.map { "Folge \($0)" } }

    /// "Fr., 14. Nov. 2025": always with the year (#314), as the web chat writes dates.
    var dateLabel: String {
        guard let date = publishedDate else { return "" }
        return Self.dateFormat.string(from: date)
    }

    /// "3. Nov. 2026": the short date in the cover flow's caption, without the weekday (Thorsten,
    /// 2026-12-06, design D), with the year (#314).
    var shortDateLabel: String {
        guard let date = publishedDate else { return "" }
        return Self.shortDateFormat.string(from: date)
    }

    /// The title without a leading "Kalenderwoche 48:", where "KW 48" already stands above it.
    var titleWithoutWeek: String {
        guard let range = title.range(of: #"^Kalenderwoche\s+\d+\s*:\s*"#, options: .regularExpression) else { return title }
        let rest = title[range.upperBound...]
        return rest.isEmpty ? title : String(rest)
    }

    /// German captions first, else the first listed.
    var caption: Caption? { captions.first { $0.lang == "de" } ?? captions.first }

    /// The file to play: a listed one, by height, never by name (remux.mp4 can be the only
    /// listed one, episodes-route-notes.md). 1080 on Wi-Fi, 720 on cellular; nearest below the
    /// target, else the smallest listed above it.
    func file(cellular: Bool) -> File? {
        let listed = files.filter(\.list)
        let target = cellular ? 720 : 1080
        let below = listed.filter { ($0.height ?? 0) <= target }.max { ($0.height ?? 0) < ($1.height ?? 0) }
        return below ?? listed.min { ($0.height ?? .max) < ($1.height ?? .max) }
    }

    private static let iso: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime]
        return format
    }()

    private static let dateFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "de_DE")
        // A fixed pattern: the template "EEE d MMM" comes out as "Di. 17. Nov." or "Di., 17. Nov."
        // depending on the OS's ICU data, and CI and the phones differ.
        format.timeZone = isoCalendar.timeZone
        format.dateFormat = "EEE, d. MMM y"
        return format
    }()

    private static let shortDateFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "de_DE")
        format.timeZone = isoCalendar.timeZone
        format.dateFormat = "d. MMM y"
        return format
    }()

    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600, minutes = total % 3600 / 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

/// The route's answer: newest first; `next` goes back unchanged as `before=`. By plays
/// (`sort=popular`), `next` is null and `next_offset` says where the next page starts.
struct EpisodesPage: Decodable, Equatable {
    let total: Int
    let next: String?
    let episodes: [Episode]
    var nextOffset: Int?

    enum CodingKeys: String, CodingKey {
        case total, next, episodes, nextOffset = "next_offset"
    }

    init(total: Int, next: String?, episodes: [Episode], nextOffset: Int? = nil) {
        self.total = total
        self.next = next
        self.episodes = episodes
        self.nextOffset = nextOffset
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        total = try c.decode(Int.self, forKey: .total)
        next = try c.decodeIfPresent(String.self, forKey: .next)
        episodes = try c.decode([Episode].self, forKey: .episodes)
        nextOffset = try c.decodeIfPresent(Int.self, forKey: .nextOffset)
    }

    /// The entries by plays, most first, a tie newest first (the list is newest first, the sort
    /// stable), as WordPress orders `sort=popular`. All nil or 0 keeps the date order.
    static func byPlays(_ list: [Episode]) -> [Episode] {
        list.enumerated()
            .sorted { ($0.element.plays30d ?? 0, $1.offset) > ($1.element.plays30d ?? 0, $0.offset) }
            .map(\.element)
    }
}

/// A refusal with WordPress's message, when its answer carries one (`{"code","message"}`).
struct EpisodesRefusal: Error, Equatable {
    let kind: EpisodesError
    let message: String?

    static func message(in data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["message"] as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.count > 200 ? nil : trimmed
    }
}

enum EpisodesError: Error, Equatable {
    /// 401: the token was refused.
    case signedOut
    /// 403: the account has no #one.
    case notMember
    /// 404: the chat switch is off, or the route is not deployed yet.
    case unavailable
    /// No network, or it broke off (phlp, 2026-12-05): the list loads again when it is back.
    case offline
    case failed
}

/// Where the episode list comes from: the WordPress route, or the bundled fixture.
protocol EpisodesSource: Sendable {
    func page(before: String?) async throws -> EpisodesPage
    /// A page by plays (`sort=popular`), from `offset` entries in.
    func popularPage(offset: Int) async throws -> EpisodesPage
    /// The first page of what is played now (`sort=trending&kind=video`), in the server's order.
    func trendingVideos() async throws -> EpisodesPage
    /// The first page as it last came, kept on disk; nil when there is none.
    func cachedFirstPage() -> EpisodesPage?
    /// Forgets the kept page: the account may no longer see the episodes.
    func clearCache()
}

extension EpisodesSource {
    /// A source holding its whole list in one page (the fixture): sorted here, in pages of 20.
    func popularPage(offset: Int) async throws -> EpisodesPage {
        let all = EpisodesPage.byPlays(try await page(before: nil).episodes)
        let start = min(offset, all.count), end = min(start + 20, all.count)
        return EpisodesPage(total: all.count, next: nil, episodes: Array(all[start..<end]), nextOffset: end < all.count ? end : nil)
    }

    /// A source without the trending order: the Mediathek keeps its newest-first videos.
    func trendingVideos() async throws -> EpisodesPage { throw EpisodesError.unavailable }

    func cachedFirstPage() -> EpisodesPage? { nil }
    func clearCache() {}
}

/// `GET /wp-json/iphoneblog/v1/one/episodes` with the app's Matrix token as Bearer, checked by
/// WordPress the way web-login checks it (DECISIONS.md). The host is the blog the app shows.
///
/// Beta sits behind the staff gate. The request carries the gate session the Blog web view
/// holds (its cookies for that host) and never follows a redirect: without a session the gate
/// answers 302, which counts as unavailable, not as a sign-in to start. URLSession used to
/// follow it to /oauth2/start, racing the web view's own sign-in (Philip's 500, 2026-11-20).
/// Live has no gate.
struct LiveEpisodesSource: EpisodesSource {
    let token: @Sendable () async -> String?
    /// A fresh token after a 401, once (#328).
    var refresh: TokenRetry.Refresh = { _ in .refused }
    var limit = 60
    /// Replaced in tests.
    var http = LiveEpisodesSource.session

    static var endpoint: URL? { blogEndpoint(path: "/wp-json/iphoneblog/v1/one/episodes") }

    /// A route on the blog the Blog tab shows (the episodes, the video feed).
    static func blogEndpoint(path: String) -> URL? {
        // The blog the Blog tab shows: as BlogTab.startURL, which a debug run may point at the
        // test fixture.
        var blog = Brand.blogWebURL
        #if DEBUG
        if let override = TestSwitches.value("IPHONEBLOG_BLOG_WEB") { blog = override }
        #endif
        guard let base = URL(string: blog), let components = URLComponents(url: base, resolvingAgainstBaseURL: false),
              let host = components.host else { return nil }
        var endpoint = URLComponents()
        endpoint.scheme = components.scheme ?? "https"
        endpoint.host = host
        endpoint.port = components.port
        endpoint.path = path
        return endpoint.url
    }

    /// No redirects, no cookie jar of its own: the gate's cookies are set by hand.
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        return URLSession(configuration: config, delegate: RefuseRedirects(), delegateQueue: nil)
    }()

    /// The Blog web view's cookies for this address (the gate session on beta).
    @MainActor static func webCookies(for url: URL) async -> [HTTPCookie] {
        guard let host = url.host()?.lowercased() else { return [] }
        let all = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        return all.filter { cookie in
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let hostMatches = host == domain || host.hasSuffix("." + domain)
            return hostMatches && url.path().hasPrefix(cookie.path) && (!cookie.isSecure || url.scheme == "https")
        }
    }

    func page(before: String?) async throws -> EpisodesPage {
        let (page, data) = try await fetch(before.map { [URLQueryItem(name: "before", value: $0)] } ?? [])
        if before == nil, let file = Self.cacheFile { try? data.write(to: file, options: .atomic) }
        return page
    }

    /// `sort=popular&offset=N` (WordPress #408): most played first, paged by offset. Not kept on
    /// disk: the hub's cover flow shows the newest.
    func popularPage(offset: Int) async throws -> EpisodesPage {
        try await fetch([URLQueryItem(name: "sort", value: "popular"), URLQueryItem(name: "offset", value: String(offset))]).page
    }

    /// `sort=trending&kind=video`: what is played now, for the iPad's Videos shelf. Its first page
    /// only, not kept on disk.
    func trendingVideos() async throws -> EpisodesPage {
        try await fetch([URLQueryItem(name: "sort", value: "trending"), URLQueryItem(name: "kind", value: "video")]).page
    }

    private func fetch(_ query: [URLQueryItem]) async throws -> (page: EpisodesPage, data: Data) {
        guard let endpoint = Self.endpoint, var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw EpisodesError.failed
        }
        components.queryItems = [URLQueryItem(name: "limit", value: String(limit))] + query
        guard let url = components.url, let token = await token() else { throw EpisodesError.signedOut }
        let cookies = HTTPCookie.requestHeaderFields(with: await Self.webCookies(for: url))
        // An expired token gets one fresh one; a second 401 is the refusal (#328). No answer to the refresh
        // is a lost connection and throws (ios#579).
        let (data, status) = try await TokenRetry.send(token: token, refresh: refresh, status: { $0.1 }) { [http] token in
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            for (field, value) in cookies { request.setValue(value, forHTTPHeaderField: field) }
            let (data, response) = try await http.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        if status == 200 { return (try JSONDecoder().decode(EpisodesPage.self, from: data), data) }
        let kind: EpisodesError
        switch status {
        // The gate, without a session: no episodes, and no sign-in started from here.
        case 300..<400: kind = .unavailable
        case 401: kind = .signedOut
        case 403: kind = .notMember
        case 404: kind = .unavailable
        default: kind = .failed
        }
        throw EpisodesRefusal(kind: kind, message: EpisodesRefusal.message(in: data))
    }
}

extension LiveEpisodesSource {
    /// The first page as the route last answered it, per blog host, so the hub shows the
    /// episodes at once and refreshes them behind (Thorsten, 2026-12-02: "faster (cached?)
    /// loading").
    static var cacheFile: URL? {
        guard let host = endpoint?.host(),
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return caches.appending(path: "episodes-\(host).json")
    }

    func cachedFirstPage() -> EpisodesPage? {
        guard let file = Self.cacheFile, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(EpisodesPage.self, from: data)
    }

    func clearCache() {
        if let file = Self.cacheFile { try? FileManager.default.removeItem(at: file) }
    }
}

/// Hands every redirect back as the response (LiveEpisodesSource).
private final class RefuseRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

/// The bundled fixture (one-tab-design/episodes-fixture.json), for UI tests and while the
/// route is not on the live site (IPHONEBLOG_EPISODES_FIXTURE=1, debug builds). With
/// IPHONEBLOG_EPISODES_LOCAL_VIDEO=1 every file and caption points at the bundled sample, so
/// a test can play; with IPHONEBLOG_EPISODES_LOCAL_VIDEO=portrait at an upright copy of it
/// (hub#184: a portrait video stays upright in full screen), and with =long at a copy of 3:20
/// (ios#505: a slow CI Mac does not reach its end within a test). With IPHONEBLOG_EPISODES_TALL_POSTER=1 the first episode's poster is a
/// portrait picture, not 16:9 (Thorsten, 2026-11-30: such a poster made the page too wide).
struct FixtureEpisodesSource: EpisodesSource {
    var localVideo = false
    /// The upright copy of the sample (IPHONEBLOG_EPISODES_LOCAL_VIDEO=portrait).
    var portraitVideo = false
    /// The long copy of the sample (IPHONEBLOG_EPISODES_LOCAL_VIDEO=long).
    var longVideo = false
    var tallPoster = false
    /// A "Kalenderwochen" podcast in front (kind "audio", a wide poster drawn here, the sample
    /// video's file as its sound), for the app half before the route has one (2026-12-04).
    var podcast = false
    /// The trending order (IPHONEBLOG_EPISODES_TRENDING): "reverse" answers the list oldest
    /// first, "hang" never answers; unset, the source has none.
    var trending: String?

    func trendingVideos() async throws -> EpisodesPage {
        switch trending {
        case "reverse":
            let page = try await page(before: nil)
            return EpisodesPage(total: page.total, next: nil, episodes: page.episodes.reversed())
        case "hang":
            try await Task.sleep(for: .seconds(3600))
            throw EpisodesError.unavailable
        default:
            throw EpisodesError.unavailable
        }
    }

    func page(before: String?) async throws -> EpisodesPage {
        guard let url = Bundle.main.url(forResource: "episodes-fixture", withExtension: "json") else { throw EpisodesError.unavailable }
        var text = try String(contentsOf: url, encoding: .utf8)
        if localVideo, let video = Bundle.main.url(forResource: portraitVideo ? "sample-video-portrait" : longVideo ? "sample-video-long" : "sample-video", withExtension: "mp4"),
           let captions = Bundle.main.url(forResource: "sample-captions.de", withExtension: "vtt") {
            let page = try JSONDecoder().decode(EpisodesPage.self, from: Data(text.utf8))
            for episode in page.episodes {
                for file in episode.files { text = text.replacingOccurrences(of: file.url.absoluteString, with: video.absoluteString) }
                for caption in episode.captions { text = text.replacingOccurrences(of: caption.url.absoluteString, with: captions.absoluteString) }
            }
        }
        if tallPoster, let poster = try JSONDecoder().decode(EpisodesPage.self, from: Data(text.utf8)).episodes.first?.poster {
            let file = FileManager.default.temporaryDirectory.appending(path: "tall-poster.png")
            let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900)).image { context in
                UIColor.systemOrange.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
            }
            try image.pngData()?.write(to: file)
            text = text.replacingOccurrences(of: poster.absoluteString, with: file.absoluteString)
        }
        if podcast, var json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
           var episodes = json["episodes"] as? [[String: Any]] {
            let poster = FileManager.default.temporaryDirectory.appending(path: "podcast-poster.png")
            let image = UIGraphicsImageRenderer(size: CGSize(width: 1250, height: 703)).image { context in
                UIColor(red: 0.18, green: 0.42, blue: 0.45, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 1250, height: 703))
            }
            try image.pngData()?.write(to: poster)
            let sound = Bundle.main.url(forResource: "sample-video", withExtension: "mp4")?.absoluteString
                ?? "https://www.iphoneblog.de/podcast/kw49.mp3"
            episodes.insert([
                "post_id": 91400, "number": NSNull(), "week": 49, "title": "von Vision Pro bis Weihnachtsbaum",
                "kind": "podcast", "published": "2026-12-01T06:00:00Z", "duration_s": 2710, "video_id": NSNull(),
                "poster": poster.absoluteString, "link": "https://www.iphoneblog.de/2026/12/01/kalenderwoche-49/",
                "notes_html": "<p>Die Woche in Apple-Themen.</p>",
                "files": [["url": sound, "mime": "audio/mpeg", "list": true]], "captions": [],
            ], at: 0)
            json["episodes"] = episodes
            return try JSONDecoder().decode(EpisodesPage.self, from: JSONSerialization.data(withJSONObject: json))
        }
        return try JSONDecoder().decode(EpisodesPage.self, from: Data(text.utf8))
    }
}

/// The episode list for the hub and Videos: loads once per appearance, keeps what it had.
@MainActor
final class EpisodesModel: ObservableObject {
    @Published private(set) var episodes: [Episode] = []
    @Published private(set) var total = 0
    @Published private(set) var error: EpisodesError?
    @Published private(set) var hasLoaded = false {
        willSet { if newValue != hasLoaded { EpisodePlayGate.shared.objectWillChange.send() } }
    }
    /// WordPress's own words for a refusal ("No route was found matching the URL and request
    /// method."): for the log only, never on screen (#316: the notice is ours, in German).
    private(set) var serverMessage: String?
    private static let log = Logger(subsystem: Brand.bundleID, category: "episodes")
    /// #one episodes play only after the server has confirmed access in this session: true once
    /// `load()` got the list from the route in this process, false again when a later `load()`
    /// is refused, fails or finds no network. The kept page shows before that, but nothing in it
    /// plays (EpisodePlayer.mayStart, View.waitsForPlaybackConfirmation).
    @Published private(set) var playbackConfirmed = false {
        willSet { if newValue != playbackConfirmed { EpisodePlayGate.shared.objectWillChange.send() } }
    }
    /// Nothing kept on this device and no answer yet: the only wait the hub shows, in the place
    /// where the videos will stand. A kept page shows at once and refreshes quietly (hub#151).
    var waitsForFirstPage: Bool { episodes.isEmpty && !hasLoaded }
    /// Whether a card or a row opens its episode's page: at once from the kept page, since only
    /// playing needs the server's confirmation and the page's play button waits for it. Once a
    /// load was refused or failed, not before a later one confirms.
    var opensPages: Bool { playbackConfirmed || !hasLoaded }
    /// When the last `load()` started, for `loadOnForeground`.
    private var lastLoad: Date?
    /// Loads under way.
    private var loads = 0
    private var next: String?
    private var loadingMore = false
    /// Saved episodes from behind the loaded pages, by post ID (`locate`).
    @Published private var further: [Int: Episode] = [:]
    /// Saved ones the route no longer lists: not asked for again.
    private var gone: Set<Int> = []
    let source: EpisodesSource
    /// The list the #one tab loaded, for the Blog tab: an episode the article page starts plays
    /// in the app's player.
    static weak var current: EpisodesModel?

    init(source: EpisodesSource) {
        self.source = source
        Self.current = self
        // A new list is not confirmed yet: every play control shows so at once.
        EpisodePlayGate.shared.objectWillChange.send()
        // The kept page first: the cover flow stands before the route answers.
        if let cached = source.cachedFirstPage() {
            episodes = cached.episodes
            total = cached.total
            next = cached.next
            prefetchPosters()
        }
    }

    /// The cover flow's posters, loaded before they come into view.
    private func prefetchPosters() {
        PosterCache.shared.prefetch(episodes.prefix(EpisodeCoverFlow.maxCards).compactMap(\.poster))
    }

    /// The source the app uses: the fixture in debug runs that ask for it, else the route.
    static func source(token: @escaping @Sendable () async -> String?,
                       refresh: @escaping TokenRetry.Refresh = { _ in .refused }) -> EpisodesSource {
        #if DEBUG
        let env = TestSwitches.environment
        if env["IPHONEBLOG_EPISODES_FIXTURE"] == "1" {
            let fixture = FixtureEpisodesSource(localVideo: ["1", "portrait", "long"].contains(env["IPHONEBLOG_EPISODES_LOCAL_VIDEO"] ?? ""),
                                                portraitVideo: env["IPHONEBLOG_EPISODES_LOCAL_VIDEO"] == "portrait",
                                                longVideo: env["IPHONEBLOG_EPISODES_LOCAL_VIDEO"] == "long",
                                                tallPoster: env["IPHONEBLOG_EPISODES_TALL_POSTER"] == "1",
                                                podcast: env["IPHONEBLOG_EPISODES_PODCAST"] == "1",
                                                trending: env["IPHONEBLOG_EPISODES_TRENDING"])
            // Access ends while the app runs (#264): the list until the app first goes to the
            // background, a refusal after that.
            if env["IPHONEBLOG_EPISODES_REFUSE_AFTER_BACKGROUND"] == "1" { return RefusesAfterBackgroundSource(fixture: fixture) }
            return fixture
        }
        // A route that refuses, as beta's did for every member (IPHONEBLOG_EPISODES_FAIL=403).
        if let status = env["IPHONEBLOG_EPISODES_FAIL"] {
            return FailingEpisodesSource(error: status == "offline" ? .offline : status == "403" ? .notMember : status == "401" ? .signedOut
                                            : status.hasPrefix("5") ? .failed : .unavailable,
                                         message: env["IPHONEBLOG_EPISODES_FAIL_MESSAGE"])
        }
        #endif
        let live = LiveEpisodesSource(token: token, refresh: refresh)
        #if DEBUG
        // UI tests: start without the page an earlier run kept, which the hub would show before
        // the route answers (#370: the simulator kept it between runs).
        if env["IPHONEBLOG_EPISODES_CACHE_RESET"] == "1" { live.clearCache() }
        #endif
        return live
    }

    /// An article page opened before #one loaded its list (ios#486: the comments page's red
    /// headline): loads the list once, unless a load is under way or one has answered already.
    func loadUnlessUnderWay() async {
        guard !hasLoaded, loads == 0 else { return }
        await load()
    }

    /// Whether the article on `page` is one of this list's episodes (`isOneArticle(_:in:)`).
    func isOneArticle(_ page: URL?) -> Bool { Self.isOneArticle(page, in: episodes) }

    func load() async {
        lastLoad = .now
        loads += 1
        defer { loads -= 1 }
        do {
            let page = try await source.page(before: nil)
            if page.episodes != episodes { episodes = page.episodes }
            total = page.total
            next = page.next
            error = nil
            playbackConfirmed = true
            ConnectionStatus.shared.reportSuccess()
            prefetchPosters()
        } catch let refusal as EpisodesRefusal {
            error = refusal.kind
            serverMessage = refusal.message
            Self.log.error("episodes refused: \(String(describing: refusal.kind), privacy: .public) \(refusal.message ?? "-", privacy: .public)")
            forgetIfRefused()
        } catch let failure as EpisodesError {
            error = failure
            serverMessage = nil
            forgetIfRefused()
        } catch {
            self.error = ConnectionStatus.isNetwork(error) ? .offline : .failed
            serverMessage = nil
            Self.log.error("episodes failed: \(String(describing: error), privacy: .public)")
            ConnectionStatus.shared.report(error)
        }
        // Any answer but the list: nothing starts until a later load confirms again.
        if error != nil { playbackConfirmed = false }
        hasLoaded = true
    }

    /// At most one load a minute when the app comes back to the front, so a refusal is noticed
    /// while the app was away. None while one is under way.
    static var foregroundInterval: TimeInterval {
        #if DEBUG
        // A UI test that ends access while the app was away asks again at once (#264).
        if TestSwitches.isOn("IPHONEBLOG_EPISODES_REFUSE_AFTER_BACKGROUND") { return 0 }
        #endif
        return 60
    }

    /// The app came back to the front.
    func loadOnForeground(now: Date = .now) async {
        guard loads == 0 else { return }
        if let lastLoad, now.timeIntervalSince(lastLoad) < Self.foregroundInterval { return }
        await load()
    }

    /// Signed out or no longer a member: the kept episodes go, so the hub says why, and an
    /// episode that plays stops.
    private func forgetIfRefused() {
        guard refused else { return }
        episodes = []
        total = 0
        next = nil
        // The list by plays too (#264): Videos sorted by plays shows nothing either.
        popular = []
        popularNext = nil
        further = [:]
        gone = []
        trending = nil
        source.clearCache()
        EpisodePlayers.shared.stopEpisodes()
        Self.onRefusal?()
    }

    /// The server said this account may not see the episodes (signed out, or no #one): the
    /// app shows no episode, only why (#264). No network or a broken route is no refusal.
    var refused: Bool { error == .signedOut || error == .notMember }

    /// Called on every refusal: the app closes an episode page that is open (MainView), so
    /// nothing of an episode stays on screen once the server ends access (#264).
    static var onRefusal: (@MainActor () -> Void)?

    /// What the hub says where the cover flow would be, once the list came back empty: never an
    /// empty space (Thorsten, 2026-11-28: "#one shows only Räume"). Nil while loading or with
    /// episodes.
    var notice: String? {
        // With the kept page on screen too, once the route did not confirm it.
        guard hasLoaded, episodes.isEmpty || !playbackConfirmed else { return nil }
        guard let error else { return "Noch keine Videos." }
        return Self.notice(for: error)
    }

    /// What a failed load says: always our own German words, never the server's text, which
    /// came in English ("No route was found matching the URL and request method.", #316). The
    /// server's words go to the log (`serverMessage`).
    static func notice(for error: EpisodesError) -> String {
        switch error {
        case .notMember: "Die Videos gibt es für #one-Mitglieder. Dein Konto wird dafür gerade nicht erkannt."
        case .signedOut: "Deine Anmeldung gilt für die Videos nicht mehr. Melde dich in Ich ab und wieder an."
        // No route (404 `rest_no_route`), a redirect to the gate, a server error (5xx).
        case .unavailable, .failed: unreachable
        case .offline: "Keine Verbindung. Die Videos laden, sobald das Netz wieder da ist."
        }
    }

    /// The route is missing or broken (#316).
    static let unreachable = "#one ist gerade nicht erreichbar."

    /// More pages behind the ones loaded.
    var hasMore: Bool { next != nil }

    // MARK: Trending (the iPad's Videos shelf, #341)

    /// The first page of `sort=trending&kind=video` as the server sent it; nil until it answers
    /// and after a failure, so the shelf shows the newest videos instead.
    @Published private(set) var trending: [Episode]?

    /// Asks for what is played now. A failure keeps what the shelf had.
    func loadTrending() async {
        guard let page = try? await source.trendingVideos() else { return }
        if page.episodes != trending { trending = page.episodes }
    }

    // MARK: By plays ("nach Beliebtheit", Thorsten, 2026-12-06)

    /// The list by plays, its own pages beside the date list (the hub keeps the newest).
    @Published private(set) var popular: [Episode] = []
    /// The first page by plays came: before that the list shows no empty state.
    @Published private(set) var popularLoaded = false
    private var popularNext: Int?

    var hasMorePopular: Bool { popularNext != nil }

    /// The first page by plays. A route without `sort=popular` (an older WordPress answers it as
    /// the date list, without `next_offset`) or a failure: the loaded date list, by its plays,
    /// so the list never stands empty. While nobody has played anything every count is 0 and
    /// the order is the date's, newest first.
    func loadPopular() async {
        do {
            let page = try await source.popularPage(offset: 0)
            popular = page.episodes
            popularNext = page.nextOffset
        } catch let refusal as EpisodesRefusal where refusal.kind == .notMember || refusal.kind == .signedOut {
            // Refused here too: as a refused date list, never the kept episodes by plays (#264).
            error = refusal.kind
            serverMessage = refusal.message
            playbackConfirmed = false
            hasLoaded = true
            forgetIfRefused()
        } catch {
            popular = EpisodesPage.byPlays(episodes)
            popularNext = nil
        }
        popularLoaded = true
    }

    /// The next page by plays, when the list reaches its end.
    func loadMorePopular() async {
        guard let offset = popularNext, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let page = try? await source.popularPage(offset: offset) else { return }
        let known = Set(popular.map(\.id))
        popular += page.episodes.filter { !known.contains($0.id) }
        popularNext = page.nextOffset
    }

    /// The next page, when the list reaches its end.
    func loadMore() async {
        guard let next, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let page = try? await source.page(before: next) else { return }
        let known = Set(episodes.map(\.id))
        episodes += page.episodes.filter { !known.contains($0.id) }
        self.next = page.next
    }

    // MARK: Saved episodes (hub#153)

    func episode(postID: Int) -> Episode? { episodes.first { $0.postID == postID } ?? further[postID] }

    /// Finds the saved episodes behind the loaded pages. A request looks for the newest missing one
    /// and brings the page after it, so several close together take one, and all of them no more
    /// than the whole list has pages. One the route does not list is left out. False when a request
    /// failed.
    func locate(_ saved: [(postID: Int, published: String?)]) async -> Bool {
        var want = saved.compactMap { entry in
            entry.published.flatMap { !gone.contains(entry.postID) && episode(postID: entry.postID) == nil ? (id: entry.postID, at: $0) : nil }
        }.sorted { $0.at > $1.at }
        while let newest = want.first {
            guard let before = Self.aSecondAfter(newest.at), let page = try? await source.page(before: before) else { return false }
            guard !Task.isCancelled else { return false }
            for found in page.episodes { further[found.postID] = found }
            // The times sort as text. What the page passed without holding it is gone.
            let reached = page.next == nil ? "" : page.episodes.last?.published ?? ""
            for entry in want where entry.at > reached || entry.id == newest.id {
                if episode(postID: entry.id) == nil { gone.insert(entry.id) }
            }
            want.removeAll { episode(postID: $0.id) != nil || gone.contains($0.id) }
        }
        return true
    }

    /// `before` leaves out the time it names: a second later the page starts with the post itself.
    static func aSecondAfter(_ published: String) -> String? {
        guard let date = try? Date(published, strategy: .iso8601) else { return nil }
        return date.addingTimeInterval(1).formatted(.iso8601)
    }
}

/// Wi-Fi or cellular, for the file choice (spec: 1080 on Wi-Fi, 720 on cellular).
final class NetworkKind: @unchecked Sendable {
    static let shared = NetworkKind()
    private let monitor = NWPathMonitor()
    private(set) var cellular = false

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in self?.cellular = path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi) }
        monitor.start(queue: DispatchQueue(label: "network-kind"))
    }
}

#if DEBUG
/// The fixture until the app first goes to the background, then a 403, as when the server ends
/// an account's #one access while the app was away (#264, IPHONEBLOG_EPISODES_REFUSE_AFTER_BACKGROUND).
final class RefusesAfterBackgroundSource: EpisodesSource, @unchecked Sendable {
    private let fixture: FixtureEpisodesSource
    private let lock = NSLock()
    private var refusing = false
    private var observer: NSObjectProtocol?

    init(fixture: FixtureEpisodesSource) {
        self.fixture = fixture
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                          object: nil, queue: nil) { [weak self] _ in
            self?.lock.withLock { self?.refusing = true }
        }
    }

    func page(before: String?) async throws -> EpisodesPage {
        if lock.withLock({ refusing }) { throw EpisodesRefusal(kind: .notMember, message: nil) }
        return try await fixture.page(before: before)
    }
}

/// A route that answers with an error, for the hub's notice in UI tests.
struct FailingEpisodesSource: EpisodesSource {
    let error: EpisodesError
    var message: String?
    func page(before: String?) async throws -> EpisodesPage {
        // No network, as a URLSession reports it (IPHONEBLOG_EPISODES_FAIL=offline).
        if error == .offline { throw URLError(.notConnectedToInternet) }
        throw EpisodesRefusal(kind: error, message: message)
    }
}
#endif

extension EpisodesModel {
    /// The episode of an article page, or of a media file the page plays.
    /// Whether an article is a #one article: its page is one of the episodes' (ios#486, the
    /// comments page of "Kalenderwoche 49"). The one place the app decides this for an article;
    /// `Theme.articleHeadline` says what follows from it.
    static func isOneArticle(_ page: URL?, in episodes: [Episode]) -> Bool {
        guard let page else { return false }
        let key = DiscussionStore.key(for: page)
        return episodes.contains { $0.link.map(DiscussionStore.key(for:)) == key }
    }

    func episode(page: URL?, media: URL?) -> Episode? {
        if let page {
            let key = DiscussionStore.key(for: page)
            if let hit = episodes.first(where: { $0.link.map(DiscussionStore.key(for:)) == key }) { return hit }
        }
        if let media { return Self.episode(playing: media, in: episodes) }
        return nil
    }

    /// The episode whose file the page plays. Every video's files share their names (720.mp4,
    /// remux.mp4, …) in a folder of their own, so a name alone matched the first #one episode
    /// with that file, and a public video in the Blog played a #one video instead (#241). The
    /// folder and the name must match (the host may differ: the page may load from a CDN), and
    /// only one episode may have it.
    nonisolated static func episode(playing media: URL, in episodes: [Episode]) -> Episode? {
        guard let key = fileKey(media) else { return nil }
        let hits = episodes.filter { $0.files.contains { fileKey($0.url) == key } }
        return hits.count == 1 ? hits[0] : nil
    }

    /// The folder and the name, lower-cased: "<video>/720.mp4". Nil for a bare name.
    nonisolated static func fileKey(_ url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2 else { return nil }
        return parts.suffix(2).joined(separator: "/").lowercased()
    }
}
