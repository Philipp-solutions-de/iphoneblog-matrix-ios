import XCTest
@testable import iphoneblog

/// "Kontaktdaten an <Name> senden" against the server's contract (infra docs/matrix.md).
@MainActor
final class ContactShareTests: XCTestCase {
    /// A member with an address, on a server that takes another one.
    private let offer = ContactShare.Offer(member: true, fields: [.email, .phone], email: "tim@example.org", customEmail: true)
    /// The same on a server from before hub#163.
    private let oldOffer = ContactShare.Offer(member: true, fields: [.email, .phone], email: "tim@example.org")
    /// An account without an address.
    private let noOwn = ContactShare.Offer(member: true, fields: [.phone], email: nil, customEmail: true)

    func testRequestCarriesPhoneOnlyWhenChosen() throws {
        let both = ContactShare.request(to: "@rudi:iphoneblog.de", fields: [.email, .phone], phone: " +49 170 1234567 ", note: "  Hallo  ", other: nil, offer: offer)
        XCTAssertEqual(try json(both), ["to": "@rudi:iphoneblog.de", "fields": ["email", "phone"], "phone": "+49 170 1234567", "note": "Hallo"])
        let email = ContactShare.request(to: "@rudi:iphoneblog.de", fields: [.email], phone: "0170 1234567", note: " ", other: nil, offer: offer)
        XCTAssertEqual(try json(email), ["to": "@rudi:iphoneblog.de", "fields": ["email"]])
    }

    // MARK: - Another address (hub#163)

    private func email(_ other: String?, _ fields: [ContactShare.Field] = [.email], offer: ContactShare.Offer?) -> String? {
        ContactShare.request(to: "@rudi:x", fields: fields, phone: "0170 1234567", note: "", other: other, offer: offer).email
    }

    func testRequestCarriesOnlyAnotherAddress() throws {
        let request = ContactShare.request(to: "@rudi:x", fields: [.email], phone: "", note: "", other: " tim.privat@example.com\u{200E} ", offer: offer)
        XCTAssertEqual(try json(request), ["to": "@rudi:x", "fields": ["email"], "email": "tim.privat@example.com"])
        XCTAssertNil(email("Tim@Example.org", offer: offer), "the account's own address, typed")
        XCTAssertNil(email("tim.privat@example.com", [.phone], offer: offer), "email is not chosen")
        XCTAssertNil(email(nil, offer: offer))
        XCTAssertEqual(email("tim.privat@example.com", offer: noOwn), "tim.privat@example.com")
    }

    /// An older server ignores `email` and mails the account's address without an error.
    func testWithoutTheServersWordNoOtherAddressGoesOut() {
        for old in [nil, oldOffer] {
            XCTAssertFalse(ContactShare.usesOther(true, offer: old))
            XCTAssertNil(email("tim.privat@example.com", offer: old))
        }
        XCTAssertFalse(ContactShare.usesOther(true, offer: .init(member: true, fields: [.phone], email: nil)))
        XCTAssertTrue(ContactShare.usesOther(true, offer: offer))
        XCTAssertFalse(ContactShare.usesOther(false, offer: offer))
        XCTAssertTrue(ContactShare.usesOther(false, offer: noOwn), "without an address in the account there is only the other one")
    }

    func testOfferReadsCustomEmail() throws {
        func custom(_ field: String) throws -> Bool {
            let body = #"{"member":true,"fields":["email"],"email":"a@b.de","receive":true"# + field + "}"
            return try JSONDecoder().decode(ContactShare.Offer.self, from: Data(body.utf8)).customEmail
        }
        XCTAssertTrue(try custom(#","custom_email":true"#))
        for no in ["", #","custom_email":false"#, #","custom_email":null"#, #","custom_email":"true""#] {
            XCTAssertFalse(try custom(no), no)
        }
    }

    /// The server's rule: one plain address, since it goes into a mail header.
    func testEmailAddressesAsTheServerAccepts() {
        let long = String(repeating: "a", count: 64)
        for ok in ["a@b.de", "tim.privat+x@mail.example.com", "o'neil@example.org", "a_b-c@ex-ample.co", "t@xn--mller-kva.de", long + "@example.org"] {
            XCTAssertTrue(ContactShare.isEmailAddress(ok), ok)
        }
        for bad in ["", "tim", "tim@", "@example.org", "tim@example", "tim@example.org.", "tim@@example.org", ".tim@example.org",
                    "tim.@example.org", "t..m@example.org", "tim@-example.org", "tim@example-.org", "tim@127.0.0.1", "tim@[127.0.0.1]",
                    "Tim <tim@example.org>", "tim@example.org,rudi@example.org", "tim@example.org rudi@example.org", "tim@example.org\n",
                    "tim@example.org\r\nBcc: rudi@example.org", "t\u{0301}im@example.org", "tím@example.org", "tim@müller.de",
                    "\"tim\"@example.org", "tim@example.org\u{200E}", "a" + long + "@example.org",
                    "tim@" + Array(repeating: String(repeating: "b", count: 60), count: 5).joined(separator: ".") + ".de"] {
            XCTAssertFalse(ContactShare.isEmailAddress(bad), bad.debugDescription)
        }
    }

    /// The last question names exactly what goes out, and that the address was typed.
    func testConfirmationNamesWhatGoesOut() {
        func text(_ other: String?, _ fields: [ContactShare.Field]) -> String {
            let request = ContactShare.request(to: "@rudi:x", fields: fields, phone: " 0170\u{00A0}1234567", note: "", other: other, offer: offer)
            return ContactShare.confirmation(request, offer: offer, name: "Rudi")
        }
        let end = "\n\nRudi kann sie danach behalten und weitergeben."
        XCTAssertEqual(text(nil, [.email, .phone]), "E-Mail: tim@example.org\nTelefon: 0170 1234567" + end)
        XCTAssertEqual(text(" tim.privat@example.com", [.email, .phone]), "E-Mail: tim.privat@example.com\nTelefon: 0170 1234567"
            + "\n\nIn der E-Mail steht, dass du diese Adresse selbst eingetippt hast und sie nicht die deines iPhoneBlog-Kontos ist." + end)
        XCTAssertEqual(text("tim.privat@example.com", [.phone]), "Telefon: 0170 1234567" + end)
    }

    // MARK: - Remembered for next time

    private let me = "@tim:x"

    private func remember(_ fields: [ContactShare.Field], phone: String = "", other: String? = nil, offer: ContactShare.Offer?, in store: RememberedContacts) {
        store.remember(ContactShare.request(to: "@rudi:x", fields: fields, phone: phone, note: "", other: other, offer: offer), offer: offer, for: me)
    }

    /// A keychain item of this test alone.
    private func emptyStore() -> RememberedContacts {
        let store = RememberedContacts(service: "contact-share-tests.\(UUID().uuidString)", accessGroup: nil)
        addTeardownBlock { [me] in store.forget(userID: me) }
        return store
    }

    func testRemembersWhatWentOut() {
        let store = emptyStore()
        XCTAssertEqual(store.load(for: me), .init())
        remember([.email, .phone], phone: "0170 1234567", other: "tim.privat@example.com", offer: offer, in: store)
        XCTAssertEqual(store.load(for: me), .init(phone: "0170 1234567", email: "tim.privat@example.com"))
        XCTAssertEqual(store.load(for: "@rudi:x"), .init(), "another account sees it")

        remember([.phone], phone: "089 123456", offer: offer, in: store)
        XCTAssertEqual(store.load(for: me), .init(phone: "089 123456", email: "tim.privat@example.com"), "what was not shared stays")
        remember([.email], offer: oldOffer, in: store)
        XCTAssertEqual(store.load(for: me).email, "tim.privat@example.com", "no choice was offered, so nothing was chosen")
        remember([.email], offer: offer, in: store)
        XCTAssertEqual(store.load(for: me), .init(phone: "089 123456"), "the account's address was chosen")
    }

    func testLeavesOutWhatNoLongerPasses() {
        let store = emptyStore()
        store.remember(.init(to: "@rudi:x", fields: [.email, .phone], email: "tim@", phone: "123", note: nil, dryRun: nil), offer: offer, for: me)
        XCTAssertEqual(store.load(for: me), .init())
    }

    /// Both sign-outs, and deleting the account, which signs out (AppModel.forgetAccount).
    func testSignOutForgets() {
        let store = emptyStore()
        remember([.email, .phone], phone: "0170 1234567", other: "tim.privat@example.com", offer: offer, in: store)
        let session = SessionStore(service: "contact-share-tests.\(UUID().uuidString)", accessGroup: nil)
        AppModel(homeserverURL: "https://example.org", store: session, contacts: store).forgetAccount(userID: me)
        XCTAssertEqual(store.load(for: me), .init())
    }

    func testStaysOnThisDevice() {
        XCTAssertEqual(RememberedContacts.accessibility, kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
    }

    // MARK: -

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
        let request = ContactShare.request(to: "@rudi:iphoneblog.de", fields: [.phone], phone: filled, note: "", other: nil, offer: offer)
        XCTAssertEqual(request.phone, "+49 170 123-4567")
        XCTAssertEqual(ContactShare.cleanPhoneNumber("(089) 123/45.6-7"), "(089) 123/45.6-7")
        XCTAssertFalse(ContactShare.isPhoneNumber("\u{202A}0170\u{00A0}123\u{00A0}abc\u{202C}"))
    }

    /// The line at the greyed-out button: only what the person can fix.
    func testSaysWhatIsMissing() {
        let offer = ContactShare.Offer(member: true, fields: [.email, .phone], email: "a@b.de")
        func missing(_ fields: [ContactShare.Field], _ phone: String = "", offer: ContactShare.Offer?) -> String? {
            ContactShare.missing(offer: offer, fields: fields, phone: phone, other: nil)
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

    func testSaysWhatIsMissingInAnotherAddress() {
        func missing(_ other: String, _ fields: [ContactShare.Field] = [.email], phone: String = "", offer: ContactShare.Offer) -> String? {
            ContactShare.missing(offer: offer, fields: fields, phone: phone, other: other)
        }
        for offer in [offer, noOwn] {
            for empty in ["", "  ", "\u{200E}"] { XCTAssertEqual(missing(empty, offer: offer), "Gib die andere E-Mail-Adresse ein.") }
            XCTAssertEqual(missing("tim@", offer: offer), "Die E-Mail-Adresse sieht nicht richtig aus.")
            XCTAssertEqual(missing("tim@", [.email, .phone], offer: offer), "Die E-Mail-Adresse sieht nicht richtig aus.")
            XCTAssertEqual(missing("a@b.de", [.email, .phone], offer: offer), "Gib deine Telefonnummer ein.")
            XCTAssertNil(missing(" a@b.de ", offer: offer))
            XCTAssertNil(missing("tim@", [.phone], phone: "0170 1234567", offer: offer), "an address left behind a switched-off email counts")
            XCTAssertEqual(missing("", [], offer: offer), "Wähle aus, was du senden willst.")
        }
        XCTAssertNil(missing("tim@", offer: oldOffer), "an address that is not offered counts")
        XCTAssertEqual(ContactShare.missing(offer: .init(member: true, fields: [], email: nil, customEmail: true), fields: [], phone: "", other: ""),
                       "Wähle aus, was du senden willst.", "another address can still go out")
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
