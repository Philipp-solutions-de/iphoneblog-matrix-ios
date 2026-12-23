//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// An emoji by its code in the composer (hub#147), as the web chat does it (iphoneblog-chat-web,
// src/emojicode.ts: keep the two alike): after ":" and two small letters the ＠ list offers up to
// six emoji, and a whole code, ":sweat_smile:", turns into its emoji at the closing colon.
// Nothing opens in code, in links, in times such as 10:30 or after a letter; ":D" and ":)" stay.
// The codes are those of the emoji picker's own data (EmojiProvider), which are Slack's.

import Compound
import SwiftUI

nonisolated public enum EmojiCodes {
    /// An emoji with its codes, without colons.
    public struct Row: Sendable, Equatable {
        public let emoji: String
        public let codes: [String]

        public init(emoji: String, codes: [String]) {
            self.emoji = emoji
            self.codes = codes
        }
    }

    public struct Match: Sendable, Equatable {
        public let emoji: String
        public let code: String
    }

    // MARK: - What stands before the caret (offsets in UTF-16, as UITextView counts)

    /// ":" opens nothing after a letter, a digit or another colon: 10:30, "Titel:so", std::vector.
    private static let before = #"(?<![\p{L}\p{N}_:])"#
    /// Small letters only, so ":DD" and ":XD" stay smileys.
    private static let typing = regex(before + #":([a-z]{2}[a-z0-9_+-]*)\z"#)
    private static let whole = regex(before + #":([a-z0-9_+-]+):\z"#)
    /// Where a sentence begins the keyboard writes the first letter large by itself: ":Sm".
    private static let typingAtStart = regex(#"(?:\A|\n|[.!?]\s)\s*(:[A-Z][a-z][a-z0-9_+-]*)\z"#)
    private static let wholeAtStart = regex(#"(?:\A|\n|[.!?]\s)\s*(:[A-Z][a-z][a-z0-9_+-]*:)\z"#)

    /// What is being typed before the caret: "sm" and where its ":" stands.
    public static func query(_ text: String, caret: Int) -> (query: String, from: Int)? {
        code(text, caret: caret, typing, atStart: typingAtStart)
    }

    /// The whole code that ends at the caret, if the list knows it.
    public static func wholeCode(_ rows: [Row], _ text: String, caret: Int) -> (emoji: String, from: Int)? {
        guard let found = code(text, caret: caret, whole, atStart: wholeAtStart),
              let row = rows.first(where: { $0.codes.contains(found.query) }) else { return nil }
        return (row.emoji, found.from)
    }

    private static func code(_ text: String, caret: Int, _ regex: NSRegularExpression,
                             atStart: NSRegularExpression) -> (query: String, from: Int)? {
        guard text.contains(":") else { return nil }
        let head = (text as NSString).substring(to: max(0, min(caret, (text as NSString).length))) as NSString
        let all = NSRange(location: 0, length: head.length)
        let name: String, from: Int
        if let match = regex.firstMatch(in: head as String, range: all) {
            (name, from) = (head.substring(with: match.range(at: 1)), match.range.location)
        } else if let match = atStart.firstMatch(in: head as String, range: all) {
            name = head.substring(with: match.range(at: 1)).replacingOccurrences(of: ":", with: "").lowercased()
            from = match.range(at: 1).location
        } else {
            return nil
        }
        return isLiteral(head.substring(to: from)) ? nil : (name, from)
    }

    // MARK: - What is offered

    /// The suggestions for "sm": codes that start with it, then those where a later word does
    /// ("the_horns" for "horns"), shorter ones first; every emoji once. Nothing from inside a word.
    public static func matches(_ rows: [Row], _ query: String, limit: Int = 6) -> [Match] {
        var hits: [(rank: Int, length: Int, index: Int, match: Match)] = []
        for (index, row) in rows.enumerated() {
            var best: (rank: Int, length: Int, index: Int, match: Match)?
            for code in row.codes {
                let rank = code == query ? 0 : code.hasPrefix(query) ? 1 : code.contains("_" + query) || code.contains("-" + query) ? 2 : 3
                guard rank < 3 else { continue }
                if let best, (best.rank, best.length) <= (rank, code.count) { continue }
                best = (rank, code.count, index, Match(emoji: row.emoji, code: code))
            }
            if let best { hits.append(best) }
        }
        return hits.sorted { ($0.rank, $0.length, $0.index) < ($1.rank, $1.length, $1.index) }.prefix(limit).map(\.match)
    }

    // MARK: - Where every sign stays as typed

    /// Whether what follows `head` lies in code or in a link.
    private static func isLiteral(_ head: String) -> Bool {
        isInCode(head) || isInLink(head)
    }

    private static let lastWord = regex(#"\S*\z"#)
    private static let address = regex(#"://|\A\W*(?:www\.|mailto:)"#, .caseInsensitive)
    /// The address of a Markdown link: [Text](…
    private static let linkTarget = regex(#"\]\([^()\s]*\z"#)

    private static func isInLink(_ head: String) -> Bool {
        let word = first(lastWord, in: head)?[0] ?? ""
        return first(address, in: word) != nil || first(linkTarget, in: word) != nil
    }

    private static let fenceLine = regex(#"\A {0,3}(`{3,}|~{3,})(.*)\z"#)
    private static let indented = regex(#"\A(?: {4}|\t)"#)
    private static let listItem = regex(#"\A\s*(?:[-*+]|\d+[.)])\s"#)
    private static let ticks = regex(#"\\`|`+"#)

    /// In a fenced block, an indented one, or after a backtick that nothing has closed yet.
    private static func isInCode(_ head: String) -> Bool {
        // With a letter in place of the ":", so that its line is none of the blank ones.
        let lines = (head + "x").components(separatedBy: "\n")
        var fence: String?
        var paragraph: [String] = []
        for line in lines {
            let mark = first(fenceLine, in: line)
            if let open = fence {
                if let mark, mark[1].hasPrefix(open), mark[2].allSatisfy(\.isWhitespace) { fence = nil }
                paragraph = []
            } else if let mark, !(mark[1].hasPrefix("`") && mark[2].contains("`")) {
                fence = mark[1]
                paragraph = []
            } else if line.allSatisfy(\.isWhitespace) {
                paragraph = []
            } else {
                paragraph.append(line)
            }
        }
        if fence != nil { return true }
        if let start = paragraph.first, first(listItem, in: start) == nil,
           paragraph.allSatisfy({ first(indented, in: $0) != nil }) { return true }

        let text = paragraph.joined(separator: "\n")
        var open: Int?
        for match in ticks.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let run = (text as NSString).substring(with: match.range)
            if run == "\\`", open == nil { continue }
            let count = run.replacingOccurrences(of: "\\", with: "").count
            if open == nil { open = count } else if open == count { open = nil }
        }
        return open != nil
    }

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // The patterns above are constants; EmojiCodesTests runs each of them.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    /// The first match's groups, empty where a group took no part.
    private static func first(_ regex: NSRegularExpression, in text: String) -> [String]? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { group in
            Range(match.range(at: group), in: text).map { String(text[$0]) } ?? ""
        }
    }
}

// MARK: - The list, from the emoji picker's data

extension EmojiCodes {
    /// Every emoji with its codes; empty until the picker's data is read, right after sign-in.
    @MainActor static private(set) var rows: [Row] = []

    /// The categories in the data file's order, which decides between codes of equal length.
    private static let categories = ["people", "nature", "foods", "places", "activity", "objects", "symbols", "flags"]

    @MainActor static func load(from provider: EmojiProviderProtocol) {
        guard rows.isEmpty else { return }
        Task {
            let loaded = await provider.categories(searchString: nil)
            rows = categories.flatMap { id in
                loaded.first { $0.id == id }?.emojis.map { Row(emoji: $0.unicode, codes: $0.shortcodes) } ?? []
            }
        }
    }

    /// The list for tests, read the way the app reads it.
    @MainActor public static func pickerRows() async -> [Row] {
        load(from: EmojiProvider(userSettings: UserSettings()))
        for _ in 0..<100 where rows.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
        return rows
    }

    /// The code being typed at the caret, for the composer's list.
    @MainActor static func trigger(_ text: String, selectedRange: NSRange) -> SuggestionTrigger? {
        guard selectedRange.length == 0, let found = query(text, caret: selectedRange.location) else { return nil }
        let end = min(selectedRange.location, (text as NSString).length)
        return SuggestionTrigger(type: .emoji, text: found.query, range: NSRange(location: found.from, length: end - found.from))
    }

    @MainActor static func suggestions(_ trigger: SuggestionTrigger) -> [SuggestionItem] {
        matches(rows, trigger.text).map {
            SuggestionItem(suggestionType: .emoji(.init(code: $0.code, emoji: $0.emoji)), range: trigger.range, rawSuggestionText: trigger.text)
        }
    }

    /// The composer's text with the picked emoji in place of the code before the caret, and where
    /// the caret goes. Read again at the tap: the text may have grown since the list was made.
    @MainActor static func inserting(_ emoji: String, into text: NSAttributedString,
                                     selectedRange: NSRange) -> (text: NSAttributedString, selectedRange: NSRange)? {
        let caret = min(selectedRange.location, text.length)
        guard let found = query(text.string, caret: caret) else { return nil }
        let result = NSMutableAttributedString(attributedString: text)
        result.replaceCharacters(in: NSRange(location: found.from, length: caret - found.from), with: emoji)
        return (result, NSRange(location: found.from + (emoji as NSString).length, length: 0))
    }
}

// MARK: - Typing in the plain composer's text view

/// Replaces a whole code at the closing colon and keeps autocorrection off a code. Only for a
/// colon that was typed: a pasted or dictated text, and one that undo brings back, stay as they are.
@MainActor public final class EmojiCodeTyping {
    private var colonTyped = false
    /// What undo or redo puts in when it swaps a code and its emoji.
    private var swappedIn: String?
    /// The text view typed in last, for an emoji picked from its list.
    private static weak var textView: UITextView?

    public init() { }

    /// From `textView(_:shouldChangeTextIn:replacementText:)`.
    public func shouldChange(_ textView: UITextView, range: NSRange, replacement: String) -> Bool {
        Self.textView = textView
        if let undo = textView.undoManager, undo.isUndoing || undo.isRedoing {
            colonTyped = false
            let swaps = Self.isCode(replacement) || Self.isCode((textView.text as NSString).substring(with: range))
            swappedIn = swaps ? replacement : nil
            return true
        }
        swappedIn = nil
        colonTyped = replacement == ":" && textView.markedTextRange == nil
        // Autocorrection puts a word in place of the letters after the ":", with nothing selected.
        guard range.length > 0, !replacement.isEmpty, textView.selectedRange.length == 0,
              textView.selectedRange.location == NSMaxRange(range),
              let found = EmojiCodes.query(textView.text, caret: NSMaxRange(range)) else { return true }
        return range.location <= found.from
    }

    /// From `textViewDidChange(_:)`, before the text is passed on.
    public func didChange(_ textView: UITextView) {
        if let swappedIn {
            self.swappedIn = nil
            // UIKit selects what undo put in, after this call: the next letter would take its place.
            DispatchQueue.main.async {
                let selection = textView.selectedRange
                guard selection.length > 0, (textView.text as NSString).substring(with: selection) == swappedIn else { return }
                textView.selectedRange = NSRange(location: NSMaxRange(selection), length: 0)
            }
        }
        guard colonTyped else { return }
        colonTyped = false
        let caret = textView.selectedRange
        guard caret.length == 0, let text = textView.text,
              let code = EmojiCodes.wholeCode(EmojiCodes.rows, text, caret: caret.location) else { return }
        // After this keystroke's own undo step, so that undo brings back the colon too.
        DispatchQueue.main.async {
            let head = (text as NSString).substring(to: caret.location)
            guard textView.text.hasPrefix(head), textView.selectedRange.location >= caret.location else { return }
            let typedOn = textView.selectedRange.location - caret.location
            Self.replace(from: code.from, to: caret.location, in: textView, with: code.emoji)
            guard typedOn > 0 else { return }
            textView.selectedRange = NSRange(location: code.from + (code.emoji as NSString).length + typedOn, length: 0)
        }
    }

    private static func isCode(_ text: String) -> Bool {
        guard text.hasPrefix(":") else { return false }
        let end = (text as NSString).length
        return EmojiCodes.query(text, caret: end) != nil || EmojiCodes.wholeCode(EmojiCodes.rows, text, caret: end) != nil
    }

    /// An emoji picked for the code before the caret. False when `text` is not what that view
    /// shows; the caller then changes the text.
    static func insert(_ emoji: String, text: String) -> Bool {
        guard let textView, textView.window != nil, textView.text == text, textView.selectedRange.length == 0,
              let code = EmojiCodes.query(text, caret: textView.selectedRange.location) else { return false }
        guard replace(from: code.from, to: textView.selectedRange.location, in: textView, with: emoji) else { return false }
        textView.delegate?.textViewDidChange?(textView)
        return true
    }

    /// By the text view itself, so the caret stands behind the emoji and undo brings the code back.
    @discardableResult
    private static func replace(from: Int, to: Int, in textView: UITextView, with emoji: String) -> Bool {
        guard let start = textView.position(from: textView.beginningOfDocument, offset: from),
              let end = textView.position(from: textView.beginningOfDocument, offset: to),
              let range = textView.textRange(from: start, to: end) else { return false }
        textView.replace(range, withText: emoji)
        return true
    }
}

// MARK: - The row in the list

extension SuggestionItem {
    var isEmoji: Bool {
        if case .emoji = suggestionType { true } else { false }
    }
}

/// The emoji where the row of a person has the avatar.
struct EmojiSuggestionIcon: View {
    let emoji: String

    var body: some View {
        Text(emoji)
            .font(.system(size: 24))
            .frame(width: UserAvatarSizeOnScreen.completionSuggestions.value, height: UserAvatarSizeOnScreen.completionSuggestions.value)
    }
}
