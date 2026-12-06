import XCTest
@testable import iphoneblog

/// The member's video feed on Ich: what the WordPress route answers, and when the row shows.
/// The answers are the route's (docs/chat.md in iphoneblog-wordpress, "The member's video feed").
@MainActor
final class VideoFeedTests: XCTestCase {
    private static let member = #"{"url":"https://www.iphoneblog.de/onepodcast/?member=q8ZtR2vN0xKpL4wY7cHbJ1mD5sFgA3eU","podcast_url":"podcast://www.iphoneblog.de/onepodcast/?member=q8ZtR2vN0xKpL4wY7cHbJ1mD5sFgA3eU"}"#

    private struct Fixed: VideoFeedSource {
        let answer: Result<VideoFeed?, Error>
        func feed() async throws -> VideoFeed? { try answer.get() }
    }

    func testAMembersAnswerIsBothAddresses() throws {
        let feed = try XCTUnwrap(LiveVideoFeedSource.decode(status: 200, data: Data(Self.member.utf8)))
        XCTAssertEqual(feed.url.absoluteString, "https://www.iphoneblog.de/onepodcast/?member=q8ZtR2vN0xKpL4wY7cHbJ1mD5sFgA3eU")
        XCTAssertEqual(feed.podcastURL.scheme, "podcast")
        XCTAssertEqual(feed.podcastURL.query(), feed.url.query())
    }

    /// Every refusal hides the row: no token, not a member, the switch off, the gate, a fault.
    func testEveryOtherAnswerIsNoFeed() {
        let refused = Data(#"{"code":"one_feed_member","message":"Den Video-Feed gibt es für #one-Mitglieder.","data":{"status":403}}"#.utf8)
        for status in [401, 403, 404, 302, 429, 500, 503] {
            XCTAssertNil(LiveVideoFeedSource.decode(status: status, data: status == 403 ? refused : Data(Self.member.utf8)), "\(status)")
        }
        XCTAssertNil(LiveVideoFeedSource.decode(status: 200, data: Data("<html>".utf8)))
    }

    /// The subscribe button opens only `podcast://`, and the copied address only a web address.
    func testAnAnswerWithOtherSchemesIsNoFeed() {
        let wrong = #"{"url":"javascript:alert(1)","podcast_url":"podcast://www.iphoneblog.de/onepodcast/?member=x"}"#
        XCTAssertNil(LiveVideoFeedSource.decode(status: 200, data: Data(wrong.utf8)))
        let notPodcast = #"{"url":"https://www.iphoneblog.de/onepodcast/?member=x","podcast_url":"https://evil.example/"}"#
        XCTAssertNil(LiveVideoFeedSource.decode(status: 200, data: Data(notPodcast.utf8)))
    }

    func testTheRouteIsOnTheBlogTheAppShows() throws {
        let endpoint = try XCTUnwrap(LiveVideoFeedSource.endpoint)
        XCTAssertEqual(endpoint.path(), "/wp-json/iphoneblog/v1/one/feed")
        XCTAssertEqual(endpoint.host(), LiveEpisodesSource.endpoint?.host())
        XCTAssertEqual(LiveEpisodesSource.endpoint?.path(), "/wp-json/iphoneblog/v1/one/episodes", "the episodes moved")
    }

    func testTheModelShowsAFeedAndHidesItOnRefusalOrClear() async throws {
        let feed = try XCTUnwrap(LiveVideoFeedSource.decode(status: 200, data: Data(Self.member.utf8)))
        let model = VideoFeedModel(source: Fixed(answer: .success(feed)))
        XCTAssertNil(model.feed, "a row before the answer")
        await model.load()
        XCTAssertEqual(model.feed, feed)
        model.clear()
        XCTAssertNil(model.feed)

        let refused = VideoFeedModel(source: Fixed(answer: .success(nil)))
        await refused.load()
        XCTAssertNil(refused.feed)
    }

    /// No network keeps the address that was there; it is still the member's.
    func testANetworkFailureKeepsTheFeed() async throws {
        let feed = try XCTUnwrap(LiveVideoFeedSource.decode(status: 200, data: Data(Self.member.utf8)))
        final class Flip: VideoFeedSource, @unchecked Sendable {
            var fail = false
            let value: VideoFeed
            init(_ value: VideoFeed) { self.value = value }
            func feed() async throws -> VideoFeed? {
                if fail { throw URLError(.notConnectedToInternet) }
                return value
            }
        }
        let source = Flip(feed)
        let model = VideoFeedModel(source: source)
        await model.load()
        source.fail = true
        await model.load()
        XCTAssertEqual(model.feed, feed)
    }

    func testCopyPutsTheWebAddressOnThePasteboard() throws {
        let feed = try XCTUnwrap(LiveVideoFeedSource.decode(status: 200, data: Data(Self.member.utf8)))
        VideoFeedRows.copy(feed)
        XCTAssertEqual(UIPasteboard.general.string, feed.url.absoluteString)
    }
}
