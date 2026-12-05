// What the composer sends, worked out without the SDK so it can be tested: the text with its
// mention pills becomes a plain body, an HTML body and the mentioned user IDs, and the reply or
// edit says where it goes. `sdkContent()` turns it into the SDK's content at the last step.
//
// The rules follow "one" and chat-web: a mention goes out as the plain display name in
// `body`, as a matrix.to link in `formatted_body`, and in `m.mentions.user_ids`. Text without
// mentions goes the SDK's markdown way, as the composer in "one" sends it.

import Foundation
import MatrixRustSDK

/// One mention pill in the composer's text.
struct ComposerMention: Equatable {
    /// Where the pill sits in the text, in UTF-16 units (as UITextView counts).
    var range: NSRange
    var userID: String
    /// The display name the pill shows (without "@").
    var name: String
}

/// Where a message goes: a new message, a reply, or an edit of one of ours.
enum ComposerAction: Equatable {
    case send
    case reply(eventID: String)
    case edit(EventOrTransactionId)
}

/// A message ready to go out.
struct ComposerMessage: Equatable {
    /// The plain text as typed, with each pill as its display name.
    var body: String
    /// The HTML body; nil when the SDK renders the markdown itself (no mentions).
    var html: String?
    /// The text as markdown for the SDK, when `html` is nil.
    var markdown: String
    var mentionedUserIDs: [String]
    var action: ComposerAction

    /// The composer's text and pills; nil when there is nothing to send.
    init?(text: String, mentions: [ComposerMention], action: ComposerAction = .send) {
        let ns = text as NSString
        let valid = mentions
            .filter { $0.range.location != NSNotFound && NSMaxRange($0.range) <= ns.length }
            .sorted { $0.range.location < $1.range.location }
        // Each pill becomes a placeholder the markdown leaves alone, then a name or a link.
        var marked = ""
        var plain = ""
        var cursor = 0
        for (index, mention) in valid.enumerated() where mention.range.location >= cursor {
            let before = ns.substring(with: NSRange(location: cursor, length: mention.range.location - cursor))
            marked += before + Self.placeholder(index)
            plain += before + mention.name
            cursor = NSMaxRange(mention.range)
        }
        let rest = ns.substring(from: cursor)
        marked += rest
        plain += rest

        let trimmedPlain = plain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPlain.isEmpty else { return nil }
        body = trimmedPlain
        markdown = trimmedPlain
        self.action = action
        var ids: [String] = []
        for mention in valid where !ids.contains(mention.userID) { ids.append(mention.userID) }
        mentionedUserIDs = ids
        if valid.isEmpty {
            html = nil
        } else {
            var rendered = ComposerMarkdown.html(marked.trimmingCharacters(in: .whitespacesAndNewlines))
            for (index, mention) in valid.enumerated() {
                rendered = rendered.replacingOccurrences(of: Self.placeholder(index), with: Self.link(mention))
            }
            html = rendered
        }
    }

    /// The pill as HTML: `<a href="https://matrix.to/#/@user:server">Name</a>`.
    static func link(_ mention: ComposerMention) -> String {
        "<a href=\"https://matrix.to/#/\(mention.userID)\">\(ComposerMarkdown.escape(mention.name))</a>"
    }

    /// A marker from the private use area that no markdown rule touches.
    private static func placeholder(_ index: Int) -> String { "\u{E000}\(index)\u{E001}" }

    /// The SDK's content for this message.
    func sdkContent() -> RoomMessageEventContentWithoutRelation {
        let content = html.map { messageEventContentFromHtml(body: body, htmlBody: $0) }
            ?? messageEventContentFromMarkdown(md: markdown)
        return content.withMentions(mentions: Mentions(userIds: mentionedUserIDs, room: false))
    }
}

/// A small markdown-to-HTML renderer for messages with mentions: paragraphs, line breaks, lists,
/// quotes, code blocks, bold, italic, strikethrough, inline code and links. Typed HTML stays text.
enum ComposerMarkdown {
    static func html(_ markdown: String) -> String {
        var out: [String] = []
        var paragraph: [String] = []
        var list: (tag: String, items: [String])?
        var quote: [String] = []
        var code: [String]?

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            out.append("<p>" + paragraph.map(inline).joined(separator: "<br>") + "</p>")
            paragraph = []
        }
        func flushList() {
            guard let current = list else { return }
            out.append("<\(current.tag)>" + current.items.map { "<li>\(inline($0))</li>" }.joined() + "</\(current.tag)>")
            list = nil
        }
        func flushQuote() {
            guard !quote.isEmpty else { return }
            out.append("<blockquote>" + html(quote.joined(separator: "\n")) + "</blockquote>")
            quote = []
        }
        func flushAll() { flushParagraph(); flushList(); flushQuote() }

        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if var lines = code {
                if trimmed.hasPrefix("```") {
                    out.append("<pre><code>" + escape(lines.joined(separator: "\n")) + "</code></pre>")
                    code = nil
                } else {
                    lines.append(line)
                    code = lines
                }
                continue
            }
            if trimmed.hasPrefix("```") { flushAll(); code = []; continue }
            if trimmed.isEmpty { flushAll(); continue }
            if trimmed.hasPrefix(">") {
                flushParagraph(); flushList()
                quote.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }
            flushQuote()
            if let item = listItem(trimmed) {
                flushParagraph()
                if list?.tag != item.tag { flushList(); list = (item.tag, []) }
                list?.items.append(item.text)
                continue
            }
            flushList()
            paragraph.append(trimmed)
        }
        if let lines = code { out.append("<pre><code>" + escape(lines.joined(separator: "\n")) + "</code></pre>") }
        flushAll()
        // One plain paragraph needs no <p> around it.
        if out.count == 1, out[0].hasPrefix("<p>"), out[0].hasSuffix("</p>") {
            return String(out[0].dropFirst(3).dropLast(4))
        }
        return out.joined()
    }

    private static func listItem(_ line: String) -> (tag: String, text: String)? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return ("ul", String(line.dropFirst(marker.count)))
        }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty, line.dropFirst(digits.count).hasPrefix(". ") {
            return ("ol", String(line.dropFirst(digits.count + 2)))
        }
        return nil
    }

    /// Inline markdown: Foundation parses it, we write the HTML.
    static func inline(_ text: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false,
                                                              interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: text, options: options) else { return escape(text) }
        var html = ""
        for run in parsed.runs {
            var piece = escape(String(parsed[run.range].characters))
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) { piece = "<code>\(piece)</code>" }
            if intent.contains(.strikethrough) { piece = "<del>\(piece)</del>" }
            if intent.contains(.emphasized) { piece = "<em>\(piece)</em>" }
            if intent.contains(.stronglyEmphasized) { piece = "<strong>\(piece)</strong>" }
            if let url = run.link, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                piece = "<a href=\"\(escape(url.absoluteString))\">\(piece)</a>"
            }
            html += piece
        }
        return html
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// The "@" the reader is typing right before the caret: where it starts and the query after it.
/// Only at the start of the text or after whitespace, and without spaces in the query (as in
/// "one" and chat-web).
struct MentionQuery: Equatable {
    var range: NSRange
    var query: String

    init?(text: String, caret: Int) {
        let ns = text as NSString
        guard caret <= ns.length else { return nil }
        var start = caret
        while start > 0 {
            let char = ns.substring(with: NSRange(location: start - 1, length: 1))
            if char == "@" {
                let atStart = start - 1 == 0
                let afterSpace = !atStart && ns.substring(with: NSRange(location: start - 2, length: 1))
                    .rangeOfCharacter(from: .whitespacesAndNewlines) != nil
                guard atStart || afterSpace else { return nil }
                range = NSRange(location: start - 1, length: caret - start + 1)
                query = ns.substring(with: NSRange(location: start, length: caret - start))
                return
            }
            if char.rangeOfCharacter(from: .whitespacesAndNewlines) != nil { return nil }
            start -= 1
        }
        return nil
    }

    /// The members that fit the query (name or user ID, any case), at most `limit`.
    func filter(_ members: [ComposerMember], limit: Int = 6) -> [ComposerMember] {
        let needle = query.lowercased()
        let hits = needle.isEmpty ? members : members.filter {
            $0.name.lowercased().contains(needle) || $0.userID.lowercased().contains(needle)
        }
        return Array(hits.prefix(limit))
    }
}

/// A room member the mention picker offers.
struct ComposerMember: Equatable, Identifiable {
    var userID: String
    var name: String
    var avatarURL: String?
    var id: String { userID }
}
