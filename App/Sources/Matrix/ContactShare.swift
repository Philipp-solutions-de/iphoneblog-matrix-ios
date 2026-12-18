import Foundation

/// "Kontaktdaten an <Name> senden" (Thorsten, 2026-11-17): one #one member sends another their email
/// address and/or a phone number. The chat server holds the address (the blog account's, never
/// sent by the app) and mails the recipient; nothing appears in the chat. Contract: infra
/// docs/matrix.md, "Sharing contact details". A member can turn off receiving shares
/// ("Kontaktdaten von anderen empfangen", infra#136, #217): `receive` in the GET, PUT to change it.
@MainActor
struct ContactShare {
    enum Field: String, Codable { case email, phone }

    /// What this account may share: `fields` lists what the server offers, `email` the address
    /// it would send. A phone number is typed each time and stored nowhere. `receive`: whether
    /// others may send to this account; a server without it counts as on, as the web chat does.
    struct Offer: Decodable, Equatable {
        let member: Bool
        let fields: [Field]
        let email: String?
        let receive: Bool

        init(member: Bool, fields: [Field], email: String?, receive: Bool = true) {
            self.member = member
            self.fields = fields
            self.email = email
            self.receive = receive
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            member = try c.decode(Bool.self, forKey: .member)
            fields = try c.decode([Field].self, forKey: .fields)
            email = try c.decodeIfPresent(String.self, forKey: .email)
            receive = try c.decodeIfPresent(Bool.self, forKey: .receive) ?? true
        }

        private enum CodingKeys: String, CodingKey { case member, fields, email, receive }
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
            case .invalid: "Das lässt sich so nicht senden. Prüf die Telefonnummer."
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
        let phone: String?
        let note: String?
        let dryRun: Bool?

        enum CodingKeys: String, CodingKey { case to, fields, phone, note, dryRun = "dry_run" }
    }

    let session: ChatSession
    static let path = "/_iphoneblog/v1/contact-share"

    /// Only another person, never the room bot (@iphoneblog).
    static func canShare(with userID: String, me: String) -> Bool {
        userID != me && MentionsModel.localpart(userID) != "iphoneblog"
    }

    /// 6 to 17 digits, written with + ( ) / . - and spaces, as the server accepts it.
    static func isPhoneNumber(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let digits = trimmed.filter(\.isNumber).count
        return (6...17).contains(digits) && trimmed.allSatisfy { $0.isNumber || "+()/.- ".contains($0) }
    }

    static func request(to userID: String, fields: [Field], phone: String, note: String) -> Request {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return Request(to: userID, fields: fields,
                       phone: fields.contains(.phone) ? phone.trimmingCharacters(in: .whitespaces) : nil,
                       note: note.isEmpty ? nil : String(note.prefix(500)), dryRun: nil)
    }

    func offer() async throws -> Offer {
        #if DEBUG
        if Self.stubbed { return Offer(member: true, fields: [.email, .phone], email: "tester@example.org") }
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
        if let base = ProcessInfo.processInfo.environment["IPHONEBLOG_CONTACT_SHARE_URL"], let url = URL(string: base) {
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
    private static var stubbed: Bool { ProcessInfo.processInfo.environment["IPHONEBLOG_CONTACT_SHARE_STUB"] == "1" }
    #endif
}
