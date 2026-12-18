//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// What the composer sends when a message mentions someone. Element X passes the composer's
// markdown on as `body`, so a mention left as "Hey [Dominic](https://matrix.to/#/@dominic:…)"
// (Thorsten's message, 2026-11-16). The spec wants plain text in `body` and the link only in
// `formatted_body`: `plainBody` and `html` give both; TimelineProxy (patch) uses them.

import Foundation

nonisolated public enum ComposerText {
    private static let mention = #"\[([^\]]+)\]\((https://matrix\.to/#/[^)\s]+)\)"#

    /// Whether the markdown holds a mention link.
    public static func hasMention(_ markdown: String) -> Bool {
        markdown.range(of: mention, options: .regularExpression) != nil
    }

    /// `body`: the mention as its name ("Dominic", or "@Dominic" when written so); everything
    /// else as typed.
    public static func plainBody(_ markdown: String) -> String {
        markdown.replacingOccurrences(of: mention, with: "$1", options: .regularExpression)
    }

    /// The user IDs the markdown's mention links point at, in order, each once.
    public static func mentionedUserIDs(_ markdown: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\]\(https://matrix\.to/#/(@[^)/?\s]+)\)"#) else { return [] }
        var seen = Set<String>(), result: [String] = []
        for match in regex.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)) {
            guard let range = Range(match.range(at: 1), in: markdown) else { continue }
            let id = String(markdown[range]).removingPercentEncoding ?? String(markdown[range])
            if seen.insert(id).inserted { result.append(id) }
        }
        return result
    }

    /// A picture's caption as the composer's message is sent: plain `body`, `formatted_body` only
    /// when it mentions someone, and the people it mentions (Philip, 2026-11-18: a mention in a
    /// caption reached nobody). Nil for no caption.
    public static func caption(_ markdown: String?) -> (body: String, html: String?, userIDs: [String])? {
        guard let markdown, !markdown.isEmpty else { return nil }
        guard hasMention(markdown) else { return (markdown, nil, []) }
        return (plainBody(markdown), html(markdown), mentionedUserIDs(markdown))
    }

    /// The text an edit starts from: the plain `body` with each mention from `formatted_body`
    /// written back as the markdown link the plain composer turns into a pill. Since `body` holds
    /// a mention only as its name, an edit lost every mention (Alex O., #bugs 2026-12-04).
    /// Mentions are matched in order, each name after the one before; a name that is not in
    /// the body stays out. A body that still holds markdown links (older messages) stays as it is.
    public static func editable(body: String, html: String?) -> String {
        guard let html, !hasMention(body),
              let regex = try? NSRegularExpression(pattern: #"<a\s+href="(https://matrix\.to/#/@[^"]+)"[^>]*>(.*?)</a>"#,
                                                   options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return body }
        let ns = html as NSString
        var result = "", rest = Substring(body)
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let link = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: "&amp;", with: "&")
            let name = unescape(ns.substring(with: match.range(at: 2)).replacingOccurrences(of: #"<[^>]+>"#, with: "",
                                                                                              options: .regularExpression))
            guard !name.isEmpty, let found = rest.range(of: name) else { continue }
            result += String(rest[..<found.lowerBound]) + "[\(name)](\(link))"
            rest = rest[found.upperBound...]
        }
        return result + String(rest)
    }

    private static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// `formatted_body` for the composer's inline markdown: mentions and links as <a>, **bold**,
    /// *italic* or _italic_, `code`, line breaks. Text is escaped first.
    public static func html(_ markdown: String) -> String {
        var text = markdown
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\((https?://[^)\s]+)\)"#, with: "<a href=\"$2\">$1</a>",
                                         options: .regularExpression)
        text = text.replacingOccurrences(of: #"`([^`\n]+)`"#, with: "<code>$1</code>", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\*\*(?=\S)([^*\n]+?)(?<=\S)\*\*"#, with: "<strong>$1</strong>", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?<![\w*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\w*])"#, with: "<em>$1</em>", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?<![\w_])_(?=\S)([^_\n]+?)(?<=\S)_(?![\w_])"#, with: "<em>$1</em>", options: .regularExpression)
        return text.replacingOccurrences(of: "\n", with: "<br>")
    }
}

/// The composer's text with its pills written out as markdown links, as Element X's plain
/// composer sends a message (ComposerToolbarViewModel.plainComposerContent); for a caption.
nonisolated enum ComposerPills {
    static func markdown(_ text: NSAttributedString) -> String {
        let string = NSMutableAttributedString(attributedString: text)
        var again = true
        while again {
            again = false
            string.enumerateAttribute(.link, in: NSRange(location: 0, length: string.length)) { value, range, stop in
                guard let value else { return }
                string.removeAttribute(.link, range: range)
                if let userID = string.attribute(.MatrixUserID, at: range.location, effectiveRange: nil) as? String {
                    let name = string.attribute(.MatrixUserDisplayName, at: range.location, effectiveRange: nil) as? String
                    string.replaceCharacters(in: range, with: "[\(UserIDText.name(name, userID: userID))](\(value))")
                    again = true
                    stop.pointee = true
                }
            }
        }
        return string.string
    }
}
