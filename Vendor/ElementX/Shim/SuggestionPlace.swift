//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

extension SuggestionItem {
    /// Whether the "@name" or "#room" this suggestion was made for still stands in the message
    /// field, at the same place. The list can be older than the text: Return sends the message and
    /// empties the field, and a tap on the list a moment later replaced a place behind the text's
    /// end, which ends the app with a range error (hub#208).
    /// An emoji looks for its place in the current text itself (EmojiCodes).
    nonisolated func stillStands(in text: String) -> Bool {
        if case .emoji = suggestionType { return true }
        let text = text as NSString
        // Without a sum that could overflow: the range comes from another text.
        guard range.location != NSNotFound, range.location >= 0, range.length > 0,
              range.location <= text.length, range.length <= text.length - range.location else { return false }
        let sign = if case .room = suggestionType { "#" } else { "@" }
        return text.substring(with: range) == sign + rawSuggestionText
    }
}
