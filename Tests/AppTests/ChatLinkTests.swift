import XCTest
@testable import iphoneblog

/// The readable chat links (ChatLink): what "Link kopieren" copies and what the app opens. The
/// form is shared with the web chat; change it only together with it.
final class ChatLinkTests: XCTestCase {
    func testMessageUsesTheAlias() {
        let url = ChatLink.url(roomID: "!abc", alias: "#allgemein:iphoneblog.de", eventID: "$Ev3nt_x-Y")
        XCTAssertEqual(url?.absoluteString, "https://chat.iphoneblog.de/#/allgemein/$Ev3nt_x-Y")
    }

    func testRoomWithoutAliasUsesItsEncodedID() {
        XCTAssertEqual(ChatLink.url(roomID: "!abc:iphoneblog.de", alias: nil, eventID: "$e")?.absoluteString,
                       "https://chat.iphoneblog.de/#/%21abc%3Aiphoneblog.de/$e")
        // Room v12: no server part.
        XCTAssertEqual(ChatLink.url(roomID: "!abcDEF_12", alias: nil, eventID: nil)?.absoluteString,
                       "https://chat.iphoneblog.de/#/%21abcDEF_12")
    }

    func testOtherServersAliasIsNotShortened() {
        XCTAssertEqual(ChatLink.url(roomID: "!abc", alias: "#x:matrix.org", eventID: nil)?.absoluteString,
                       "https://chat.iphoneblog.de/#/%21abc")
    }

    func testParsesWhatItBuilds() {
        let cases: [(String, String?, String?, String)] = [
            ("!abc", nil, nil, "!abc"), ("!abc", nil, "$e", "!abc"), ("!abc:iphoneblog.de", nil, "$e", "!abc:iphoneblog.de"),
            ("!abc", "#blog:iphoneblog.de", "$e", "#blog:iphoneblog.de"), ("!abc", "#one-chat:iphoneblog.de", nil, "#one-chat:iphoneblog.de"),
        ]
        for (roomID, alias, event, room) in cases {
            let url = ChatLink.url(roomID: roomID, alias: alias, eventID: event)
            XCTAssertEqual(url.flatMap(ChatLink.parse), ChatLink(room: room, eventID: event), url?.absoluteString ?? "nil")
        }
    }

    /// Every message's link, as "Link kopieren" and "Link teilen" give it (iOS #238): a post,
    /// a thread root and a Blog start post all have the same form.
    func testSharedLinksOpenWhatTheyName() {
        XCTAssertEqual(ChatLink.parse(URL(string: "https://chat.iphoneblog.de/#/blog/%24root")!),
                       ChatLink(room: "#blog:iphoneblog.de", eventID: "$root"))
        XCTAssertEqual(ChatLink.parse(URL(string: "https://chat.iphoneblog.de/#/one-chat/")!),
                       ChatLink(room: "#one-chat:iphoneblog.de"))
        XCTAssertEqual(ChatLink.parse(URL(string: "https://chat.iphoneblog.de/?x=1#/%21abc/$ev")!),
                       ChatLink(room: "!abc", eventID: "$ev"))
    }

    /// The path form agreed with the web for later (web #80): read now, written once the AASA
    /// names /r/* and the release that reads it is out.
    func testReadsThePathForm() {
        XCTAssertEqual(ChatLink.parse(URL(string: "https://chat.iphoneblog.de/r/blog/%24root")!),
                       ChatLink(room: "#blog:iphoneblog.de", eventID: "$root"))
        XCTAssertEqual(ChatLink.parse(URL(string: "https://chat.iphoneblog.de/r/one-chat")!),
                       ChatLink(room: "#one-chat:iphoneblog.de"))
        XCTAssertEqual(ChatLink.parse(URL(string: "https://chat.iphoneblog.de/r/%21abc/$ev")!),
                       ChatLink(room: "!abc", eventID: "$ev"))
        for string in ["https://chat.iphoneblog.de/r/", "https://chat.iphoneblog.de/r/one-chat/$ev/more",
                       "https://chat.iphoneblog.de/r/%21abc%2F..%2Fevil/$ev", "https://chat.iphoneblog.de/rooms/one-chat/$ev"] {
            XCTAssertNil(ChatLink.parse(URL(string: string)!), string)
        }
    }

    func testReadsEncodedDollar() {
        XCTAssertEqual(ChatLink.parse(URL(string: "https://chat.iphoneblog.de/#/one-chat/%24ev")!),
                       ChatLink(room: "#one-chat:iphoneblog.de", eventID: "$ev"))
    }

    func testReadsMatrixToLinks() {
        XCTAssertEqual(ChatLink.parse(URL(string: "https://matrix.to/#/!abc:iphoneblog.de/$ev?via=iphoneblog.de")!),
                       ChatLink(room: "!abc:iphoneblog.de", eventID: "$ev"))
        XCTAssertEqual(ChatLink.parse(URL(string: "https://matrix.to/#/%23one-chat:iphoneblog.de")!),
                       ChatLink(room: "#one-chat:iphoneblog.de"))
    }

    func testLeavesOtherLinksAlone() {
        for string in ["https://matrix.to/#/@thorsten:iphoneblog.de", "https://www.iphoneblog.de/2026/11/17/x/",
                       "https://chat.iphoneblog.de/", "https://chat.iphoneblog.de/app/privacy",
                       "https://chat.iphoneblog.de/#/one-chat/whatever",
                       "https://chat.iphoneblog.de/#/one-chat/t/one-chat:%24abc!/blog:%24def",
                       "https://chat.iphoneblog.de/#/one-chat/$..%2Fsecret",
                       "https://chat.iphoneblog.de/#/%21abc%2F..%2Fevil/$ev",
                       "https://chat.iphoneblog.de/#/", "https://chat.iphoneblog.de/#/one-chat/$ev/more",
                       "https://chat.iphoneblog.de/#/one-chat/no-event", "https://chat.iphoneblog.de/x/#/one-chat/$ev",
                       "http://chat.iphoneblog.de/#/one-chat/$ev"] {
            XCTAssertNil(ChatLink.parse(URL(string: string)!), string)
        }
    }

    /// Philip, #bugs 2026-11-21: a tap on a person's link opened matrix.to in the browser.
    func testUserLinkNamesThePerson() {
        XCTAssertEqual(ChatLink.userID(URL(string: "https://matrix.to/#/@dominic:iphoneblog.de")!), "@dominic:iphoneblog.de")
        XCTAssertEqual(ChatLink.userID(URL(string: "https://matrix.to/#/%40dominic%3Aiphoneblog.de")!), "@dominic:iphoneblog.de")
        XCTAssertEqual(ChatLink.userID(URL(string: "https://matrix.to/#/@phlp:iphoneblog.de?via=iphoneblog.de")!), "@phlp:iphoneblog.de")
        XCTAssertNil(ChatLink.userID(URL(string: "https://matrix.to/#/#allgemein:iphoneblog.de")!), "a room is no person")
        XCTAssertNil(ChatLink.userID(URL(string: "https://matrix.to/#/@nobody")!), "no server, no person")
        XCTAssertNil(ChatLink.userID(URL(string: "https://example.com/#/@dominic:iphoneblog.de")!), "another host")
        XCTAssertNil(ChatLink.parse(URL(string: "https://matrix.to/#/@dominic:iphoneblog.de")!), "and still no room link")
    }

    func testThreadURLRejectsTraversal() {
        let base = URL(string: "https://chat.iphoneblog.de/_iphoneblog/v1/blog")!
        XCTAssertNotNil(DiscussionStore.threadURL(base: base, rootEventID: "$Ev3nt_1"))
        XCTAssertNil(DiscussionStore.threadURL(base: base, rootEventID: "$../../etc/passwd"))
        XCTAssertNil(DiscussionStore.threadURL(base: base, rootEventID: "$a/b"))
        XCTAssertNil(DiscussionStore.threadURL(base: base, rootEventID: "not-an-event"))
    }

    // MARK: Where an opened link leads (ChatLinkTarget)

    func testPostOpensTheRoomAtTheMessage() {
        XCTAssertEqual(ChatLinkTarget.decide(roomID: "!r", eventID: "$e", isJoined: true, isBlog: false, relation: .some(nil)),
                       .message(roomID: "!r", eventID: "$e"))
        // The event could not be read: still the room at the message, which says what it finds.
        XCTAssertEqual(ChatLinkTarget.decide(roomID: "!r", eventID: "$e", isJoined: true, isBlog: false, relation: nil),
                       .message(roomID: "!r", eventID: "$e"))
    }

    func testThreadReplyOpensItsThreadAtTheReply() {
        XCTAssertEqual(ChatLinkTarget.decide(roomID: "!r", eventID: "$reply", isJoined: true, isBlog: false, relation: .some("$root")),
                       .thread(roomID: "!r", rootEventID: "$root", eventID: "$reply"))
    }

    func testBlogPostsOpenTheirBeitragsdiskussion() {
        XCTAssertEqual(ChatLinkTarget.decide(roomID: "!blog", eventID: "$article", isJoined: false, isBlog: true, relation: .some(nil)),
                       .discussion(rootEventID: "$article"))
        XCTAssertEqual(ChatLinkTarget.decide(roomID: "!blog", eventID: "$reply", isJoined: true, isBlog: true, relation: .some("$article")),
                       .discussion(rootEventID: "$article"))
    }

    func testRoomLinkAndNoAccess() {
        XCTAssertEqual(ChatLinkTarget.decide(roomID: "!r", eventID: nil, isJoined: true, isBlog: false, relation: nil), .room("!r"))
        XCTAssertEqual(ChatLinkTarget.decide(roomID: "!r", eventID: "$e", isJoined: false, isBlog: false, relation: nil), .noAccess)
        XCTAssertEqual(ChatLinkTarget.decide(roomID: "!r", eventID: nil, isJoined: false, isBlog: false, relation: nil), .noAccess)
    }
}
