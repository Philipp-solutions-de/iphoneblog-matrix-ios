import XCTest
@testable import iphoneblog

/// "Melden" on the comments drawn from the Blog's public files (ios#490, App Review 1.2): a #one
/// member reports in the app, everyone else by mail to the moderation address.
final class CommentReportTests: XCTestCase {
    private let article = URL(string: "https://www.iphoneblog.de/2026/12/19/ein-artikel/")!

    func testAMemberReportsInTheApp() {
        XCTAssertEqual(CommentReport.action(eventID: "$c1", article: article, isMember: true, blogRoomID: "!blog:x"),
                       .sheet(roomID: "!blog:x", eventID: "$c1"))
    }

    func testEveryoneElseReportsByMail() throws {
        for (member, room) in [(false, "!blog:x"), (false, nil), (true, nil)] as [(Bool, String?)] {
            guard case .mail(let url)? = CommentReport.action(eventID: "$c1", article: article, isMember: member,
                                                              blogRoomID: room, address: "mod@example.org") else {
                return XCTFail("member \(member), room \(room ?? "none"): no mail")
            }
            XCTAssertEqual(url.scheme, "mailto")
        }
    }

    func testTheMailNamesTheCommentAndItsArticleAndNothingElse() throws {
        let url = try XCTUnwrap(CommentReport.mailURL(eventID: "$abc+d&e", article: article, address: "mod@example.org"))
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.path, "mod@example.org")
        let items = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["subject"], "Kommentar melden")
        let body = try XCTUnwrap(items["body"])
        XCTAssertTrue(body.contains("Kommentar: $abc+d&e"), body)
        XCTAssertTrue(body.contains("Artikel: \(article.absoluteString)"), body)
        XCTAssertEqual(Set(items.keys), ["subject", "body"], "nothing about the reader")
        XCTAssertFalse(url.absoluteString.contains("+d"), "a plus in the ID stays a plus in the mail")
    }

    func testWithoutAnArticleTheMailStillNamesTheComment() throws {
        let url = try XCTUnwrap(CommentReport.mailURL(eventID: "$c1", article: nil, address: "mod@example.org"))
        let body = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "body" }?.value
        XCTAssertEqual(body?.contains("Kommentar: $c1"), true)
        XCTAssertEqual(body?.contains("Artikel:"), false)
    }

    func testTheAppsModerationAddressIsUsed() {
        XCTAssertNotNil(Moderation.contactAddress)
        guard case .mail(let url)? = CommentReport.action(eventID: "$c1", article: nil, isMember: false, blogRoomID: nil) else {
            return XCTFail("no mail")
        }
        XCTAssertTrue(url.absoluteString.hasPrefix("mailto:\(Moderation.contactAddress!)?"), url.absoluteString)
    }

    func testNoAddressNoMail() {
        XCTAssertNil(CommentReport.action(eventID: "$c1", article: article, isMember: false, blogRoomID: nil, address: nil))
    }
}
