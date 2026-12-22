import Foundation

/// "Kontaktdaten an <Name> senden" (Thorsten, 2026-11-17): one #one member sends another their email
/// address and/or a phone number. The chat server holds the account's address and mails the
/// recipient; nothing appears in the chat. The app sends an address only when it is another one,
/// typed here (hub#163); the mail then says so. Contract: infra docs/matrix.md, "Sharing contact
/// details". A member can turn off receiving shares
/// ("Kontaktdaten von anderen empfangen", infra#136, #217): `receive` in the GET, PUT to change it.
@MainActor
struct ContactShare {
    enum Field: String, Codable { case email, phone }

    /// What this account may share: `fields` lists what the server offers, `email` the address
    /// it would send. The server stores no phone number and no other address; this device keeps
    /// the last ones (RememberedContacts). `customEmail`: the server takes another address. One
    /// without the field ignores it and mails the account's without an error, so another address
    /// is offered only when it is true. `receive`: whether others may send to this account; a
    /// server without it counts as on, as the web chat does.
    struct Offer: Decodable, Equatable {
        let member: Bool
        let fields: [Field]
        let email: String?
        let customEmail: Bool
        let receive: Bool

        /// The account has an address to send.
        var hasOwnEmail: Bool { fields.contains(.email) && email != nil }

        init(member: Bool, fields: [Field], email: String?, customEmail: Bool = false, receive: Bool = true) {
            self.member = member
            self.fields = fields
            self.email = email
            self.customEmail = customEmail
            self.receive = receive
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            member = try c.decode(Bool.self, forKey: .member)
            fields = try c.decode([Field].self, forKey: .fields)
            email = try c.decodeIfPresent(String.self, forKey: .email)
            customEmail = (try? c.decodeIfPresent(Bool.self, forKey: .customEmail)) ?? false
            receive = try c.decodeIfPresent(Bool.self, forKey: .receive) ?? true
        }

        private enum CodingKeys: String, CodingKey { case member, fields, email, customEmail = "custom_email", receive }
    }

    /// The errcode of a share to a member who turned receiving off (403, also for `dry_run`).
    static let sharesOffCode = "DE.IPHONEBLOG.SHARES_OFF"

    enum Failure: Error, Equatable {
        case notMember, sharesOff, recipientUnavailable, tooMany(retryMinutes: Int?), mailFailed, invalid, other

        var message: String {
            switch self {
            case .notMember: "Kontaktdaten senden können nur #one-Mitglieder."
            case .sharesOff: "Dieses Mitglied empfängt keine Kontaktdaten."
            case .recipientUnavailable: "An diese Person lassen sich gerade keine Kontaktdaten senden."
            case .tooMany(let minutes?): "Du hast gerade oft Kontaktdaten gesendet. Versuch es in \(minutes) Minuten noch einmal."
            case .tooMany(nil): "Du hast gerade oft Kontaktdaten gesendet. Versuch es später noch einmal."
            case .mailFailed: "Die E-Mail ging nicht raus. Versuch es später noch einmal."
            case .invalid: "Das lässt sich so nicht senden. Prüf E-Mail-Adresse und Telefonnummer."
            case .other: "Das hat nicht geklappt. Es wurde nichts gesendet."
            }
        }

        static func from(status: Int, body: Data) -> Failure {
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            switch status {
            case 400: return .invalid
            case 403: return json?["errcode"] as? String == ContactShare.sharesOffCode ? .sharesOff : .notMember
            case 404: return .recipientUnavailable
            case 429:
                let millis = json?["retry_after_ms"] as? Double
                return .tooMany(retryMinutes: millis.map { max(1, Int(($0 / 60000).rounded(.up))) })
            case 502: return .mailFailed
            default: return .other
            }
        }
    }

    struct Request: Encodable, Equatable {
        let to: String
        let fields: [Field]
        /// Only another address than the account's.
        let email: String?
        let phone: String?
        let note: String?
        let dryRun: Bool?

        enum CodingKeys: String, CodingKey { case to, fields, email, phone, note, dryRun = "dry_run" }
    }

    let session: ChatSession
    static let path = "/_iphoneblog/v1/contact-share"

    /// Only another person, never the room bot (@iphoneblog).
    static func canShare(with userID: String, me: String) -> Bool {
        userID != me && MentionsModel.localpart(userID) != "iphoneblog"
    }

    /// 6 to 17 digits, written with + ( ) / . - and spaces, as the server accepts it.
    static func isPhoneNumber(_ text: String) -> Bool {
        let number = cleanPhoneNumber(text)
        let digits = number.filter(\.isNumber).count
        return (6...17).contains(digits) && number.allSatisfy { $0.isNumber || "+()/.- ".contains($0) }
    }

    /// The number in the characters the server accepts. One filled in from the contacts can carry
    /// non-breaking spaces and hyphens and invisible direction marks, which the server refuses.
    static func cleanPhoneNumber(_ text: String) -> String {
        var number = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\u{2010}", "\u{2011}": number.append("-")
            case _ where scalar.properties.generalCategory == .spaceSeparator: number.append(" ")
            case _ where scalar.properties.generalCategory == .format: break
            default: number.append(scalar)
            }
        }
        return String(number).trimmingCharacters(in: .whitespaces)
    }

    /// One plain address, as the server accepts it (matrix-bot `EMAIL`): ASCII, a host name with a
    /// top-level domain, no display name, no second address, no line break, no IP address.
    static func isEmailAddress(_ text: String) -> Bool {
        text.range(of: emailPattern, options: .regularExpression) != nil
    }

    private static let emailPattern: String = {
        let local = "[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+"
        let label = "[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
        return #"\A(?=.{6,254}\z)(?=[^@]{1,64}@)\#(local)(?:\.\#(local))*@(?:\#(label)\.)+(?=[A-Za-z])\#(label)\z"#
    }()

    /// Without the spaces and invisible direction marks AutoFill or a paste can leave around it.
    static func cleanEmailAddress(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
    }

    /// Whether another address than the account's goes out: only where the server takes one. An
    /// account without an address has only the other one.
    static func usesOther(_ chosen: Bool, offer: Offer?) -> Bool {
        guard let offer, offer.customEmail else { return false }
        return chosen || !offer.hasOwnEmail
    }

    /// What the person still has to do before "senden" works, or nil: nothing is missing, or it is
    /// nothing they can fix (the offer is loading or failed, or this account can share nothing).
    /// `other`: the typed address, nil for the account's.
    static func missing(offer: Offer?, fields: [Field], phone: String, other: String?) -> String? {
        guard let offer, offer.member,
              offer.fields.contains(.phone) || offer.hasOwnEmail || offer.customEmail else { return nil }
        if fields.isEmpty { return "Wähle aus, was du senden willst." }
        if fields.contains(.email), offer.customEmail, let other, !isEmailAddress(cleanEmailAddress(other)) {
            return cleanEmailAddress(other).isEmpty ? "Gib die andere E-Mail-Adresse ein." : "Die E-Mail-Adresse sieht nicht richtig aus."
        }
        guard fields.contains(.phone), !isPhoneNumber(phone) else { return nil }
        return cleanPhoneNumber(phone).isEmpty ? "Gib deine Telefonnummer ein." : "Die Telefonnummer sieht nicht richtig aus."
    }

    /// `other` goes along only where the server takes one, and never when it is the account's own.
    static func request(to userID: String, fields: [Field], phone: String, note: String, other: String?, offer: Offer?) -> Request {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var email = fields.contains(.email) && offer?.customEmail == true ? other.map(cleanEmailAddress) : nil
        if email?.lowercased() == offer?.email?.lowercased() { email = nil }
        return Request(to: userID, fields: fields, email: email,
                       phone: fields.contains(.phone) ? cleanPhoneNumber(phone) : nil,
                       note: note.isEmpty ? nil : String(note.prefix(500)), dryRun: nil)
    }

    /// The last question before it goes out: exactly the address and number of the request.
    static func confirmation(_ request: Request, offer: Offer?, name: String) -> String {
        var lines: [String] = []
        if request.fields.contains(.email), let email = request.email ?? offer?.email { lines.append("E-Mail: \(email)") }
        if let phone = request.phone { lines.append("Telefon: \(phone)") }
        var parts = [lines.joined(separator: "\n")]
        if request.email != nil {
            parts.append("In der E-Mail steht, dass du diese Adresse selbst eingetippt hast und sie nicht die deines iPhoneBlog-Kontos ist.")
        }
        parts.append("\(name) kann sie danach behalten und weitergeben.")
        return parts.joined(separator: "\n\n")
    }

    func offer() async throws -> Offer {
        #if DEBUG
        if Self.stubbed { return Offer(member: true, fields: [.email, .phone], email: "tester@example.org", customEmail: true) }
        #endif
        let (data, status) = try await call("GET")
        guard status == 200 else { throw Failure.from(status: status, body: data) }
        return try JSONDecoder().decode(Offer.self, from: data)
    }

    /// Turns receiving shares off or on again; returns what the server stored.
    func setReceive(_ receive: Bool) async throws -> Bool {
        #if DEBUG
        if Self.stubbed { return receive }
        #endif
        let (data, status) = try await call("PUT", body: try JSONEncoder().encode(["receive": receive]))
        guard status == 200 else { throw Failure.from(status: status, body: data) }
        struct Stored: Decodable { let receive: Bool? }
        return (try? JSONDecoder().decode(Stored.self, from: data))?.receive ?? receive
    }

    func send(_ request: Request) async throws {
        #if DEBUG
        if Self.stubbed {
            try await Task.sleep(for: .milliseconds(300))
            return
        }
        #endif
        let (data, status) = try await call("POST", body: try JSONEncoder().encode(request))
        guard status == 200 else { throw Failure.from(status: status, body: data) }
    }

    /// `<homeserver>/_iphoneblog/v1/contact-share`; UI tests point it at the fixture server
    /// (IPHONEBLOG_CONTACT_SHARE_URL, debug builds).
    private func call(_ method: String, body: Data? = nil) async throws -> (Data, Int) {
        #if DEBUG
        if let base = TestSwitches.value("IPHONEBLOG_CONTACT_SHARE_URL"), let url = URL(string: base) {
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("Bearer \(try session.client.session().accessToken)", forHTTPHeaderField: "Authorization")
            if let body {
                request.httpBody = body
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        #endif
        return try await session.call(method, Self.path, body: body)
    }

    #if DEBUG
    /// UI tests against the local test server, which has no such endpoint
    /// (IPHONEBLOG_CONTACT_SHARE_STUB=1).
    private static var stubbed: Bool { TestSwitches.isOn("IPHONEBLOG_CONTACT_SHARE_STUB") }
    #endif
}
