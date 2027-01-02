import Foundation

/// A message as plain text: the one preview helper for pushes, @Mentions, search results and
/// thread summaries (and the coming "Für dich"), whichever client wrote it. formatted_body first,
/// mentions as "@Name". The notification extension shows it; the app's tests check it. A push showed "[Philip Braeunlich](https://matrix.to/#/@…)nicht":
/// markdown, a link and a lost space. Pure Foundation, so the extension can compile it too.
enum PushText {
    /// The channel title with one "#", and "· Thread" for a reply in a thread.
    static func title(room: String, inThread: Bool) -> String {
        let channel = room.hasPrefix("#") ? room : "#\(room)"
        return inThread ? "\(channel) · Thread" : channel
    }

    /// A bot's text without the "@room" it starts with: the blog bot wrote "@room „Title“" to ping
    /// the room, and the push showed it (Thorsten, 2026-11-30: "@room ist Quatsch").
    static func withoutRoomPing(_ text: String) -> String {
        text.replacingOccurrences(of: #"^[@＠]room[:,]?\s+"#, with: "", options: .regularExpression)
    }

    /// `formatted_body` (HTML) when there is one, otherwise `body` (markdown), as plain text.
    static func plain(body: String, formattedBody: String? = nil) -> String {
        let text = formattedBody.map(fromHTML) ?? fromMarkdown(withoutReplyFallback(body))
        return UserIDText.shortening(text)
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The mentions in a message as `plain` writes them ("@Name"), in order, each once. Lets a
    /// preview mark them as the room timeline does (Philip, 2026-11-20: Für dich showed them grey).
    static func mentions(body: String, formattedBody: String? = nil) -> [String] {
        let pattern = formattedBody == nil
            ? #"\[@?([^\]]+)\]\(https://matrix\.to/#/@[^)]*\)"#
            : #"<a[^>]*href="https://matrix\.to/#/@[^"]*"[^>]*>@?([^<]*)</a>"#
        let source = formattedBody ?? body
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var names: [String] = []
        for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let range = Range(match.range(at: 1), in: source) else { continue }
            let name = UserIDText.shortening("@" + decodeEntities(String(source[range])).trimmingCharacters(in: .whitespaces))
            if name.count > 1, !names.contains(name) { names.append(name) }
        }
        return names
    }

    // MARK: HTML

    static func fromHTML(_ html: String) -> String {
        var text = html
        // A mention: <a href="https://matrix.to/#/@user:server">Name</a> → "@Name".
        text = text.replacingOccurrences(of: #"<a[^>]*href="https://matrix\.to/#/@[^"]*"[^>]*>@?([^<]*)</a>"#,
                                         with: "@$1", options: .regularExpression)
        // The reply quote a client puts in front of a reply.
        text = text.replacingOccurrences(of: #"<mx-reply>.*?</mx-reply>"#, with: "",
                                         options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"</(p|li|blockquote|h[1-6]|pre)>"#, with: "\n",
                                         options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"<li[^>]*>"#, with: "• ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return decodeEntities(text)
    }

    private static func decodeEntities(_ text: String) -> String { HTMLEntities.decode(text, nbsp: " ") }

    // MARK: Markdown

    static func fromMarkdown(_ markdown: String) -> String {
        var text = markdown
        // [Name](https://matrix.to/#/@user) → "@Name"; a word glued to the link gets its space back.
        text = text.replacingOccurrences(of: #"\[@?([^\]]+)\]\(https://matrix\.to/#/@[^)]*\)(?=\w)"#,
                                         with: "@$1 ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\[@?([^\]]+)\]\(https://matrix\.to/#/@[^)]*\)"#,
                                         with: "@$1", options: .regularExpression)
        // Any other link: its text; an image: nothing.
        text = text.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)(?=\w)"#, with: "$1 ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        // Emphasis, code and strikethrough marks; headings and quote marks at line starts.
        text = text.replacingOccurrences(of: #"(\*\*|__|~~|`)"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?<![\w*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\w*])"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?<![\w_])_(?=\S)([^_\n]+?)(?<=\S)_(?![\w_])"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^\s{0,3}(#{1,6}|>)\s?"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^\s*[-*+]\s+"#, with: "• ", options: .regularExpression)
        return text
    }

    /// A raw `m.room.message` event's content as a push's text, for the extension's fallback that
    /// reads the event straight from the homeserver: the same words as the SDK path.
    static func body(ofContent content: [String: Any]) -> String {
        let body = content["body"] as? String ?? ""
        let html = (content["format"] as? String) == "org.matrix.custom.html" ? content["formatted_body"] as? String : nil
        switch content["msgtype"] as? String {
        case "m.text", "m.notice": return plain(body: body, formattedBody: html)
        case "m.emote": return emote(body: body, formattedBody: html)
        case "m.image":
            // A caption is a body beside a filename; a bare image's body is its filename.
            if let file = content["filename"] as? String, file != body { return caption(body, formattedBody: html) }
            return "Bild"
        case "m.video": return "Video"
        case "m.audio": return "Audio"
        case "m.file": return content["filename"] as? String ?? body
        case "m.location": return "Standort"
        default: return body.isEmpty ? "Neue Nachricht" : UserIDText.shortening(body)
        }
    }

    #if DIRECT_MESSAGES
    /// The yes to a request (hub#234): its body by the contract, from the one who accepted.
    static let acceptedBody = "hat deine Anfrage angenommen."
    static func accepted(_ body: String) -> String? { body == acceptedBody ? "Hat deine Anfrage angenommen." : nil }
    #else
    static func accepted(_ body: String) -> String? { nil }
    #endif

    /// "* waves", as Element shows it; the yes to a request as a sentence below the name.
    static func emote(body: String, formattedBody: String?) -> String {
        accepted(body) ?? "* " + plain(body: body, formattedBody: formattedBody)
    }

    /// A picture's caption as the push shows it, "Bild" without one: a mention in it is "@Name", as
    /// in a text message, not a link with the full ID (hub#97).
    static func caption(_ caption: String?, formattedBody: String?) -> String {
        let text = plain(body: caption ?? "", formattedBody: formattedBody)
        return text.isEmpty ? "Bild" : text
    }

    /// Who wrote it, for the push's title or subtitle: the display name, without the server part
    /// should it be a full ID, else the part of the ID before the colon.
    static func senderName(_ displayName: String?, userID: String) -> String {
        guard let displayName, !displayName.trimmingCharacters(in: .whitespaces).isEmpty else { return localPart(userID) }
        return UserIDText.name(displayName, userID: userID)
    }

    /// "anna" for "@anna:iphoneblog.de": a sender whose display name is not to be had.
    static func localPart(_ userID: String) -> String {
        UserIDText.localpart(userID)
    }

    /// The thread a raw event's content answers in, if any.
    static func threadRoot(ofContent content: [String: Any]) -> String? {
        guard let relation = content["m.relates_to"] as? [String: Any],
              relation["rel_type"] as? String == "m.thread" else { return nil }
        return relation["event_id"] as? String
    }

    /// Drops the "> <@sender> …" quote a client puts before a reply's own text.
    static func withoutReplyFallback(_ body: String) -> String {
        guard body.hasPrefix("> <") else { return body }
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.drop { $0.hasPrefix(">") }.drop { $0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: "\n")
    }
}
