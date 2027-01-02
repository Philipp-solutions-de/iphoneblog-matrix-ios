@testable import IBChatKit
@testable import iphoneblog
import XCTest

/// A post on an "Aufholen" card is the room's (hub#250, hub#238): formatted, with its links, its
/// mentions by name and its picture. What it looks like is in CatchUpUITests.
@MainActor
final class CatchUpPostTests: XCTestCase {
    private let me = "@me:x", anna = "@anna:x", ben = "@ben:x"

    override func tearDown() {
        ChatPosts.names = [:]
    }

    private func event(_ n: Int, _ content: [String: Any], sender: String? = nil, at seconds: Double? = nil, in root: String? = nil) -> [String: Any] {
        var content = content
        if let root {
            var relation = content["m.relates_to"] as? [String: Any] ?? ["is_falling_back": true, "m.in_reply_to": ["event_id": root]]
            relation["rel_type"] = "m.thread"
            relation["event_id"] = root
            content["m.relates_to"] = relation
        }
        return ["event_id": "$\(n)", "sender": sender ?? anna, "type": "m.room.message",
                "origin_server_ts": (seconds ?? Double(n)) * 1000, "content": content]
    }

    private func html(_ body: String, _ html: String) -> [String: Any] {
        ["msgtype": "m.text", "body": body, "format": "org.matrix.custom.html", "formatted_body": html]
    }

    private func picture(_ more: [String: Any] = [:]) -> [String: Any] {
        ["msgtype": "m.image", "body": "bild.png", "filename": "bild.png", "url": "mxc://x/bild",
         "info": ["w": 1600, "h": 900, "mimetype": "image/png"]].merging(more) { $1 }
    }

    private func post(_ content: [String: Any]) throws -> ChatPost {
        try XCTUnwrap(ChatPost(event: event(1, content), senderName: "Anna", ownUserID: me))
    }

    private func formatted(_ post: ChatPost) throws -> AttributedString {
        try XCTUnwrap(ChatPost.text(of: post.content).formatted)
    }

    // MARK: Text

    func testBoldAndItalicAreShown() throws {
        let text = try formatted(post(html("**fett** und *kursiv*", "<strong>fett</strong> und <em>kursiv</em>")))
        XCTAssertEqual(String(text.characters), "fett und kursiv")
        // Plain words have no font of their own: they are drawn in the view's.
        func traits(_ word: String) throws -> UIFontDescriptor.SymbolicTraits {
            let range = try XCTUnwrap(text.range(of: word))
            return text[range].uiKit.font?.fontDescriptor.symbolicTraits ?? []
        }
        XCTAssertTrue(try traits("fett").contains(.traitBold))
        XCTAssertTrue(try traits("kursiv").contains(.traitItalic))
        XCTAssertFalse(try traits(" und ").contains(.traitBold))
    }

    func testLinksInFormattedAndPlainText() throws {
        let link = try XCTUnwrap(URL(string: "https://example.org/a"))
        let formattedPost = try post(html("hier", "<a href=\"https://example.org/a\">hier</a>"))
        XCTAssertEqual(try formatted(formattedPost).runs.compactMap(\.link), [link])
        XCTAssertEqual(formattedPost.links, [link])
        XCTAssertEqual(try post(["msgtype": "m.text", "body": "Siehe https://example.org/a und https://example.org/a"]).links, [link], "once")
    }

    func testAReplyDoesNotRepeatWhatItAnswers() throws {
        let content = html("> <@ben:x> Frage\n\nJa", "<mx-reply><blockquote>Frage</blockquote></mx-reply><strong>Ja</strong>")
        XCTAssertEqual(try String(formatted(post(content)).characters), "Ja")
        XCTAssertEqual(ChatPost.text(of: try post(["msgtype": "m.text", "body": "> <@ben:x> Frage\n\nJa"]).content).plain, "Ja")
    }

    func testAnEditedPostShowsItsNewText() throws {
        var edited = event(1, ["msgtype": "m.text", "body": "alt"])
        edited["unsigned"] = ["m.relations": ["m.replace": ["content": ["body": "* neu", "m.new_content": ["msgtype": "m.text", "body": "neu"]]]]]
        XCTAssertEqual(ChatPost(event: edited, senderName: "Anna", ownUserID: me)?.spoken, "neu")
    }

    func testAMentionIsReadByItsName() throws {
        let content = html("Ben schau", "<a href=\"https://matrix.to/#/@ben:x\">ben</a> schau")
        XCTAssertEqual(try post(content).mentioned, [ben])
        ChatPosts.names[ben] = "Ben B."
        XCTAssertEqual(try post(content).spoken, "@Ben B. schau")
        XCTAssertEqual(try post(content).links, [], "a person is no page")
    }

    func testAFewEmojiAloneAreLarge() throws {
        XCTAssertTrue(try post(["msgtype": "m.text", "body": "🎉 👍🏽 ❤️"]).isLargeEmoji)
        XCTAssertFalse(try post(["msgtype": "m.text", "body": "🎉 ja"]).isLargeEmoji)
        XCTAssertFalse(try post(["msgtype": "m.text", "body": "123"]).isLargeEmoji)
        XCTAssertFalse(try post(["msgtype": "m.text", "body": "🎉🎉🎉🎉🎉🎉"]).isLargeEmoji)
    }

    // MARK: Pictures and files

    func testAPictureIsAPictureWithItsWords() throws {
        let plain = try post(picture())
        XCTAssertEqual(plain.kind, .picture)
        XCTAssertEqual(plain.spoken, "Bild")
        let captioned = try post(picture(["body": "Mein **Tisch**", "format": "org.matrix.custom.html", "formatted_body": "Mein <strong>Tisch</strong>"]))
        XCTAssertEqual(captioned.spoken, "Bild, Mein Tisch")
        XCTAssertEqual(try String(formatted(captioned).characters), "Mein Tisch")
        XCTAssertEqual(try post(["msgtype": "m.image", "body": "alt.png"]).kind, .word("Bild"), "no address")
    }

    func testVideosAndFilesKeepTheirWord() throws {
        for (type, word) in [("m.video", "Video"), ("m.file", "Datei"), ("m.audio", "Audio"), ("m.location", "Standort")] {
            let post = try post(["msgtype": type, "body": "name.x", "filename": "name.x", "url": "mxc://x/y"])
            XCTAssertEqual(post.kind, .word(word))
            XCTAssertEqual(post.spoken, word)
        }
        XCTAssertEqual(try post(["msgtype": "m.video", "body": "Seht mal", "filename": "a.mp4"]).spoken, "Video, Seht mal")
    }

    /// The place a picture takes is known before it loads.
    func testThePlaceOfAPicture() {
        XCTAssertEqual(ChatPostPicture.place(for: CGSize(width: 1600, height: 900)), CGSize(width: 240, height: 135))
        XCTAssertEqual(ChatPostPicture.place(for: CGSize(width: 900, height: 1800)), CGSize(width: 90, height: 180))
        XCTAssertEqual(ChatPostPicture.place(for: nil), CGSize(width: 100, height: 100))
        XCTAssertEqual(ChatPostPicture.place(for: CGSize(width: 8000, height: 100)), CGSize(width: 240, height: 80), "not a line")
        XCTAssertEqual(ChatPostPicture.place(for: CGSize(width: 100, height: 100)), CGSize(width: 100, height: 100), "not blown up")
    }

    // MARK: The card

    private func card(_ events: [[String: Any]], others: [String: [String: Any]] = [:], blocked: Set<String> = []) async throws -> CatchUpCard {
        let card = await loader(events, others: others, blocked: { blocked }).card(for: group)
        return try XCTUnwrap(card)
    }

    private let group = CatchUpGroup(roomID: "!a:x", root: nil, newest: Date(timeIntervalSince1970: 99))

    private func loader(_ events: [[String: Any]], others: [String: [String: Any]] = [:], blocked: @escaping @MainActor () -> Set<String>) -> CatchUpLoader {
        var feed = ChatNewsFeed(userID: me)
        feed.setReadBase(Date(timeIntervalSince1970: 5))
        let member: [String: Any] = ["event_id": "$0", "sender": me, "type": "m.room.member", "state_key": me, "origin_server_ts": 0,
                                     "content": ["membership": "join"]]
        _ = feed.sync(["rooms": ["!a:x": ["initial": true, "timeline": events, "required_state": [member]]]])
        let store = ChatNewsStore(around: .init())
        store.show(feed, rooms: ["!a:x"])
        return CatchUpLoader(api: { _, path in
            if let id = others.keys.first(where: { path.hasSuffix("/event/\(iphoneblog.MatrixREST.segment($0))") }) {
                return try JSONSerialization.data(withJSONObject: others[id] ?? [:])
            }
            guard path.contains("/messages?") else { throw URLError(.fileDoesNotExist) }
            return try JSONSerialization.data(withJSONObject: ["chunk": Array(events.reversed())])
        }, store: store, name: { ["@anna:x": "Anna", "@ben:x": "Ben"][$0] ?? $0 }, title: { _, _ in nil }, roomName: { _ in "Raum" },
        blocked: blocked, me: me)
    }

    /// The card behind the open one was made before the block: it is made again when its turn comes.
    func testACardMadeBeforeABlockIsMadeAgain() async throws {
        var blocked: Set<String> = []
        let loader = loader([event(10, ["msgtype": "m.text", "body": "Von Anna"]), event(11, ["msgtype": "m.text", "body": "Von Ben"], sender: ben)]) { blocked }
        let first = await loader.card(for: group)
        XCTAssertEqual(first?.new.map(\.post.spoken), ["Von Anna", "Von Ben"])
        blocked = [ben]
        XCTAssertEqual(loader.cached(group)?.new.map(\.post.spoken), ["Von Anna"], "before it is made again")
        let again = await loader.card(for: group)
        XCTAssertEqual(again?.new.map(\.post.spoken), ["Von Anna"])
        blocked = []
        let back = await loader.card(for: group)
        XCTAssertEqual(back?.new.map(\.post.spoken), ["Von Anna", "Von Ben"], "unblocked it is back")
    }

    /// The card on screen, before it is loaded again (ios#609): neither a post nor a quote of theirs.
    func testABlockClearsTheCardAtOnce() async throws {
        let others = ["$3": event(3, ["msgtype": "m.text", "body": "Frage"], sender: ben)]
        let made = try await card([event(10, reply("Ja", to: "$3")), event(11, ["msgtype": "m.text", "body": "Von Ben"], sender: ben)], others: others)
        XCTAssertEqual(made.new.map(\.post.spoken), ["Antwort auf Ben: Frage\nJa", "Von Ben"])
        let cleared = made.without([ben])
        XCTAssertEqual(cleared.new.map(\.post.spoken), ["Ja"])
        XCTAssertNil(cleared.new.first?.post.quote)
        XCTAssertEqual(made.without([]), made)
    }

    private func reply(_ body: String, to id: String) -> [String: Any] {
        ["msgtype": "m.text", "body": body, "m.relates_to": ["m.in_reply_to": ["event_id": id]]]
    }

    func testAnAnswerShowsWhatItAnswers() async throws {
        let others = ["$3": event(3, ["msgtype": "m.text", "body": "Frage"], sender: ben)]
        let shown = try await card([event(10, reply("Ja", to: "$3"))], others: others)
        XCTAssertEqual(shown.new.map(\.post.spoken), ["Antwort auf Ben: Frage\nJa"])
        XCTAssertNotNil(shown.new.first?.post.quote)
        let hidden = try await card([event(10, reply("Ja", to: "$3"))], others: others, blocked: [ben])
        XCTAssertEqual(hidden.new.map(\.post.spoken), ["Ja"], "nothing of a blocked person")
        let gone = try await card([event(10, reply("Ja", to: "$3"))])
        XCTAssertEqual(gone.new.map(\.post.spoken), ["Ja"])
    }

    /// The quote's own text, which the view draws: a video without a caption has its word there too.
    func testTheQuoteOfAVideoAndOfAMention() async throws {
        let video: [String: Any] = ["msgtype": "m.video", "body": "a.mp4", "filename": "a.mp4", "url": "mxc://x/y"]
        let shown = try await card([event(10, reply("Ja", to: "$3"))], others: ["$3": event(3, video, sender: ben)])
        guard case .loaded(_, _, .message(let content)) = shown.new.first?.post.quote else { return XCTFail("no quote") }
        XCTAssertEqual(ChatPost.text(of: content).plain, "Video")
        XCTAssertEqual(ChatPostModel.members([ben: "Ben B."])[ben]?.displayName, "Ben B.")
    }

    func testMentionsHaveTheirNamesBeforeTheCardShows() async throws {
        let shown = try await card([event(10, html("ben", "<a href=\"https://matrix.to/#/@ben:x\">ben</a>?"))])
        XCTAssertEqual(ChatPosts.names[ben], "Ben")
        XCTAssertEqual(shown.new.first?.post.spoken, "@Ben?")
    }

    /// Three pictures and the text before them are one row, and "Gelesen" still reads to the last.
    func testPicturesSentTogetherAreOneRow() async throws {
        let shown = try await card([event(10, ["msgtype": "m.text", "body": "davor"], sender: ben), event(20, ["msgtype": "m.text", "body": "Seht mal"]),
                                    event(21, picture()), event(22, picture()), event(23, picture()), event(50, picture())])
        XCTAssertEqual(CatchUpCard.rows(shown.new).map { $0.lines.map(\.id) }, [["$10"], ["$20", "$21", "$22", "$23"], ["$50"]])
        XCTAssertEqual(shown.newest?.id, "$50")
        XCTAssertEqual(CatchUpCard.rows([]), [])
    }
}
