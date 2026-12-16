import IBChatKit
@testable import iphoneblog
import XCTest

/// #443: one rule for how a person shows, never with the server part of their ID.
final class UserIDTextTests: XCTestCase {
    func testShownID() {
        XCTAssertEqual(UserIDText.localpart("@tester:iphoneblog.de"), "tester")
        XCTAssertEqual(UserIDText.shownID("@tester:localhost:8448"), "@tester")
        XCTAssertEqual(UserIDText.shownID("tester:localhost"), "@tester")
    }

    func testNameFallsBackToTheShownID() {
        XCTAssertEqual(UserIDText.name("Anna K.", userID: "@anna:x.de"), "Anna K.")
        XCTAssertEqual(UserIDText.name(nil, userID: "@anna:x.de"), "@anna")
        XCTAssertEqual(UserIDText.name("  ", userID: "@anna:x.de"), "@anna")
        XCTAssertEqual(UserIDText.name("@tester:localhost", userID: "@tester:localhost"), "@tester")
        XCTAssertEqual(UserIDText.name("Frage: wer?", userID: "@anna:x.de"), "Frage: wer?")
    }

    /// The reported "＠＠tester:localhost": one at sign, no server.
    func testMentionHasOneAtSign() {
        XCTAssertEqual(UserIDText.mention("Anna", userID: "@anna:x.de"), "@Anna")
        XCTAssertEqual(UserIDText.mention("@Kyrios", userID: "@k:x.de"), "@Kyrios")
        XCTAssertEqual(UserIDText.mention("@tester:localhost", userID: "@tester:localhost"), "@tester")
        XCTAssertEqual(UserIDText.mention(nil, userID: "@tester:localhost"), "@tester")
    }

    func testTwoPeopleWithOneName() {
        XCTAssertEqual(UserIDText.disambiguated("Anna", userID: "@anna2:x.de", ambiguous: true), "Anna (@anna2)")
        XCTAssertEqual(UserIDText.disambiguated("Anna", userID: "@anna2:x.de", ambiguous: false), "Anna")
        XCTAssertEqual(UserIDText.disambiguated("@anna:x.de", userID: "@anna:x.de", ambiguous: true), "@anna")
        XCTAssertNil(UserIDText.disambiguated(nil, userID: "@anna:x.de", ambiguous: true))
    }

    func testShorteningIDsInText() {
        XCTAssertEqual(UserIDText.shortening("@anna:iphoneblog.de schau mal."), "@anna schau mal.")
        XCTAssertEqual(UserIDText.shortening("hi @@tester:localhost, ok"), "hi @tester, ok")
        XCTAssertEqual(UserIDText.shortening("＠＠tester:localhost"), "@tester")
        XCTAssertEqual(UserIDText.shortening("https://matrix.to/#/@anna:x.de"), "https://matrix.to/#/@anna:x.de")
        XCTAssertEqual(UserIDText.shortening("anna@example.org: hallo"), "anna@example.org: hallo")
    }

    @MainActor
    func testPushAndPreviewText() {
        XCTAssertEqual(PushText.plain(body: "x", formattedBody: #"<a href="https://matrix.to/#/@tester:localhost">@tester:localhost</a> hi"#),
                       "@tester hi")
        XCTAssertEqual(PushText.plain(body: "[@tester:localhost](https://matrix.to/#/@tester:localhost) hi"), "@tester hi")
        XCTAssertEqual(PushText.mentions(body: "[@tester:localhost](https://matrix.to/#/@tester:localhost) hi"), ["@tester"])
        let preview = ChatPreviewText.make(body: "@tester:localhost hi", html: nil, ownUserID: "@me:localhost") { _ in nil }
        XCTAssertEqual(preview.text, "@tester hi")
    }
}
