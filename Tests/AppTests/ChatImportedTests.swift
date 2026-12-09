import XCTest
@testable import IBChatKit

/// Messages imported from Slack (ChatImported): told by the importer's content key alone.
@MainActor
final class ChatImportedTests: XCTestCase {
    override func setUp() {
        ChatImported.reset()
        ChatKitBots.ids = []
    }

    override func tearDown() {
        ChatImported.reset()
        ChatKitBots.ids = []
    }

    private func event(_ content: String) -> String {
        #"{"type":"m.room.message","sender":"@slack_u1:example.org","content":\#(content)}"#
    }

    func testTheImportersKeyGivesTheChannel() {
        let json = event(#"{"msgtype":"m.text","body":"Moin","de.iphoneblog.imported":{"source":"slack","channel":"macos","ts":"1409850000.000100"}}"#)
        XCTAssertEqual(ChatImported.origin(json: json), .init(channel: "macos"))
    }

    func testAHashInTheChannelIsDropped() {
        let json = event(##"{"body":"x","de.iphoneblog.imported":{"source":"slack","channel":"#ios27"}}"##)
        XCTAssertEqual(ChatImported.origin(json: json)?.channel, "ios27")
    }

    func testOwnMessagesAndOtherSourcesAreNotImported() {
        XCTAssertNil(ChatImported.origin(json: event(#"{"msgtype":"m.text","body":"Moin"}"#)))
        XCTAssertNil(ChatImported.origin(json: event(#"{"body":"x","de.iphoneblog.imported":{"source":"irc","channel":"a"}}"#)))
        XCTAssertNil(ChatImported.origin(json: event(#"{"body":"x","de.iphoneblog.imported":"slack"}"#)))
        XCTAssertNil(ChatImported.origin(json: "not json"))
        XCTAssertNil(ChatImported.origin(json: nil))
    }

    func testTheSenderAloneMarksNothing() {
        // A @slack_ author without the importer's key is an ordinary message.
        ChatImported.record(eventID: "$own", json: event(#"{"body":"x"}"#))
        XCTAssertTrue(ChatImported.isKnown("$own"))
        XCTAssertFalse(ChatImported.marksSender(eventID: "$own", senderID: "@slack_u1:example.org"))
        XCTAssertNil(ChatImported.channelLabel(eventID: "$own"))
    }

    func testAnImportedMessageGetsTheMarkAndItsChannel() {
        ChatImported.record(eventID: "$a", json: event(#"{"body":"x","de.iphoneblog.imported":{"source":"slack","channel":"macos"}}"#))
        XCTAssertTrue(ChatImported.marksSender(eventID: "$a", senderID: "@slack_u1:example.org"))
        XCTAssertEqual(ChatImported.channelLabel(eventID: "$a"), "#macos")
    }

    func testBotsGetNoMarkButKeepTheirChannel() {
        ChatKitBots.ids = ["@bot:example.org"]
        ChatImported.record(eventID: "$b", json: event(#"{"body":"x","de.iphoneblog.imported":{"source":"slack","channel":"rss"}}"#))
        XCTAssertFalse(ChatImported.marksSender(eventID: "$b", senderID: "@bot:example.org"))
        XCTAssertEqual(ChatImported.channelLabel(eventID: "$b"), "#rss")
    }

    func testNoChannelMeansNoLabel() {
        ChatImported.record(eventID: "$c", json: event(#"{"body":"x","de.iphoneblog.imported":{"source":"slack"}}"#))
        XCTAssertTrue(ChatImported.marksSender(eventID: "$c", senderID: "@slack_u2:example.org"))
        XCTAssertNil(ChatImported.channelLabel(eventID: "$c"))
    }

    func testUnknownEventsAndSignOut() {
        XCTAssertFalse(ChatImported.isKnown("$x"))
        XCTAssertNil(ChatImported.origin(eventID: nil))
        ChatImported.record(eventID: "$x", json: event(#"{"body":"x","de.iphoneblog.imported":{"source":"slack","channel":"a"}}"#))
        ChatImported.reset()
        XCTAssertFalse(ChatImported.isKnown("$x"))
    }
}
