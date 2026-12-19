@testable import IBChatKit
import XCTest

/// An article thread is dated and sorted by its article, not by when its root was made (ios#483).
final class ChatArticleTimeTests: XCTestCase {
    private let today = Date(timeIntervalSince1970: 1_797_600_000)
    private let published2014 = Date(timeIntervalSince1970: 1_405_468_800)

    func testPublishedFromMilliseconds() {
        XCTAssertEqual(ChatArticleTime.published(["published_ts": 1_405_468_800_000]), published2014)
        XCTAssertEqual(ChatArticleTime.published(["published_ts": NSNumber(value: 1_405_468_800_000 as Int64)]), published2014)
    }

    func testNoPublishedTime() {
        XCTAssertNil(ChatArticleTime.published(nil))
        XCTAssertNil(ChatArticleTime.published(["title": "x"]))
        XCTAssertNil(ChatArticleTime.published(["published_ts": NSNull()]))
        XCTAssertNil(ChatArticleTime.published(["published_ts": 0]))
        XCTAssertNil(ChatArticleTime.published(["published_ts": "3"]))
        XCTAssertNil(ChatArticleTime.published(["published_ts": true]))
    }

    func testAPublishDateAfterThePostIsNotBelieved() {
        let later = today.addingTimeInterval(86_400 * 365)
        XCTAssertEqual(ChatArticleTime.activity(latestReply: nil, published: later, root: today), today)
        XCTAssertEqual(ChatArticleTime.articleDate(published: nil, root: today), today)
    }

    func testAnOldArticlesNewThreadKeepsItsDate() {
        XCTAssertEqual(ChatArticleTime.activity(latestReply: nil, published: published2014, root: today), published2014)
    }

    func testAReplyCountsOverThePublishDate() {
        let reply = today.addingTimeInterval(60)
        XCTAssertEqual(ChatArticleTime.activity(latestReply: reply, published: published2014, root: today), reply)
    }

    func testANonArticleRootKeepsItsTime() {
        XCTAssertEqual(ChatArticleTime.activity(latestReply: nil, published: nil, root: today), today)
    }

    func testSortedTheOldArticleIsNoLongerOnTop() {
        let fresh = ChatArticleTime.activity(latestReply: nil, published: today.addingTimeInterval(-3600), root: today.addingTimeInterval(-3600))
        let old = ChatArticleTime.activity(latestReply: nil, published: published2014, root: today)
        let sections = ChatThreadSections.split(["old", "fresh"], pinRank: { _ in nil }, isHidden: { _ in false },
                                                lastActivity: { $0 == "old" ? old : fresh })
        XCTAssertEqual(sections[.recent], ["fresh", "old"])
    }
}
