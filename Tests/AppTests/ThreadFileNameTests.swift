import XCTest
@testable import iphoneblog

/// The thread file names each reply's writer. The server falls back to the full user ID when it
/// finds no display name, as it can right after a first comment, until the file is written again;
/// the app showed that ID under the article for a moment (#456). A reply's name never shows the
/// server part: a full ID reads "@name", a real name stays as it is.
final class ThreadFileNameTests: XCTestCase {
    private func reply(named name: String) throws -> GuestAPI.Reply {
        let json = #"{"root":{"root_event_id":"$root","title":"Artikel","published_ts":1,"reply_count":1},"replies":[{"event_id":"$r1","ts":1,"sender_name":"\#(name)","body":"Erster Kommentar"}],"next":null}"#
        let page = try GuestAPI.decoder.decode(GuestAPI.ThreadPage.self, from: Data(json.utf8))
        return try XCTUnwrap(page.replies.first)
    }

    func testAFullIDShowsWithoutItsServer() throws {
        XCTAssertEqual(try reply(named: "@neu:iphoneblog.de").senderName, "@neu")
        XCTAssertEqual(try reply(named: "@neu:localhost").senderName, "@neu")
    }

    func testANameStaysAsItIs() throws {
        XCTAssertEqual(try reply(named: "Jana Sommer").senderName, "Jana Sommer")
        XCTAssertEqual(try reply(named: "Rudi").senderName, "Rudi")
    }

    /// The rest of the reply still decodes as before.
    func testTheReplyKeepsItsFields() throws {
        let reply = try reply(named: "@neu:iphoneblog.de")
        XCTAssertEqual(reply.eventId, "$r1")
        XCTAssertEqual(reply.body, "Erster Kommentar")
        XCTAssertEqual(reply.ts, 1)
        XCTAssertNil(reply.media)
    }
}
