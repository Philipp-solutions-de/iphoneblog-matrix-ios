@testable import iphoneblog
import XCTest

final class PushTextTests: XCTestCase {
    /// Thorsten's lock screen: "##one-Chat" and the raw markdown mention without its space.
    func testTheMessageFromThorstensLockScreen() {
        XCTAssertEqual(PushText.title(room: "#one-Chat", inThread: false), "#one-Chat")
        let body = "Das gefällt dem [Philip Braeunlich](https://matrix.to/#/@phlp:iphoneblog.de)nicht"
        XCTAssertEqual(PushText.plain(body: body), "Das gefällt dem @Philip Braeunlich nicht")
    }

    func testFormattedBodyWinsAndMentionsReadAsNames() {
        let html = #"Das gefällt dem <a href="https://matrix.to/#/@phlp:iphoneblog.de">Philip Braeunlich</a> <strong>nicht</strong> &amp; mir auch nicht"#
        XCTAssertEqual(PushText.plain(body: "egal", formattedBody: html),
                       "Das gefällt dem @Philip Braeunlich nicht & mir auch nicht")
    }

    func testMarkdownMarksGo() {
        XCTAssertEqual(PushText.plain(body: "**Fett**, *kursiv*, `Code` und [ein Link](https://example.org)"),
                       "Fett, kursiv, Code und ein Link")
        XCTAssertEqual(PushText.plain(body: "> <@a:b> Zitat\n\nDie Antwort"), "Die Antwort")
        XCTAssertEqual(PushText.plain(body: "Datei_name_mit_unterstrichen bleibt"), "Datei_name_mit_unterstrichen bleibt")
    }

    func testTitles() {
        XCTAssertEqual(PushText.title(room: "Fotos", inThread: false), "#Fotos")
        XCTAssertEqual(PushText.title(room: "#one-Chat", inThread: true), "#one-Chat · Thread")
    }

    /// Alex's message in #bugs (2026-11-17), from the iOS build before #30: the pill as markdown
    /// in body, a correct formatted_body. Either way the preview reads "@Kyrios".
    func testAlexsMentionReadsAsAName() {
        let body = "[Kyrios](https://matrix.to/#/@kyrios:iphoneblog.de) Wir könnten das so machen"
        let html = #"<a href="https://matrix.to/#/@kyrios:iphoneblog.de">Kyrios</a> Wir könnten das so machen"#
        XCTAssertEqual(PushText.plain(body: body), "@Kyrios Wir könnten das so machen")
        XCTAssertEqual(PushText.plain(body: body, formattedBody: html), "@Kyrios Wir könnten das so machen")
    }

    /// The blog bot's article push (Thorsten, 2026-11-30: "@room ist Quatsch"): the title alone.
    func testBotTextWithoutRoomPing() {
        XCTAssertEqual(PushText.withoutRoomPing("@room „Apple partners with news organisations“"), "„Apple partners with news organisations“")
        XCTAssertEqual(PushText.withoutRoomPing("＠room: Neuer Artikel"), "Neuer Artikel")
        XCTAssertEqual(PushText.withoutRoomPing("„Titel“"), "„Titel“")
        XCTAssertEqual(PushText.withoutRoomPing("Ein @room mittendrin"), "Ein @room mittendrin")
        XCTAssertEqual(PushText.withoutRoomPing("@roomie hallo"), "@roomie hallo")
    }

    /// The extension's direct read (2026-12-01): a raw event's content gives the same words as the SDK path.
    func testRawEventContent() {
        let mention: [String: Any] = ["msgtype": "m.text", "body": "[Anna](https://matrix.to/#/@anna:iphoneblog.de) schau mal",
                                      "format": "org.matrix.custom.html",
                                      "formatted_body": "<a href=\"https://matrix.to/#/@anna:iphoneblog.de\">Anna</a> schau mal"]
        XCTAssertEqual(PushText.body(ofContent: mention), "@Anna schau mal")
        XCTAssertEqual(PushText.body(ofContent: ["msgtype": "m.emote", "body": "winkt"]), "* winkt")
        XCTAssertEqual(PushText.body(ofContent: ["msgtype": "m.image", "body": "IMG_1.jpg"]), "Bild")
        XCTAssertEqual(PushText.body(ofContent: ["msgtype": "m.image", "body": "Mein Hund", "filename": "IMG_1.jpg"]), "Mein Hund")
        XCTAssertEqual(PushText.body(ofContent: ["msgtype": "m.file", "body": "x", "filename": "dokument.pdf"]), "dokument.pdf")
        XCTAssertNil(PushText.threadRoot(ofContent: mention))
        XCTAssertEqual(PushText.threadRoot(ofContent: ["m.relates_to": ["rel_type": "m.thread", "event_id": "$root"]]), "$root")
        XCTAssertEqual(PushText.localPart("@anna:iphoneblog.de"), "anna")
    }

    /// hub#97: a picture's caption and the sender show no server part either.
    func testCaptionAndSenderWithoutTheServerPart() {
        let link = "https://matrix.to/#/@anna:iphoneblog.de"
        let caption = "[@anna:iphoneblog.de](\(link)) schau mal"
        let html = "<a href=\"\(link)\">@anna:iphoneblog.de</a> schau mal"
        XCTAssertEqual(PushText.caption(caption, formattedBody: html), "@anna schau mal")
        XCTAssertEqual(PushText.caption(caption, formattedBody: nil), "@anna schau mal")
        XCTAssertEqual(PushText.caption("Mein Hund", formattedBody: nil), "Mein Hund")
        XCTAssertEqual(PushText.caption(nil, formattedBody: nil), "Bild")
        XCTAssertEqual(PushText.caption(" ", formattedBody: nil), "Bild")
        XCTAssertEqual(PushText.body(ofContent: ["msgtype": "m.image", "body": caption, "filename": "IMG_1.jpg",
                                                 "format": "org.matrix.custom.html", "formatted_body": html]), "@anna schau mal")

        XCTAssertEqual(PushText.senderName("Anna", userID: "@anna:iphoneblog.de"), "Anna")
        XCTAssertEqual(PushText.senderName(nil, userID: "@anna:iphoneblog.de"), "anna")
        XCTAssertEqual(PushText.senderName("@anna:iphoneblog.de", userID: "@anna:iphoneblog.de"), "@anna")
    }
}
