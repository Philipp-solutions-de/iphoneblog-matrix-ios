import Foundation
import UIKit

/// The member's private video feed, as the blog's `/konto/` page shows it: the address to copy
/// into any podcast app, and the same address as `podcast://` for Apple Podcasts. Members
/// asked for it on Ich (2026-12-06); until then it was only on the blog.
struct VideoFeed: Decodable, Equatable {
    let url: URL
    let podcastURL: URL

    enum CodingKeys: String, CodingKey {
        case url, podcastURL = "podcast_url"
    }
}

/// Where the feed address comes from: the WordPress route, or a fixed one for UI tests.
protocol VideoFeedSource: Sendable {
    /// The address, or nil when this account has none to show (not a member, signed out, the
    /// route not there). Throws only when it could not ask (no network).
    func feed() async throws -> VideoFeed?
}

/// `GET /wp-json/iphoneblog/v1/one/feed` with the app's Matrix token as Bearer, checked by
/// WordPress as the episode list is (`includes/one-feed.php`, docs/chat.md "The member's video
/// feed"). The answer is always the token's own account's feed. Like the episode list it carries
/// the Blog web view's gate cookies on beta and follows no redirect.
struct LiveVideoFeedSource: VideoFeedSource {
    let token: @Sendable () async -> String?
    /// A fresh token after a 401, once (#328).
    var refresh: TokenRetry.Refresh = { _ in nil }

    static var endpoint: URL? { LiveEpisodesSource.blogEndpoint(path: "/wp-json/iphoneblog/v1/one/feed") }

    func feed() async throws -> VideoFeed? {
        guard let url = Self.endpoint, let token = await token() else { return nil }
        let cookies = HTTPCookie.requestHeaderFields(with: await LiveEpisodesSource.webCookies(for: url))
        let (data, status) = try await TokenRetry.send(token: token, refresh: refresh, status: { $0.1 }) { token in
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            // The address is a password for the feed: no cache keeps it (the route says no-store too).
            request.cachePolicy = .reloadIgnoringLocalCacheData
            for (field, value) in cookies { request.setValue(value, forHTTPHeaderField: field) }
            let (data, response) = try await LiveEpisodesSource.session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return Self.decode(status: status, data: data)
    }

    /// 200 with both addresses is a feed; every other answer (401, 403 for a non-member, 404 with
    /// the switch off, the gate's 302, 5xx) is no feed, and the row stays hidden.
    static func decode(status: Int, data: Data) -> VideoFeed? {
        guard status == 200, let feed = try? JSONDecoder().decode(VideoFeed.self, from: data),
              ["http", "https"].contains(feed.url.scheme), feed.podcastURL.scheme == "podcast" else { return nil }
        return feed
    }
}

/// The video feed row's state on Ich.
@MainActor
final class VideoFeedModel: ObservableObject {
    @Published private(set) var feed: VideoFeed?
    private let source: VideoFeedSource

    init(source: VideoFeedSource) { self.source = source }

    /// Asks again; a refusal hides the row, a network failure keeps what was shown.
    func load() async {
        do {
            let answer = try await source.feed()
            if answer != feed { feed = answer }
        } catch {}
    }

    /// Forgets the address: the account is no longer a member, or signed out.
    func clear() { feed = nil }

    /// The source the app uses: a fixed address in debug runs that ask for it, else the route.
    static func source(token: @escaping @Sendable () async -> String?,
                       refresh: @escaping TokenRetry.Refresh = { _ in nil }) -> VideoFeedSource {
        #if DEBUG
        if ProcessInfo.processInfo.environment["IPHONEBLOG_VIDEO_FEED_FIXTURE"] == "1" { return FixtureVideoFeedSource() }
        #endif
        return LiveVideoFeedSource(token: token, refresh: refresh)
    }
}

#if DEBUG
/// A made-up member's feed, for UI tests (IPHONEBLOG_VIDEO_FEED_FIXTURE=1).
struct FixtureVideoFeedSource: VideoFeedSource {
    func feed() async throws -> VideoFeed? {
        VideoFeed(url: URL(string: "https://beta.iphoneblog.de/onepodcast/?member=TestTokenFuerUITests0000000000aa")!,
                  podcastURL: URL(string: "podcast://beta.iphoneblog.de/onepodcast/?member=TestTokenFuerUITests0000000000aa")!)
    }
}
#endif
