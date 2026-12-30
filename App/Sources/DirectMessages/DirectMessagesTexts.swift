//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The words of direct messages (hub#234, design B "Erst fragen"), in one place.

#if DIRECT_MESSAGES
import Foundation
import IBChatKit

enum DirectMessagesTexts {
    /// Their place in #one.
    static let title = "Direkt"

    private static let german = Locale(identifier: "de_DE")

    static func hint(count: Int, limit: Int, name: String) -> String {
        "\(count) von \(limit) Zeichen. Keine Bilder, keine Links. \(name) sieht diesen Satz und dein Profil."
    }

    static func waiting(name: String, days: Int) -> String {
        "Sobald \(name) annimmt, geht es hier weiter. Nach \(days) Tagen verfällt die Anfrage."
    }

    static func declineOnly(name: String, days: Int) -> String {
        "\(name) kann dich in \(days) Tagen noch einmal fragen."
    }

    /// The same after a no, a lapse and a withdrawal, so it says only when.
    static func later(name: String, _ date: Date?) -> String {
        guard let date else { return "Du kannst \(name) später wieder eine Kontaktanfrage senden." }
        return "Du kannst \(name) ab dem \(date.formatted(.dateTime.day().month(.wide).locale(german))) wieder eine Kontaktanfrage senden."
    }

    static func notice(acceptedBy name: String?, by other: String) -> String {
        let yes = name.map { "\($0) hat deine Anfrage angenommen." } ?? "Du hast die Anfrage von \(other) angenommen."
        return "\(yes) Nur ihr zwei seht das Gespräch. Es liegt unverschlüsselt auf unserem Server."
    }

    /// VoiceOver on a conversation's row (C129).
    static func unread(_ count: Int) -> String { count == 1 ? "1 ungelesene Nachricht" : "\(count) ungelesene Nachrichten" }

    /// VoiceOver on "Direkt" (C129).
    static func spoken(_ mark: ChatNews.Mark) -> String {
        switch mark {
        case .none: "Direkt"
        case .dot: "Direkt, neu"
        case .mentions(let count, _): "Direkt, \(unread(count))"
        }
    }

    /// The row "Anfragen": who asks.
    static func asking(_ names: [String]) -> String {
        names.count == 1 ? "\(names[0]) möchte dir schreiben" : "\(names.count) Mitglieder möchten dir schreiben"
    }

    /// A conversation's last line. The yes is written by the one who accepted.
    static func lastLine(_ line: String?, isMine: Bool) -> String {
        guard let line, !line.isEmpty else { return "" }
        if let yes = PushText.accepted(line) { return isMine ? "Du hast die Anfrage angenommen." : yes }
        return isMine ? "Du: \(line)" : line
    }
}
#endif
