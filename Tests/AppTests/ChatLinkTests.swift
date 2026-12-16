import XCTest
@testable import iphoneblog

/// The readable chat links (ChatLink): what "Link kopieren" copies and what the app opens. The
/// form is shared with the web chat; change it only together with it.
final class ChatLinkTests: XCTestCase {
    /// The brand's chat host and server name: the beta app builds these tests against the test chat.
    private let host = ChatLink.base.host ?? ""
    private var chat: String { "https://" + host }
    private let server = ChatLink.serverName
    /// Where the brand writes its links (ios#429): live https://ipho.fi, beta the test chat.
    private var link: String { "https://" + (ChatLink.linkBase.host ?? "") }

    func testMessageUsesTheAlias() {
        let url = ChatLink.url(roomID: "!abc", alias: "#allgemein:\(server)", eventID: "$Ev3nt_x-Y")
        XCTAssertEqual(url?.absoluteString, "\(link)/r/allgemein/$Ev3nt_x-Y")
    }

    func testRoomWithoutAliasUsesItsEncodedID() {
        XCTAssertEqual(ChatLink.url(roomID: "!abc:iphoneblog.de", alias: nil, eventID: "$e")?.absoluteString,
                       "\(link)/r/%21abc%3Aiphoneblog.de/$e")
        // Room v12: no server part.
        XCTAssertEqual(ChatLink.url(roomID: "!abcDEF_12", alias: nil, eventID: nil)?.absoluteString,
                       "\(link)/r/%21abcDEF_12")
    }

    func testOtherServersAliasIsNotShortened() {
        XCTAssertEqual(ChatLink.url(roomID: "!abc", alias: "#x:matrix.org", eventID: nil)?.absoluteString,
                       "\(link)/r/%21abc")
    }

    func testParsesWhatItBuilds() {
        let cases: [(String, String?, String?, String)] = [
            ("!abc", nil, nil, "!abc"), ("!abc", nil, "$e", "!abc"), ("!abc:iphoneblog.de", nil, "$e", "!abc:iphoneblog.de"),
            ("!abc", "#blog:\(server)", "$e", "#blog:\(server)"), ("!abc", "#one-chat:\(server)", nil, "#one-chat:\(server)"),
        ]
        for (roomID, alias, event, room) in cases {
            let url = ChatLink.url(roomID: roomID, alias: alias, eventID: event)
            XCTAssertEqual(url.flatMap(ChatLink.parse), ChatLink(room: room, eventID: event), url?.absoluteString ?? "nil")
        }
    }

    /// Every message's link, as "Link kopieren" and "Link teilen" give it (iOS #238): a post,
    /// a thread root and a Blog start post all have the same form.
    func testSharedLinksOpenWhatTheyName() {
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/#/blog/%24root")!),
                       ChatLink(room: "#blog:\(server)", eventID: "$root"))
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/#/one-chat/")!),
                       ChatLink(room: "#one-chat:\(server)"))
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/?x=1#/%21abc/$ev")!),
                       ChatLink(room: "!abc", eventID: "$ev"))
    }

    /// The path form agreed with the web for later (web #80): read now, written once the AASA
    /// names /r/* and the release that reads it is out.
    func testReadsThePathForm() {
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/r/blog/%24root")!),
                       ChatLink(room: "#blog:\(server)", eventID: "$root"))
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/r/one-chat")!),
                       ChatLink(room: "#one-chat:\(server)"))
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/r/%21abc/$ev")!),
                       ChatLink(room: "!abc", eventID: "$ev"))
        for string in ["\(chat)/r/", "\(chat)/r/one-chat/$ev/more",
                       "\(chat)/r/%21abc%2F..%2Fevil/$ev", "\(chat)/rooms/one-chat/$ev"] {
            XCTAssertNil(ChatLink.parse(URL(string: string)!), string)
        }
    }

    /// /r/ links exactly as the web writes them (chat-web columns.ts messagePath: everything but
    /// A-Za-z0-9 - . _ ~ $ percent-encoded, so "!" is %21 and ":" is %3A), for a room, a thread's
    /// start post and a reply (iOS #281). Which of the three it is the event says, not the link
    /// (ChatSession.open asks the server, ChatLinkTarget decides).
    func testReadsThePathFormAsTheWebWritesIt() {
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/r/%21abcDEF_12%3Aiphoneblog.de")!),
                       ChatLink(room: "!abcDEF_12:iphoneblog.de"))
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/r/%21abcDEF_12/$Root_Ev-3nt")!),
                       ChatLink(room: "!abcDEF_12", eventID: "$Root_Ev-3nt"))
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/r/one-chat/$reply%2Bx")!),
                       ChatLink(room: "#one-chat:\(server)", eventID: "$reply+x"))
        // A trailing slash, a query or a fragment do not change where it leads.
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/r/one-chat/")!), ChatLink(room: "#one-chat:\(server)"))
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/r/one-chat/$ev?via=x#top")!),
                       ChatLink(room: "#one-chat:\(server)", eventID: "$ev"))
        // Another host's /r/ is not ours.
        XCTAssertNil(ChatLink.parse(URL(string: "https://example.org/r/one-chat/$ev")!))
        XCTAssertNil(ChatLink.parse(URL(string: "http://\(host)/r/one-chat/$ev")!))
    }

    /// The live app's link domain (hub#107, ios#428): ipho.fi/r/<room>[/$<event>] reads like the
    /// chat's own /r/ form. The tests pass the live link base, since they build with either brand.
    func testReadsTheLinkDomain() {
        let ipho = URL(string: "https://ipho.fi")!
        func parse(_ string: String) -> ChatLink? { ChatLink.parse(URL(string: string)!, linkBase: ipho) }
        XCTAssertEqual(parse("https://ipho.fi/r/one-chat"), ChatLink(room: "#one-chat:\(server)"))
        XCTAssertEqual(parse("https://ipho.fi/r/one-chat/$Ev3nt_x-Y"),
                       ChatLink(room: "#one-chat:\(server)", eventID: "$Ev3nt_x-Y"))
        XCTAssertEqual(parse("https://IPHO.FI/r/%21abcDEF_12%3Aiphoneblog.de/$reply%2Bx"),
                       ChatLink(room: "!abcDEF_12:iphoneblog.de", eventID: "$reply+x"))
        XCTAssertEqual(parse("https://ipho.fi/r/blog/%24root/?via=x#top"),
                       ChatLink(room: "#blog:\(server)", eventID: "$root"))
        // ipho.fi carries nothing but /r/: no fragment form, no other paths, no plain http.
        for string in ["https://ipho.fi/", "https://ipho.fi/#/one-chat/$ev", "https://ipho.fi/r/",
                       "https://ipho.fi/rooms/one-chat", "https://ipho.fi/r/one-chat/$ev/more",
                       "https://ipho.fi/r/%21abc%2F..%2Fevil/$ev", "https://ipho.fi/r/one-chat/ev",
                       "http://ipho.fi/r/one-chat", "https://www.ipho.fi/r/one-chat"] {
            XCTAssertNil(parse(string), string)
        }
        // Every older form still opens next to it.
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/r/one-chat/$ev")!, linkBase: ipho),
                       ChatLink(room: "#one-chat:\(server)", eventID: "$ev"))
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/#/one-chat/$ev")!, linkBase: ipho),
                       ChatLink(room: "#one-chat:\(server)", eventID: "$ev"))
        XCTAssertEqual(ChatLink.parse(URL(string: "https://matrix.to/#/!abc:iphoneblog.de/$ev")!, linkBase: ipho),
                       ChatLink(room: "!abc:iphoneblog.de", eventID: "$ev"))
    }

    /// The brand's own link base: live names ipho.fi, beta its test chat (brand/*.env).
    func testLinkBaseFollowsTheBrand() {
        let expected = Brand.app == "live" ? "ipho.fi" : ChatLink.base.host
        XCTAssertEqual(ChatLink.linkBase.host, expected)
        XCTAssertEqual(ChatLink.parse(URL(string: "https://\(ChatLink.linkBase.host!)/r/one-chat")!),
                       ChatLink(room: "#one-chat:\(server)"))
    }

    /// The live app writes the permanent link domain (hub#107, ios#429), and reads back what it wrote.
    func testWritesTheLinkDomain() {
        let ipho = URL(string: "https://ipho.fi")!
        let url = ChatLink.url(roomID: "!abc", alias: "#one-chat:\(server)", eventID: "$Ev3nt_x-Y", linkBase: ipho)
        XCTAssertEqual(url?.absoluteString, "https://ipho.fi/r/one-chat/$Ev3nt_x-Y")
        XCTAssertEqual(ChatLink.url(roomID: "!abc:iphoneblog.de", alias: nil, eventID: nil, linkBase: ipho)?.absoluteString,
                       "https://ipho.fi/r/%21abc%3Aiphoneblog.de")
        XCTAssertEqual(url.flatMap { ChatLink.parse($0, linkBase: ipho) },
                       ChatLink(room: "#one-chat:\(server)", eventID: "$Ev3nt_x-Y"))
        // The brand's own: live writes ipho.fi, beta keeps its test chat.
        let own = ChatLink.url(roomID: "!abc", alias: nil, eventID: "$e")
        XCTAssertEqual(own?.host, Brand.app == "live" ? "ipho.fi" : ChatLink.base.host)
    }

    /// The path form the apps write and the older fragment form of the same message are the
    /// same link: links shared before iOS #287 keep opening.
    func testPathAndFragmentFormAgree() {
        let cases: [(String, String?, String?)] = [("!abc:iphoneblog.de", nil, "$e"), ("!abc", "#one-chat:\(server)", "$root"),
                                                   ("!abc", "#blog:\(server)", nil)]
        for (roomID, alias, event) in cases {
            guard let path = ChatLink.url(roomID: roomID, alias: alias, eventID: event) else { return XCTFail("no link") }
            let rest = path.path(percentEncoded: true).dropFirst("/r".count)
            let fragment = URL(string: "\(chat)/#" + rest)!
            XCTAssertEqual(ChatLink.parse(fragment), ChatLink.parse(path), fragment.absoluteString)
            XCTAssertNotNil(ChatLink.parse(path))
        }
    }

    /// What "Link kopieren" writes is what the web's messagePath writes (chat-web src/columns.ts,
    /// web #111, iOS #287): /r/<room>[/<event>], every segment percent-encoded but
    /// A-Za-z0-9 - . _ ~ $, the "$" kept; no query, no fragment.
    func testWritesThePathFormAsTheWebDoes() {
        XCTAssertEqual(ChatLink.url(roomID: "!abc", alias: "#one-chat:\(server)", eventID: nil)?.absoluteString,
                       "\(link)/r/one-chat")
        XCTAssertEqual(ChatLink.url(roomID: "!abc:x.de", alias: nil, eventID: "$a+b/c=d")?.absoluteString,
                       "\(link)/r/%21abc%3Ax.de/$a%2Bb%2Fc%3Dd")
        XCTAssertEqual(ChatLink.url(roomID: "!r", alias: "#a(b)*'c!:\(server)", eventID: "$e~._-")?.absoluteString,
                       "\(link)/r/a%28b%29%2A%27c%21/$e~._-")
        let link = ChatLink.url(roomID: "!r", alias: nil, eventID: "$e")
        XCTAssertNil(link?.fragment)
        XCTAssertNil(link?.query)
    }

    func testReadsEncodedDollar() {
        XCTAssertEqual(ChatLink.parse(URL(string: "\(chat)/#/one-chat/%24ev")!),
                       ChatLink(room: "#one-chat:\(server)", eventID: "$ev"))
    }

    func testReadsMatrixToLinks() {
        XCTAssertEqual(ChatLink.parse(URL(string: "https://matrix.to/#/!abc:iphoneblog.de/$ev?via=iphoneblog.de")!),
                       ChatLink(room: "!abc:iphoneblog.de", eventID: "$ev"))
        XCTAssertEqual(ChatLink.parse(URL(string: "https://matrix.to/#/%23one-chat:iphoneblog.de")!),
                       ChatLink(room: "#one-chat:iphoneblog.de"))
    }

    func testLeavesOtherLinksAlone() {
        for string in ["https://matrix.to/#/@thorsten:iphoneblog.de", "https://www.iphoneblog.de/2026/11/17/x/",
                       "\(chat)/", "\(chat)/app/privacy",
                       "\(chat)/#/one-chat/whatever",
                       "\(chat)/#/one-chat/t/one-chat:%24abc!/blog:%24def",
                       "\(chat)/#/one-chat/$..%2Fsecret",
                       "\(chat)/#/%21abc%2F..%2Fevil/$ev",
                       "\(chat)/#/", "\(chat)/#/one-chat/$ev/more",
                       "\(chat)/#/one-chat/no-event", "\(chat)/x/#/one-chat/$ev",
                       "http://\(host)/#/one-chat/$ev"] {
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
        let base = URL(string: "\(chat)/_iphoneblog/v1/blog")!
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
