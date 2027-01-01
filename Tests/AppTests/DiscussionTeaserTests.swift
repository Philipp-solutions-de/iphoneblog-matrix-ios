@testable import iphoneblog
import XCTest

/// The article's teaser under the title of its comments page (hub#267): a new article's page
/// looked empty without comments.
@MainActor
final class DiscussionTeaserTests: XCTestCase {
    private func root(teaser: String?) throws -> GuestAPI.Thread {
        let value = try String(decoding: JSONEncoder().encode(teaser), as: UTF8.self)
        let json = #"{"root":{"root_event_id":"$root","title":"Artikel","teaser":\#(value),"published_ts":1766000000000,"reply_count":0},"replies":[],"next":null}"#
        return try GuestAPI.decoder.decode(GuestAPI.ThreadPage.self, from: Data(json.utf8)).root
    }

    private func shown(_ teaser: String?, comments: Int, writing: Bool = false) throws -> String? {
        try DiscussionTeaser.text(root(teaser: teaser).teaser, comments: comments, writing: writing)
    }

    func testWithoutCommentsTheTeaserShows() throws {
        XCTAssertEqual(try shown(" Der Akku hält länger …\n", comments: 0), "Der Akku hält länger …")
    }

    func testWithFewCommentsItStaysAndWithManyItGoes() throws {
        XCTAssertNotNil(try shown("Der Akku hält länger …", comments: DiscussionTeaser.fewComments))
        XCTAssertNil(try shown("Der Akku hält länger …", comments: DiscussionTeaser.fewComments + 1))
    }

    func testAnArticleWithoutATeaserShowsNone() throws {
        for comments in [0, 1, 20] {
            XCTAssertNil(try shown(nil, comments: comments))
            XCTAssertNil(try shown(" \n", comments: comments))
        }
    }

    func testItLeavesTheRoomToWhoeverWrites() throws {
        XCTAssertNil(try shown("Der Akku hält länger …", comments: 0, writing: true))
    }
}
