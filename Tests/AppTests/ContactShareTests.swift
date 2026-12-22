import XCTest
@testable import iphoneblog

/// "Kontaktdaten an <Name> senden" against the server's contract (infra docs/matrix.md).
@MainActor
final class ContactShareTests: XCTestCase {
    func testRequestCarriesPhoneOnlyWhenChosen() throws {
        let both = ContactShare.request(to: "@rudi:iphoneblog.de", fields: [.email, .phone], phone: " +49 170 1234567 ", note: "  Hallo  ")
        XCTAssertEqual(try json(both), ["to": "@rudi:iphoneblog.de", "fields": ["email", "phone"], "phone": "+49 170 1234567", "note": "Hallo"])
        let email = ContactShare.request(to: "@rudi:iphoneblog.de", fields: [.email], phone: "0170 1234567", note: " ")
        XCTAssertEqual(try json(email), ["to": "@rudi:iphoneblog.de", "fields": ["email"]])
    }

    func testPhoneNumbersAsTheServerAccepts() {
        for ok in ["+49 170 1234567", "0170/1234567", "(089) 123-456", "123456"] { XCTAssertTrue(ContactShare.isPhoneNumber(ok), ok) }
        for bad in ["12345", "0170 12345678901234567", "0170 123 abc", "", "+49 170 1234567 ext. 2"] {
            XCTAssertFalse(ContactShare.isPhoneNumber(bad), bad)
        }
    }

    /// Filled in from the contacts: non-breaking spaces and hyphens, invisible direction marks.
    func testCleansANumberFromTheContacts() throws {
        let filled = "\u{202A}+49\u{00A0}170\u{202F}123\u{2011}4567\u{202C}\u{200E}"
        XCTAssertEqual(ContactShare.cleanPhoneNumber(filled), "+49 170 123-4567")
        XCTAssertTrue(ContactShare.isPhoneNumber(filled))
        let request = ContactShare.request(to: "@rudi:iphoneblog.de", fields: [.phone], phone: filled, note: "")
        XCTAssertEqual(request.phone, "+49 170 123-4567")
        XCTAssertEqual(ContactShare.cleanPhoneNumber("(089) 123/45.6-7"), "(089) 123/45.6-7")
        XCTAssertFalse(ContactShare.isPhoneNumber("\u{202A}0170\u{00A0}123\u{00A0}abc\u{202C}"))
    }

    /// The line at the greyed-out button: only what the person can fix.
    func testSaysWhatIsMissing() {
        let offer = ContactShare.Offer(member: true, fields: [.email, .phone], email: "a@b.de")
        func missing(_ fields: [ContactShare.Field], _ phone: String = "", offer: ContactShare.Offer?) -> String? {
            ContactShare.missing(offer: offer, fields: fields, phone: phone)
        }
        XCTAssertEqual(missing([], offer: offer), "Wähle aus, was du senden willst.")
        for empty in ["", "  ", "\u{00A0}\u{200E}"] {
            XCTAssertEqual(missing([.phone], empty, offer: offer), "Gib deine Telefonnummer ein.")
            XCTAssertEqual(missing([.email, .phone], empty, offer: offer), "Gib deine Telefonnummer ein.")
        }
        XCTAssertEqual(missing([.phone], "12345", offer: offer), "Die Telefonnummer sieht nicht richtig aus.")
        XCTAssertEqual(missing([.email, .phone], "0170 123 abc", offer: offer), "Die Telefonnummer sieht nicht richtig aus.")

        XCTAssertNil(missing([.phone], "+49 170 1234567", offer: offer))
        XCTAssertNil(missing([.email], offer: offer))
        XCTAssertNil(missing([.email], "123", offer: offer), "a number left behind a switched-off phone counts")

        XCTAssertNil(missing([], offer: nil), "still loading, or loading failed")
        XCTAssertNil(missing([], offer: .init(member: false, fields: [], email: nil)))
        XCTAssertNil(missing([], offer: .init(member: true, fields: [.email], email: nil)), "nothing to choose from")
    }

    func testOnlyWithAnotherPerson() {
        XCTAssertTrue(ContactShare.canShare(with: "@rudi:iphoneblog.de", me: "@tim:iphoneblog.de"))
        XCTAssertFalse(ContactShare.canShare(with: "@tim:iphoneblog.de", me: "@tim:iphoneblog.de"))
        XCTAssertFalse(ContactShare.canShare(with: "@iphoneblog:iphoneblog.de", me: "@tim:iphoneblog.de"))
    }

    func testRefusalsBecomeGermanMessages() {
        let limit = Data(#"{"errcode":"M_LIMIT_EXCEEDED","retry_after_ms":125000}"#.utf8)
        XCTAssertEqual(ContactShare.Failure.from(status: 429, body: limit), .tooMany(retryMinutes: 3))
        XCTAssertEqual(ContactShare.Failure.from(status: 404, body: Data()), .recipientUnavailable)
        XCTAssertEqual(ContactShare.Failure.from(status: 403, body: Data()), .notMember)
        let off = Data(#"{"errcode":"DE.IPHONEBLOG.SHARES_OFF","error":"recipient does not receive shares"}"#.utf8)
        XCTAssertEqual(ContactShare.Failure.from(status: 403, body: off), .sharesOff)
        XCTAssertEqual(ContactShare.Failure.sharesOff.message, "Dieses Mitglied empfängt keine Kontaktdaten.")
        XCTAssertEqual(ContactShare.Failure.from(status: 502, body: Data()), .mailFailed)
        XCTAssertEqual(ContactShare.Failure.from(status: 500, body: Data()), .other)
    }

    /// `receive` in the GET (infra#136); a server without it counts as on, as in the web chat.
    func testOfferReadsReceive() throws {
        let off = try JSONDecoder().decode(ContactShare.Offer.self, from: Data(#"{"member":true,"fields":["email"],"email":"a@b.de","receive":false}"#.utf8))
        XCTAssertFalse(off.receive)
        let old = try JSONDecoder().decode(ContactShare.Offer.self, from: Data(#"{"member":true,"fields":["email"],"email":null}"#.utf8))
        XCTAssertTrue(old.receive)
    }

    /// "Kontaktdaten von anderen empfangen": a refused PUT puts the switch back and says so;
    /// a good one keeps what the server stored.
    func testFailedSaveRestoresTheSwitch() async {
        var sent: [Bool] = []
        var fail = true
        let model = ReceiveContactsModel(
            load: { ContactShare.Offer(member: true, fields: [.email], email: nil, receive: true) },
            save: { receive in
                sent.append(receive)
                if fail { throw ContactShare.Failure.other }
                return receive
            })
        await model.refresh()
        XCTAssertEqual(model.receive, true)
        XCTAssertTrue(model.isMember)

        await model.set(false)
        XCTAssertEqual(sent, [false])
        XCTAssertEqual(model.receive, true, "the switch stayed off after a failed PUT")
        XCTAssertEqual(model.error, ReceiveContactsModel.saveFailed)
        XCTAssertFalse(model.saving)

        fail = false
        await model.set(false)
        XCTAssertEqual(sent, [false, false])
        XCTAssertEqual(model.receive, false)
        XCTAssertNil(model.error)
    }

    /// A non-member's GET answers 403: no switch, no error.
    func testNoSwitchForNonMembers() async {
        let model = ReceiveContactsModel(load: { throw ContactShare.Failure.notMember }, save: { $0 })
        await model.refresh()
        XCTAssertFalse(model.isMember)
        XCTAssertNil(model.receive)
        XCTAssertNil(model.error)
    }

    private func json(_ request: ContactShare.Request) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? NSDictionary)
    }
}
