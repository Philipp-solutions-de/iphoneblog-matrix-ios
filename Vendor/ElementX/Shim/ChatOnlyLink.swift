//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **When a post is only a link** (hub#252, 2026-12-29): it then shows one line, picture, title and
// site, in the address's place. The rule stands in hub#252; the web chat follows the same one
// (src/onlylink.ts, with the same cases in its tests).

import Foundation
import SwiftSoup

nonisolated struct ChatOnlyLink: Equatable {
    let url: URL
    /// The address as it was written.
    let text: String

    /// The address's host without "www.", never the name the page gives itself: the address is out of sight.
    var site: String {
        let host = url.host(percentEncoded: false) ?? text
        return host.lowercased().hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The link, when the message holds one web address and nothing else but white space.
    /// - Parameters:
    ///   - isHere: whether an address leads to a place in this chat. Such a page has no title of its own.
    init?(_ content: TextRoomTimelineItemContent, links: [URL], isHere: (URL) -> Bool) {
        // "www.a.example" over http://www.a.example is a link the app asks about first (PhishingDetector); its
        // own target counts here. One that leads elsewhere than it says fails `names` and stays as it is.
        guard links.count == 1, let url = links.first.map({ $0.confirmationParameters?.internalURL ?? $0 }),
              let written = Self.text(content), Self.names(written, url),
              url.host()?.lowercased() != "matrix.to", !isHere(url) else { return nil }
        self.url = url
        text = written
    }

    /// The message's text; nil where it has more than one link in paragraphs and line breaks.
    private static func text(_ content: TextRoomTimelineItemContent) -> String? {
        guard let html = content.formattedBodyHTMLString else { return content.body.trimmingCharacters(in: .whitespacesAndNewlines) }
        // Most messages end here, before their HTML is read. (A reply's quote is shown in front of its words.)
        guard let shown = content.formattedBody.map({ String($0.characters).trimmingCharacters(in: .whitespacesAndNewlines) }),
              html.contains("<mx-reply") || hasScheme(shown) && !shown.contains(where: \.isWhitespace),
              let body = try? SwiftSoup.parseBodyFragment(html).body(), (try? body.select("mx-reply").remove()) != nil,
              let all = try? body.getAllElements().array().filter({ $0 !== body }),
              all.allSatisfy({ ["a", "p", "div", "br"].contains($0.tagName()) }),
              let text = try? body.text().trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let named = all.filter { $0.tagName() == "a" }
        guard named.count <= 1 else { return nil }
        // An address without a link around it became one here (AttributedStringBuilder).
        if let link = named.first, (try? link.text().trimmingCharacters(in: .whitespacesAndNewlines)) != text { return nil }
        return text
    }

    private static func hasScheme(_ text: String) -> Bool {
        text.range(of: "^(https?://|www\\.)", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The text is the link's own address. "www." without a scheme may lead to http or https.
    private static func names(_ text: String, _ url: URL) -> Bool {
        guard hasScheme(text), !text.contains(where: \.isWhitespace), let target = address(url) else { return false }
        guard text.lowercased().hasPrefix("www.") else { return URL(string: text).flatMap(address) == target }
        return ["http://", "https://"].contains { URL(string: $0 + text).flatMap(address) == target }
    }

    /// The same for every way to write the same address: "Köln" is "K%C3%B6ln", and "/" may be left out.
    private static func address(_ url: URL) -> String? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true), let scheme = parts.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = parts.encodedHost?.lowercased(), !host.isEmpty else { return nil }
        parts.scheme = scheme
        parts.encodedHost = host
        if parts.path.isEmpty { parts.path = "/" }
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        return parts.string
    }

    /// The YouTube video an address leads to, and the second it starts at. Apple's preview does not say "video"
    /// of YouTube (iOS 27: no `remoteVideoURL`), and the web chat goes by the address as well.
    static func youTubeVideo(_ url: URL) -> (id: String, start: Int)? {
        guard let host = url.host()?.lowercased() else { return nil }
        let path = Array(url.pathComponents.dropFirst()), query = URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let id: String? = if host == "youtu.be" {
            path.first
        } else if host != "youtube.com", !host.hasSuffix(".youtube.com") {
            nil
        } else if path.first == "watch" {
            value("v")
        } else {
            path.count > 1 && ["shorts", "live", "embed"].contains(path[0]) ? path[1] : nil
        }
        guard let id, id.wholeMatch(of: #/[A-Za-z0-9_-]+/#) != nil else { return nil }
        return (id, seconds(value("t") ?? value("start") ?? ""))
    }

    static func isYouTubeVideo(_ url: URL) -> Bool { youTubeVideo(url) != nil }

    /// "90", "90s" and "1m30s".
    private static func seconds(_ time: String) -> Int {
        guard let parts = time.wholeMatch(of: #/(?:(\d{1,3})h)?(?:(\d{1,4})m)?(?:(\d{1,6})s?)?/#) else { return 0 }
        func number(_ part: Substring?) -> Int { part.flatMap { Int($0) } ?? 0 }
        return number(parts.1) * 3600 + number(parts.2) * 60 + number(parts.3)
    }

    /// The video's title from YouTube's description: `20M likes, 10M comments. "Me at the zoo"`. As the page's title
    /// Apple's preview gets only the channel. YouTube cuts a long one after some 40 characters, with no quote at its end.
    static func quotedTitle(_ description: String) -> String? {
        guard let first = description.firstIndex(of: "\""), description.distance(from: description.startIndex, to: first) < 100 else { return nil }
        var title = description[description.index(after: first)...]
        if title.last == "\"" {
            title.removeLast()
        } else if title.hasSuffix("...") {
            title = title.dropLast(3) + "…"
        } else {
            return nil
        }
        return title.contains { $0.isLetter || $0.isNumber } ? String(title) : nil
    }

    /// The page's title; nil where it has none, or left its own out and only the site's name follows
    /// ("- YouTube"). The address says more then.
    static func title(_ title: String?) -> String? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              title.range(of: "^[-–—|·•]\\s", options: .regularExpression) == nil else { return nil }
        return title
    }
}

extension TextRoomTimelineItem {
    /// Set where the message is nothing but a link.
    @MainActor var onlyLink: ChatOnlyLink? {
        ChatOnlyLink(content, links: links) { ChatKitLinks.isHere?($0) == true }
    }
}
