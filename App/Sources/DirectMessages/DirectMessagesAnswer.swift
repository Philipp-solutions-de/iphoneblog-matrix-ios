//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Direct messages, "Erst fragen" (hub#234): what there is of them. A member asks with one sentence,
// the other one accepts or declines, and only a yes opens a conversation. A request is an ordinary
// Matrix invitation, a conversation the same room once both are in it.

#if DIRECT_MESSAGES
import Foundation

/// All there is for this account, read from its rooms (DirectMessagesServer).
struct DirectMessagesAnswer: Codable, Equatable {
    struct Limits: Codable, Equatable {
        var text: Int
        var lapseDays: Int
        var againDays: Int

        enum CodingKeys: String, CodingKey { case text, lapseDays = "lapse_days", againDays = "again_days" }
    }

    /// A request to this account: an open invitation, `id` its room. An invitation has no time.
    struct Received: Codable, Equatable, Identifiable {
        let id: String
        let from: String
        let text: String
    }

    /// A request of this account's that waits, `id` its room. That the other one declined is not
    /// said anywhere: it waits until it lapses.
    struct Sent: Codable, Equatable, Identifiable {
        let id: String
        let to: String
        let text: String
        let sentTS: Int
        let lapsesTS: Int
    }

    struct Conversation: Codable, Equatable {
        let roomID: String
        /// The other one, also after they left.
        let with: String
        let openedTS: Int
        /// Whether this account may still write there.
        var writable: Bool
    }

    var limits: Limits
    /// Whether others may send this account requests.
    var receive = true
    var received: [Received] = []
    var sent: [Sent] = []
    var conversations: [Conversation] = []

    /// What is waiting for the other one's answer.
    func waiting(at now: Date) -> [Sent] { sent.filter { Double($0.lapsesTS) > now.timeIntervalSince1970 * 1000 } }
}

/// The requests looked at and declined, by room, in this account's data on the server, so that all
/// its devices agree. A no is only this: the other one is told nothing.
struct DirectMessagesMarks: Codable, Equatable {
    static let type = "de.iphoneblog.dm_seen"

    var seen: Set<String> = []
    var hidden: Set<String> = []

    var isEmpty: Bool { seen.isEmpty && hidden.isEmpty }
    var content: [String: Any] { ["seen": seen.sorted(), "hidden": hidden.sorted()] }

    init(seen: Set<String> = [], hidden: Set<String> = []) {
        self.seen = seen
        self.hidden = hidden
    }

    init(content: [String: Any]?) {
        seen = Set(content?["seen"] as? [String] ?? [])
        hidden = Set(content?["hidden"] as? [String] ?? [])
    }

    func adding(_ other: DirectMessagesMarks) -> DirectMessagesMarks {
        .init(seen: seen.union(other.seen), hidden: hidden.union(other.hidden))
    }

    func only(_ open: Set<String>) -> DirectMessagesMarks { .init(seen: seen.intersection(open), hidden: hidden.intersection(open)) }

    func without(_ other: DirectMessagesMarks) -> DirectMessagesMarks {
        .init(seen: seen.subtracting(other.seen), hidden: hidden.subtracting(other.hidden))
    }
}

/// What the profile of a member offers, by what this device knows.
enum DirectMessageOffer: Equatable {
    case ask
    /// This account asked and waits.
    case waiting(DirectMessagesAnswer.Sent)
    /// They asked this account.
    case answer(DirectMessagesAnswer.Received)
    case conversation(roomID: String)

    /// The same words wherever writing to someone starts.
    var title: String {
        switch self {
        case .ask: "Kontaktanfrage senden…"
        case .waiting: "Anfrage wartet"
        case .answer: "Anfrage beantworten"
        case .conversation: "Direktnachricht senden…"
        }
    }
}

/// Why something did not work.
enum DirectMessagesFailure: Error, Equatable {
    case tooLongOrEmpty, link, takesNone, notPossible, off, waiting, answerTheirs(roomID: String?), conversation(roomID: String?)
    case later(Date?), tooMany, gone, noAnswer

    /// Asking again gets the same no. After the others another try can work.
    var isLasting: Bool {
        switch self {
        case .takesNone, .notPossible, .off, .later: true
        case .tooLongOrEmpty, .link, .waiting, .answerTheirs, .conversation, .tooMany, .gone, .noAnswer: false
        }
    }

    /// What the member reads. Never that someone declined: after a no, a lapse and a withdrawal
    /// the words are the same.
    func message(name: String) -> String {
        switch self {
        case .tooLongOrEmpty: "Schreib einen Satz mit höchstens 140 Zeichen."
        case .link: "In einer Anfrage sind keine Links und keine E-Mail-Adressen möglich."
        case .takesNone: "\(name) empfängt keine Anfragen."
        case .notPossible, .off: "Eine Anfrage an \(name) ist gerade nicht möglich."
        case .waiting: "Deine Anfrage an \(name) wartet schon."
        case .answerTheirs: "\(name) hat dir schon eine Anfrage geschickt. Du findest sie in #one unter „Direkt“."
        case .conversation: "Ihr habt schon ein Gespräch."
        case .later(let date): DirectMessagesTexts.later(name: name, date)
        case .tooMany: "Du hast gerade viele Anfragen offen oder geschickt. Versuch es später noch einmal."
        case .gone: "Diese Anfrage ist nicht mehr offen."
        case .noAnswer: "Das hat nicht geklappt. Prüf deine Verbindung und versuch es noch einmal."
        }
    }
}

/// The one text of a request, by the server's rules: trimmed, composed (NFC), line breaks as spaces,
/// 1 to 140 Unicode code points. The server decides; the app counts the same way.
enum DirectMessageText {
    static func cleaned(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
    }

    static func count(_ text: String) -> Int { cleaned(text).unicodeScalars.count }

    static func fits(_ text: String, limit: Int) -> Bool { (1...max(1, limit)).contains(count(text)) }
}
#endif
