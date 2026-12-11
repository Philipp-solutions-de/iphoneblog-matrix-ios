//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Authors imported from Slack. The importer gives each of them a user in the `@slack_` namespace.
// A reply never reaches the real person, so nothing may suggest they can be addressed (hub#51):
// their avatar is black and white with a small Slack badge, wherever an avatar shows, and they
// never appear in the ＠ list or as a mention. The composer says so above the ＠ list, and above
// the send button when the text names one anyway; such a name goes out as plain text, with no
// m.mentions entry (hub#52). This file is the one place that decides who counts;
// ChatKit and the app (MemberAvatar, ProfileSheet) both compile it (project.yml), so all of it
// stays internal: a public copy would clash in the app.

import SwiftUI

nonisolated enum ImportedAuthor {
    /// The localpart prefix the importer gives every imported author.
    static let prefix = "@slack_"

    /// Whether a user ID belongs to an author imported from Slack.
    static func isImported(_ userID: String) -> Bool {
        userID.hasPrefix(prefix)
    }

    /// The hint at the composer: above the ＠ list in a room with imported authors, and above the
    /// send button when the text names one anyway (hub#52; the web chat shows the same words).
    static let mentionHint = "Importierte Slack-Autoren kann man nicht erwähnen – sie bekommen keine Nachricht."

    /// An imported author's ID typed by hand, or inside a pasted link (`@` or `%40`), not part
    /// of a longer word such as an email address.
    private static let typedMention = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_.])(?:@|%40)slack_"#,
                                                               options: [.caseInsensitive])
    /// A markdown link to an imported author: `[Name](https://matrix.to/#/@slack_…)`.
    private static let markdownLink = try! NSRegularExpression(
        pattern: #"\[([^\]]*)\]\(\s*<?https?://matrix\.to/#/(?:@|%40)slack_[^)\s>]*>?\s*\)"#, options: [.caseInsensitive])
    /// An HTML link to an imported author.
    private static let htmlLink = try! NSRegularExpression(
        pattern: #"<a\s[^>]*href\s*=\s*["']https?://matrix\.to/#/(?:@|%40)slack_[^"']*["'][^>]*>(.*?)</a>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])
    /// A bare link to an imported author; group 1 is the user ID, maybe percent-encoded.
    private static let bareLink = try! NSRegularExpression(
        pattern: #"<?https?://matrix\.to/#/((?:@|%40)slack_[^\s?)>/]*)[^\s)>]*>?"#, options: [.caseInsensitive])

    /// Whether the text names an imported author, typed or as a link.
    static func isMentioned(in text: String) -> Bool {
        typedMention.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The message text with every link to an imported author turned into plain text: a named
    /// link keeps its name, a bare link becomes the user ID. A name typed by hand stays as it is,
    /// since only a link or a pill could make it a mention.
    static func plainMentions(markdown: String) -> String {
        let named = replace(markdownLink, in: markdown) { match, text in substring(match.range(at: 1), in: text) }
        return replace(bareLink, in: named) { match, text in
            let id = substring(match.range(at: 1), in: text)
            return id.removingPercentEncoding ?? id
        }
    }

    /// The HTML of a formatted message with every link to an imported author turned into its name.
    static func plainMentions(html: String) -> String {
        replace(htmlLink, in: html) { match, text in substring(match.range(at: 1), in: text) }
    }

    /// The mentioned users, imported authors left out: a mention of one never notifies.
    static func notified(_ userIDs: Set<String>) -> Set<String> {
        userIDs.filter { !isImported($0) }
    }

    private static func substring(_ range: NSRange, in text: String) -> String {
        Range(range, in: text).map { String(text[$0]) } ?? ""
    }

    /// Replaces every match, last first, so the ranges of the earlier ones stay valid.
    private static func replace(_ regex: NSRegularExpression, in text: String,
                                with replacement: (NSTextCheckingResult, String) -> String) -> String {
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            result.replaceSubrange(range, with: replacement(match, text))
        }
        return result
    }
}

/// The Slack logo on a white disc, for the bottom-right corner of an imported author's avatar.
struct ChatSlackBadge: View {
    let size: CGFloat

    init(size: CGFloat) {
        self.size = size
    }

    var body: some View {
        Circle()
            .fill(.white)
            .overlay { SlackLogo().padding(size * 0.16) }
            .overlay { Circle().stroke(.black.opacity(0.12), lineWidth: 0.5) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The four-colour Slack mark, drawn from its pills and dots on a 124.5-point grid.
private struct SlackLogo: View {
    private static let grid: CGFloat = 124.5
    private static let red = Color(red: 0.878, green: 0.118, blue: 0.353)
    private static let cyan = Color(red: 0.212, green: 0.773, blue: 0.941)
    private static let green = Color(red: 0.180, green: 0.714, blue: 0.490)
    private static let yellow = Color(red: 0.925, green: 0.698, blue: 0.180)

    var body: some View {
        Canvas { context, size in
            let unit = min(size.width, size.height) / Self.grid
            func pill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
                let rect = CGRect(x: x * unit, y: y * unit, width: w * unit, height: h * unit)
                context.fill(Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2), with: .color(color))
            }
            pill(0, 65.5, 26.2, 26.2, Self.red)
            pill(33, 65.5, 26.2, 59, Self.red)
            pill(33, 0, 26.2, 26.2, Self.cyan)
            pill(0, 33, 59.2, 26.2, Self.cyan)
            pill(98.3, 33, 26.2, 26.2, Self.green)
            pill(65.3, 0, 26.2, 59.2, Self.green)
            pill(65.3, 98.3, 26.2, 26.2, Self.yellow)
            pill(65.3, 65.3, 59.2, 26.2, Self.yellow)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

extension View {
    /// An avatar as it shows for its user: black and white with the Slack badge for an imported
    /// author, unchanged for everyone else. `userID` nil (a room's avatar) changes nothing.
    func importedAuthorAvatar(_ userID: String?, size: CGFloat) -> some View {
        modifier(ImportedAuthorAvatar(isImported: userID.map(ImportedAuthor.isImported) ?? false, size: size))
    }
}

private struct ImportedAuthorAvatar: ViewModifier {
    let isImported: Bool
    let size: CGFloat

    func body(content: Content) -> some View {
        if isImported {
            let badge = max(10, size * 0.42)
            content
                .grayscale(1)
                .overlay(alignment: .bottomTrailing) {
                    ChatSlackBadge(size: badge)
                        .offset(x: badge * 0.2, y: badge * 0.2)
                        .accessibilityIdentifier("slack-avatar-badge")
                }
        } else {
            content
        }
    }
}
