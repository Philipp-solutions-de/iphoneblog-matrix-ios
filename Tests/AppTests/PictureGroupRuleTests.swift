import XCTest
@testable import iphoneblog

/// ios#480: pictures sent together show as one small group on top, their text below
/// (PictureGroupRule). The app sends the text as the first picture's caption (picture + text,
/// picture); the web sends the text first (text, picture, picture). One picture keeps its
/// layout.
@MainActor
final class PictureGroupRuleTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_766_160_000)
    private let me = "@a:localhost", other = "@b:localhost"

    private func picture(_ id: String, at seconds: TimeInterval, from sender: String? = nil, reply: Bool = false) -> PictureGroupRule.Entry {
        .init(id: id, sender: sender ?? me, time: start.addingTimeInterval(seconds), kind: .picture, isReply: reply)
    }

    private func text(_ id: String, at seconds: TimeInterval, from sender: String? = nil, reply: Bool = false) -> PictureGroupRule.Entry {
        .init(id: id, sender: sender ?? me, time: start.addingTimeInterval(seconds), kind: .text, isReply: reply)
    }

    // MARK: 1, 2 and 3 pictures with text

    /// One picture with its text keeps today's layout: no group.
    func testOnePictureWithTextIsNoGroup() {
        XCTAssertEqual(PictureGroupRule.groups([picture("p1", at: 0)]), [])
        XCTAssertEqual(PictureGroupRule.groups([text("t", at: 0), picture("p1", at: 1)]), [])
    }

    /// Two pictures, the text as the first one's caption (how the app sends): one group; the
    /// caption is drawn below with the pictures, so no text message joins.
    func testTwoPicturesWithACaptionAreOneGroup() {
        let groups = PictureGroupRule.groups([picture("p1", at: 0), picture("p2", at: 2)])
        XCTAssertEqual(groups, [.init(pictures: ["p1", "p2"], text: nil)])
        XCTAssertEqual(groups.first?.lead, "p1")
        XCTAssertEqual(groups.first?.others, ["p2"])
        XCTAssertEqual(PictureGroupRule.rows(2), [[0, 1]])
    }

    /// Three pictures after their text (how the web sends): one group, the text joins it and
    /// is drawn below; the three sit side by side in one row.
    func testThreePicturesAfterTheirTextAreOneGroupWithTheText() {
        let groups = PictureGroupRule.groups([text("t", at: 0), picture("p1", at: 1), picture("p2", at: 2), picture("p3", at: 3)])
        XCTAssertEqual(groups, [.init(pictures: ["p1", "p2", "p3"], text: "t")])
        XCTAssertEqual(groups.first?.others, ["t", "p2", "p3"])
        XCTAssertEqual(PictureGroupRule.rows(3), [[0, 1, 2]])
    }

    // MARK: The constants

    /// The window: 10 s between two pictures, and between the text and the first picture.
    func testTheWindowIsTenSeconds() {
        XCTAssertEqual(PictureGroupRule.windowSeconds, 10)
        XCTAssertEqual(PictureGroupRule.groups([picture("p1", at: 0), picture("p2", at: 10)]).count, 1, "10 s apart: one group")
        XCTAssertEqual(PictureGroupRule.groups([picture("p1", at: 0), picture("p2", at: 10.5)]), [], "over 10 s: two pictures")
        XCTAssertEqual(PictureGroupRule.groups([text("t", at: 0), picture("p1", at: 11), picture("p2", at: 12)]),
                       [.init(pictures: ["p1", "p2"], text: nil)], "a text 11 s before stays its own message")
        // The window runs from picture to picture, not from the first.
        XCTAssertEqual(PictureGroupRule.groups([picture("p1", at: 0), picture("p2", at: 8), picture("p3", at: 16)]).first?.pictures,
                       ["p1", "p2", "p3"])
    }

    /// At most 3 side by side; more go to further rows, as even as can be.
    func testAtMostThreeInARow() {
        XCTAssertEqual(PictureGroupRule.maxPerRow, 3)
        XCTAssertEqual(PictureGroupRule.rows(4), [[0, 1], [2, 3]])
        XCTAssertEqual(PictureGroupRule.rows(5), [[0, 1, 2], [3, 4]])
        XCTAssertEqual(PictureGroupRule.rows(7), [[0, 1, 2], [3, 4], [5, 6]])
        XCTAssertTrue(PictureGroupRule.rows(9).allSatisfy { $0.count <= PictureGroupRule.maxPerRow })
    }

    // MARK: What ends a group

    /// Another sender, a reply, or a message between them: no group across it.
    func testAnotherSenderAReplyOrAMessageBetweenEndsTheGroup() {
        XCTAssertEqual(PictureGroupRule.groups([picture("p1", at: 0), picture("p2", at: 1, from: other)]), [])
        XCTAssertEqual(PictureGroupRule.groups([picture("p1", at: 0), picture("p2", at: 1, reply: true)]), [])
        XCTAssertEqual(PictureGroupRule.groups([picture("p1", at: 0), text("t", at: 1), picture("p2", at: 2)]), [])
        // A text from someone else, or a reply, before the pictures does not join.
        XCTAssertEqual(PictureGroupRule.groups([text("t", at: 0, from: other), picture("p1", at: 1), picture("p2", at: 2)]).first?.text, nil)
        XCTAssertEqual(PictureGroupRule.groups([text("t", at: 0, reply: true), picture("p1", at: 1), picture("p2", at: 2)]).first?.text, nil)
    }

    /// Two batches sent one after the other by different people are two groups.
    func testTwoBatchesAreTwoGroups() {
        let groups = PictureGroupRule.groups([picture("a1", at: 0), picture("a2", at: 1),
                                               picture("b1", at: 2, from: other), picture("b2", at: 3, from: other)])
        XCTAssertEqual(groups.map(\.pictures), [["a1", "a2"], ["b1", "b2"]])
    }
}
