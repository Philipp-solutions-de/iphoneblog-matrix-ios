import Foundation
import SwiftUI

/// A message's text as the rows draw it: Matrix HTML through an allow-list, or the plain body,
/// with links, mentions as pills and the formatting kept. The rules follow chat-web
/// (`src/render.ts`): the spec's HTML subset, no attribute but a safe link, no URL scheme but
/// https, http and mailto, mentions from matrix.to links, bare URLs, www. addresses and mail
/// addresses as links, never inside code. Built once per message, off the main thread.
enum OwnRichText {
    /// A mention's link: `ownchat-user:@name:server`. The row opens the profile for it.
    static let userScheme = "ownchat-user"

    // MARK: Plain bodies

    /// A plain body: the old reply fallback gone, a blank line one paragraph break, links made.
    nonisolated static func plain(_ body: String) -> AttributedString {
        let text = stripReplyFallback(body)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: #"\n[ \t]*\n\s*"#, with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return linked(text, attributes: AttributeContainer())
    }

    /// Drops the "> <@user> quoted" lines old clients put in front of a reply.
    nonisolated static func stripReplyFallback(_ body: String) -> String {
        let lines = body.components(separatedBy: "\n")
        guard lines.first?.hasPrefix("> ") == true else { return body }
        var index = 0
        while index < lines.count, lines[index].hasPrefix(">") { index += 1 }
        if index < lines.count, lines[index].isEmpty { index += 1 }
        return lines[index...].joined(separator: "\n")
    }

    // MARK: Links

    private nonisolated static let linkPattern: NSRegularExpression = {
        let end = #"[^\s<>"'.,;:!?\]}]"#
        let pattern = #"(https?://[^\s<>"']*"# + end + #")|(www\.[a-z0-9-]+(?:\.[a-z0-9-]+)+(?:/[^\s<>"']*"# + end + #")?/?)|([a-z0-9._%+-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,})"#
        // The pattern is a constant; it compiles.
        return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// The links in a text: where each sits and where it goes.
    nonisolated static func links(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        let ns = text as NSString
        var out: [(Range<String.Index>, URL)] = []
        for match in linkPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var matched = ns.substring(with: match.range)
            let isWeb = match.range(at: 1).location != NSNotFound || match.range(at: 2).location != NSNotFound
            // A closing parenthesis belongs to the URL only when the URL opened one.
            if isWeb {
                while matched.hasSuffix(")"), matched.filter({ $0 == "(" }).count < matched.filter({ $0 == ")" }).count {
                    matched.removeLast()
                }
            }
            let href: String
            if match.range(at: 1).location != NSNotFound { href = matched }
            else if match.range(at: 2).location != NSNotFound { href = "https://" + matched }
            else { href = "mailto:" + matched }
            guard let url = URL(string: href),
                  let range = Range(NSRange(location: match.range.location, length: (matched as NSString).length), in: text) else { continue }
            out.append((range, url))
        }
        return out
    }

    /// A link target an `<a>` may keep: https, http or mailto, nothing else, no masked address.
    nonisolated static func safeURL(_ href: String) -> URL? {
        let h = href.trimmingCharacters(in: .whitespaces)
        let lower = h.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            guard !h.contains(where: \.isWhitespace) else { return nil }
            return URL(string: h)
        }
        if lower.hasPrefix("mailto:"), h.contains("@"), !h.contains("***@***.") {
            return URL(string: h)
        }
        return nil
    }

    /// The person a matrix.to link names (`@name:server`), encoded or not.
    nonisolated static func userID(fromMatrixTo href: String) -> String? {
        let prefix = "https://matrix.to/#/"
        guard href.lowercased().hasPrefix(prefix) else { return nil }
        let rest = String(href.dropFirst(prefix.count))
        let raw = String(rest.prefix { $0 != "/" && $0 != "?" })
        guard let id = raw.removingPercentEncoding, id.hasPrefix("@"), id.contains(":") else { return nil }
        return id
    }

    /// Text with its links made, every piece with `attributes`.
    nonisolated static func linked(_ text: String, attributes: AttributeContainer) -> AttributedString {
        var out = AttributedString()
        var last = text.startIndex
        for (range, url) in links(in: text) where range.lowerBound >= last {
            out += AttributedString(String(text[last..<range.lowerBound]), attributes: attributes)
            var link = AttributedString(String(text[range]), attributes: attributes)
            link.link = url
            out += link
            last = range.upperBound
        }
        out += AttributedString(String(text[last...]), attributes: attributes)
        return out
    }

    // MARK: HTML

    /// Matrix HTML (`formatted_body`) as text: allowed tags keep their look, the rest keeps only
    /// its text, and what could run or hide something goes with its text.
    nonisolated static func html(_ html: String, me: String) -> AttributedString {
        var builder = HTMLBuilder(me: me)
        builder.run(OwnHTMLTokenizer.tokens(html))
        return builder.result
    }
}

// MARK: - Tokens

/// The pieces of an HTML text: start tags with their attributes, end tags and text, entities
/// decoded. Enough for the spec's subset; not a browser.
enum OwnHTMLToken: Equatable {
    case start(String, [String: String], selfClosing: Bool)
    case end(String)
    case text(String)
}

enum OwnHTMLTokenizer {
    nonisolated static func tokens(_ html: String) -> [OwnHTMLToken] {
        var out: [OwnHTMLToken] = []
        let chars = Array(html)
        var i = 0
        var text = ""
        func flush() {
            if !text.isEmpty { out.append(.text(decode(text))); text = "" }
        }
        while i < chars.count {
            let c = chars[i]
            guard c == "<", i + 1 < chars.count else { text.append(c); i += 1; continue }
            // A comment: gone.
            if chars[i + 1] == "!" {
                flush()
                if let end = find("-->", in: chars, from: i + 2) { i = end + 3 } else if let end = chars[i...].firstIndex(of: ">") { i = end + 1 } else { i = chars.count }
                continue
            }
            let isEnd = chars[i + 1] == "/"
            let nameStart = isEnd ? i + 2 : i + 1
            guard nameStart < chars.count, chars[nameStart].isLetter, let close = tagEnd(chars, from: nameStart) else {
                text.append(c); i += 1; continue
            }
            flush()
            let inside = String(chars[nameStart..<close])
            let (name, attributes, selfClosing) = parseTag(inside)
            out.append(isEnd ? .end(name) : .start(name, attributes, selfClosing: selfClosing))
            i = close + 1
        }
        flush()
        return out
    }

    private nonisolated static func find(_ needle: String, in chars: [Character], from start: Int) -> Int? {
        let n = Array(needle)
        guard chars.count >= n.count else { return nil }
        var i = start
        while i <= chars.count - n.count {
            if Array(chars[i..<i + n.count]) == n { return i }
            i += 1
        }
        return nil
    }

    /// The `>` closing a tag, outside quoted attribute values.
    private nonisolated static func tagEnd(_ chars: [Character], from start: Int) -> Int? {
        var quote: Character?
        var i = start
        while i < chars.count {
            let c = chars[i]
            if let q = quote { if c == q { quote = nil } }
            else if c == "\"" || c == "'" { quote = c }
            else if c == ">" { return i }
            i += 1
        }
        return nil
    }

    private nonisolated static func parseTag(_ inside: String) -> (String, [String: String], Bool) {
        var body = inside.trimmingCharacters(in: .whitespacesAndNewlines)
        let selfClosing = body.hasSuffix("/")
        if selfClosing { body.removeLast() }
        let chars = Array(body)
        var i = 0
        var name = ""
        while i < chars.count, !chars[i].isWhitespace { name.append(chars[i]); i += 1 }
        var attributes: [String: String] = [:]
        while i < chars.count {
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            var key = ""
            while i < chars.count, !chars[i].isWhitespace, chars[i] != "=" { key.append(chars[i]); i += 1 }
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            var value = ""
            if i < chars.count, chars[i] == "=" {
                i += 1
                while i < chars.count, chars[i].isWhitespace { i += 1 }
                if i < chars.count, chars[i] == "\"" || chars[i] == "'" {
                    let q = chars[i]; i += 1
                    while i < chars.count, chars[i] != q { value.append(chars[i]); i += 1 }
                    i += 1
                } else {
                    while i < chars.count, !chars[i].isWhitespace { value.append(chars[i]); i += 1 }
                }
            }
            if !key.isEmpty { attributes[key.lowercased()] = decode(value) }
        }
        return (name.lowercased(), attributes, selfClosing)
    }

    private nonisolated static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "ndash": "–", "mdash": "—", "hellip": "…", "laquo": "«", "raquo": "»",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß",
    ]

    /// `&amp;`, `&#39;`, `&#x1F600;` and the common names; anything else stays as typed.
    nonisolated static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var i = text.startIndex
        while i < text.endIndex {
            if text[i] == "&", let semi = text[i...].prefix(12).firstIndex(of: ";") {
                let entity = String(text[text.index(after: i)..<semi])
                var replacement: String?
                if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                    replacement = UInt32(entity.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else if entity.hasPrefix("#") {
                    replacement = UInt32(entity.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else {
                    replacement = named[entity]
                }
                if let replacement {
                    out += replacement
                    i = text.index(after: semi)
                    continue
                }
            }
            out.append(text[i])
            i = text.index(after: i)
        }
        return out
    }
}

// MARK: - Building

private struct HTMLBuilder {
    let me: String
    var result = AttributedString()

    private static let allowed: Set<String> = [
        "a", "b", "strong", "i", "em", "u", "s", "strike", "del", "code", "pre", "blockquote", "p", "br", "div",
        "ul", "ol", "li", "h1", "h2", "h3", "h4", "h5", "h6", "span", "sup", "sub", "hr",
        "table", "thead", "tbody", "tr", "th", "td", "caption", "details", "summary",
    ]
    /// Gone with their text.
    private static let dropped: Set<String> = [
        "script", "style", "iframe", "object", "embed", "template", "noscript", "svg", "math", "head", "title",
        "link", "meta", "form", "input", "button", "textarea", "select", "frame", "frameset", "mx-reply",
    ]
    private static let blocks: Set<String> = [
        "p", "div", "blockquote", "pre", "ul", "ol", "li", "h1", "h2", "h3", "h4", "h5", "h6", "table", "tr",
        "details", "summary", "caption",
    ]
    private static let void: Set<String> = ["br", "hr", "img"]

    private struct Open {
        let tag: String
        var link: URL?
        /// For an `<ol>`: the next item's number.
        var counter: Int
    }

    private var stack: [Open] = []
    private var skipDepth = 0
    private var skipTag: String?
    /// Inside a mention pill: its children are already written as "@Name".
    private var pillDepth = 0

    init(me: String) { self.me = me }

    mutating func run(_ tokens: [OwnHTMLToken]) {
        for token in tokens {
            switch token {
            case .start(let tag, let attributes, let selfClosing): start(tag, attributes, selfClosing: selfClosing)
            case .end(let tag): end(tag)
            case .text(let text): write(text)
            }
        }
        trimEnd()
    }

    private mutating func start(_ tag: String, _ attributes: [String: String], selfClosing: Bool) {
        if let skipTag {
            if tag == skipTag, !selfClosing { skipDepth += 1 }
            return
        }
        if pillDepth > 0 { if !Self.void.contains(tag), !selfClosing { pillDepth += 1 }; return }
        if Self.dropped.contains(tag) {
            if !selfClosing, !Self.void.contains(tag) { skipTag = tag; skipDepth = 1 }
            return
        }
        switch tag {
        case "br": newline(); return
        case "hr": blockBreak(); append("———"); blockBreak(); return
        case "img":
            if let alt = attributes["alt"], !alt.isEmpty { write(alt) }
            return
        default: break
        }
        if tag == "a", let user = OwnRichText.userID(fromMatrixTo: attributes["href"] ?? "") {
            if selfClosing { pill(user, name: nil) } else { pillUser = user; pillName = ""; pillDepth = 1 }
            return
        }
        guard Self.allowed.contains(tag) else { return } // its text stays, the tag goes
        if Self.blocks.contains(tag) { blockBreak() }
        var open = Open(tag: tag, link: nil, counter: Int(attributes["start"] ?? "") ?? 1)
        if tag == "a" { open.link = OwnRichText.safeURL(attributes["href"] ?? "") }
        if tag == "li" {
            let depth = stack.filter { $0.tag == "ul" || $0.tag == "ol" }.count
            let indent = String(repeating: "   ", count: max(0, depth - 1))
            if let listIndex = stack.lastIndex(where: { $0.tag == "ul" || $0.tag == "ol" }), stack[listIndex].tag == "ol" {
                append(indent + "\(stack[listIndex].counter). ")
                stack[listIndex].counter += 1
            } else {
                append(indent + "• ")
            }
        }
        if tag == "td" || tag == "th", stack.last?.tag == "tr", hasCellBefore { append(" | ") }
        if !selfClosing { stack.append(open) }
        if tag == "td" || tag == "th" { hasCellBefore = true }
        if tag == "tr" { hasCellBefore = false }
    }

    private var hasCellBefore = false

    private mutating func end(_ tag: String) {
        if let skipTag {
            if tag == skipTag { skipDepth -= 1; if skipDepth == 0 { self.skipTag = nil } }
            return
        }
        if pillDepth > 0 {
            pillDepth -= 1
            if pillDepth == 0, let user = pillUser {
                pill(user, name: pillName)
                pillUser = nil
            }
            return
        }
        guard let index = stack.lastIndex(where: { $0.tag == tag }) else { return }
        stack.removeSubrange(index...)
        if Self.blocks.contains(tag) { blockBreak() }
    }

    private mutating func write(_ raw: String) {
        guard skipTag == nil else { return }
        if pillDepth > 0 { pillName += raw; return }
        let inPre = stack.contains { $0.tag == "pre" }
        var text = raw
        if !inPre {
            // HTML's whitespace only: a no-break space stays.
            text = text.replacingOccurrences(of: #"[ \t\n\r\f]+"#, with: " ", options: .regularExpression)
            if atLineStart { text = String(text.drop { $0 == " " }) }
        }
        guard !text.isEmpty else { return }
        let attributes = currentAttributes()
        let noLinks = stack.contains { $0.tag == "a" || $0.tag == "code" || $0.tag == "pre" }
        if let link = stack.last(where: { $0.tag == "a" })?.link {
            var piece = AttributedString(text, attributes: attributes)
            piece.link = link
            appendQuoted(piece)
        } else if noLinks {
            appendQuoted(AttributedString(text, attributes: attributes))
        } else {
            appendQuoted(OwnRichText.linked(text, attributes: attributes))
        }
    }

    private func currentAttributes() -> AttributeContainer {
        var container = AttributeContainer()
        var intent: InlinePresentationIntent = []
        for open in stack {
            switch open.tag {
            case "b", "strong", "th", "h1", "h2", "h3", "h4", "h5", "h6", "summary": intent.insert(.stronglyEmphasized)
            case "i", "em": intent.insert(.emphasized)
            case "s", "strike", "del": intent.insert(.strikethrough)
            case "code", "pre": intent.insert(.code)
            case "u": container.underlineStyle = .single
            case "blockquote": container.foregroundColor = Theme.ink2
            default: break
            }
        }
        if !intent.isEmpty { container.inlinePresentationIntent = intent }
        return container
    }

    /// A mention: "@Name" from the link's own text (the display name), else the ID's local part.
    private mutating func pill(_ userID: String, name: String?) {
        let local = String(userID.dropFirst().prefix { $0 != ":" })
        var shown = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if shown.hasPrefix("@") { shown.removeFirst() }
        var piece = AttributedString("@" + (shown.isEmpty ? local : shown))
        piece.link = URL(string: "\(OwnRichText.userScheme):\(userID)")
        piece.inlinePresentationIntent = .stronglyEmphasized
        piece.foregroundColor = userID == me ? Theme.coralText : Theme.teal
        piece.backgroundColor = userID == me ? Theme.coral.opacity(0.14) : Theme.tealSoft
        appendQuoted(piece)
    }

    private var pillUser: String?
    private var pillName = ""

    // MARK: Output

    private var atLineStart: Bool {
        result.characters.isEmpty || result.characters.last == "\n"
    }

    private var quoteDepth: Int { stack.filter { $0.tag == "blockquote" }.count }

    /// Text inside a quote starts each line with a bar.
    private mutating func appendQuoted(_ piece: AttributedString) {
        guard quoteDepth > 0 else { result += piece; return }
        var bar = AttributedString(String(repeating: "▎ ", count: quoteDepth))
        bar.foregroundColor = Theme.ink3
        let lines = piece.characters.split(separator: "\n", omittingEmptySubsequences: false)
        var start = piece.startIndex
        for (n, line) in lines.enumerated() {
            if atLineStart, !line.isEmpty { result += bar }
            let end = piece.characters.index(start, offsetBy: line.count)
            result += piece[start..<end]
            if n < lines.count - 1 {
                result += AttributedString("\n")
                start = piece.characters.index(after: end)
            }
        }
    }

    private mutating func append(_ text: String) {
        result += AttributedString(text)
    }

    private mutating func newline() {
        result += AttributedString("\n")
    }

    /// A new line unless the text already ends on one (and never at the very start).
    private mutating func blockBreak() {
        if !atLineStart { newline() }
    }

    private mutating func trimEnd() {
        while let last = result.characters.last, last == "\n" || last == " " {
            result.characters.removeLast()
        }
    }
}
