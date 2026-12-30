//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// A message as one line or two of plain text for ChatKit's own lists, with its mentions as
// names and drawn as the room timeline's pills. phlp, #bugs 2026-11-30 22:15: the Threads list
// showed "@dominic:iphoneblog.de Die Buttons …" and "@Alex O." as plain text, no pills: it
// showed the message's `body`, where a client may write a mention as the bare Matrix ID.

import SwiftUI

public struct ChatPreviewText: Equatable {
    public struct Mention: Equatable {
        /// As the text shows it: "@" and the name.
        public let name: String
        public let userID: String
        /// A mention of the reader: the badge's colours.
        public let isMe: Bool

        public init(name: String, userID: String, isMe: Bool) {
            self.name = name
            self.userID = userID
            self.isMe = isMe
        }
    }

    public var text: String
    public var mentions: [Mention]

    public init(text: String, mentions: [Mention]) {
        self.text = text
        self.mentions = mentions
    }

    /// `formatted_body` first, else `body`. A mention link or a bare Matrix ID becomes "@Name";
    /// `name` gives a person's display name when it is known, else the link's own text or the
    /// ID's local part stands in.
    public static func make(body: String, html: String?, ownUserID: String, name: (String) -> String?) -> ChatPreviewText {
        var mentions: [Mention] = []
        func mention(_ userID: String, label: String?) -> String {
            var shown = name(userID)
            if shown == nil, let label = label?.trimmingCharacters(in: .whitespaces), !label.isEmpty, !isUserID(label) {
                shown = label.hasPrefix("@") ? String(label.dropFirst()) : label
            }
            let text = UserIDText.mention(shown, userID: userID)
            let found = Mention(name: text, userID: userID, isMe: userID == ownUserID)
            if !mentions.contains(found) { mentions.append(found) }
            return text
        }
        var text: String
        if let html {
            text = withoutReply(html: html)
            text = replace(#"<a[^>]*href="https://matrix\.to/#/(@[^"/?]+)[^"]*"[^>]*>(.*?)</a>"#, in: text, options: [.caseInsensitive]) {
                // Back into HTML: the name goes through stripTags and decode below with the rest.
                escape(mention(decode($0[1].removingPercentEncoding ?? $0[1]), label: decode(stripTags($0[2]))))
            }
            text = replace(#"<br\s*/?>|</(p|li|blockquote|h[1-6]|pre)>"#, in: text, options: [.caseInsensitive]) { _ in "\n" }
            text = decode(stripTags(text))
        } else {
            text = withoutReply(body: body)
            text = replace(#"\[([^\]]*)\]\(https://matrix\.to/#/(@[^)/?]+)[^)]*\)"#, in: text) {
                mention($0[2].removingPercentEncoding ?? $0[2], label: $0[1])
            }
        }
        // A bare Matrix ID in the text ("@dominic:iphoneblog.de Die Buttons …").
        text = replace(#"(?<![\w@])@[A-Za-z0-9._=/+\-]+:(?:[A-Za-z0-9.\-]+\.[A-Za-z]{2,}|localhost)(?::\d+)?"#, in: text) {
            mention($0[0], label: nil)
        }
        text = text
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ChatPreviewText(text: text, mentions: mentions.filter { text.contains($0.name) })
    }

    /// The text with its mentions as pills (others': accent on soft accent; yours: the badge),
    /// for `ChatPreviewPill.Renderer`, which draws the capsules.
    func pillText(font: Font) -> Text {
        var string = AttributedString(text)
        var marked: [Range<AttributedString.Index>] = []
        for mention in mentions {
            var from = string.startIndex
            while from < string.endIndex, let range = string[from...].range(of: mention.name) {
                if !marked.contains(where: { $0.overlaps(range) }) {
                    string[range][ChatPreviewPill.Key.self] = mention.isMe
                    marked.append(range)
                }
                from = range.upperBound
            }
        }
        let colors = ChatKitStyle.current.colors
        var result = Text(verbatim: "")
        for run in string.runs {
            let part = String(string[run.range].characters)
            if let isMe = run[ChatPreviewPill.Key.self] {
                // A third of an em before, half an em after: the capsule reaches past the name
                // (the app's MentionPill in "Für dich" does the same).
                let pill = Text(verbatim: part)
                    .font(font.weight(.semibold))
                    .foregroundColor(isMe ? colors.highlight : colors.accent)
                    .customAttribute(ChatPreviewPill.Attribute(isMe: isMe))
                result = Text("\(result)\u{2004}\(pill)\u{2002}")
            } else {
                result = Text("\(result)\(Text(verbatim: part))")
            }
        }
        return result
    }

    /// A reply repeats what it answers in front of its own text, for clients without replies.
    nonisolated static func withoutReply(html: String) -> String {
        html.replacingOccurrences(of: #"(?is)<mx-reply>.*?</mx-reply>"#, with: "", options: .regularExpression)
    }

    nonisolated static func withoutReply(body: String) -> String {
        guard body.hasPrefix("> <") else { return body }
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.drop { $0.hasPrefix(">") }.drop { $0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n")
    }

    static func isUserID(_ text: String) -> Bool {
        text.range(of: #"^@?[A-Za-z0-9._=/+\-]+:[A-Za-z0-9.\-]+(:\d+)?$"#, options: .regularExpression) != nil
    }

    private static func stripTags(_ html: String) -> String {
        html.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    }

    private static func decode(_ text: String) -> String { HTMLEntities.decode(text, nbsp: " ") }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Replaces each match with what `with` makes of its groups (0: the whole match).
    private static func replace(_ pattern: String, in text: String, options: NSRegularExpression.Options = [],
                                with: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return text }
        let source = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(with: NSRange(location: last, length: match.range.location - last))
            let groups = (0..<match.numberOfRanges).map { i -> String in
                let range = match.range(at: i)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            result += with(groups)
            last = match.range.location + match.range.length
        }
        result += source.substring(from: last)
        return result
    }
}

/// The capsule behind a mention in a preview, as the room timeline draws it (Element X's
/// `PillView`): 4 pt before the name, 6 after.
enum ChatPreviewPill {
    enum Key: AttributedStringKey {
        typealias Value = Bool
        static let name = "de.iphoneblog.chatPreviewPill"
    }

    struct Attribute: TextAttribute {
        let isMe: Bool
    }

    struct Renderer: TextRenderer {
        let mine: Color
        let others: Color

        func draw(layout: Text.Layout, in context: inout GraphicsContext) {
            for line in layout {
                for run in line {
                    if let pill = run[Attribute.self] {
                        let glyphs = run.typographicBounds.rect
                        let box = CGRect(x: glyphs.minX - 4, y: glyphs.minY - 1, width: glyphs.width + 10, height: glyphs.height + 2)
                        context.fill(Capsule().path(in: box), with: .color(pill.isMe ? mine : others))
                    }
                    context.draw(run)
                }
            }
        }
    }
}
