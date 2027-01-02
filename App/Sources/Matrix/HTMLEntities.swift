import Foundation

/// The character references WordPress and the chat server write: numeric (`&#8230;`, `&#x2013;`)
/// and the named ones of HTML, `&nbsp;` as a non-breaking space. An unknown `&name;` and a bare
/// `&` stay as written. One pass, so `&amp;#8230;` becomes `&#8230;` (ios#384). The one decoder
/// of the app, the notification extension and ChatKit (ios#394, ios#595), which each compile this
/// file: ShowNotes and ReplyHTML, the search snippets, the captions, the lock screen's text, the
/// Threads list and the names in an edit.
nonisolated enum HTMLEntities {
    /// `nbsp`: what `&nbsp;` becomes. Plain text (a caption, a snippet, the lock screen) has
    /// always shown a plain space there; rich text keeps the non-breaking one.
    static func decode(_ text: String, nbsp: String = "\u{00A0}") -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            let after = rest[amp...]
            if let semi = after.firstIndex(of: ";"), after.distance(from: amp, to: semi) <= 10 {
                let entity = after[after.index(after: amp)..<semi]
                if let decoded = entity == "nbsp" ? nbsp : character(entity) {
                    result += decoded
                    rest = after[after.index(after: semi)...]
                    continue
                }
            }
            result += "&"
            rest = after.dropFirst()
        }
        return result + rest
    }

    private static func character(_ entity: Substring) -> String? {
        if entity.hasPrefix("#") {
            let hex = entity.hasPrefix("#x") || entity.hasPrefix("#X")
            guard let value = UInt32(entity.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                  let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
        return named[String(entity)]
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "hellip": "…", "ndash": "–", "mdash": "—", "minus": "−",
        "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“", "rdquo": "”", "bdquo": "„",
        "laquo": "«", "raquo": "»", "lsaquo": "‹", "rsaquo": "›",
        "bull": "•", "middot": "·", "prime": "′", "Prime": "″", "deg": "°", "times": "×",
        "divide": "÷", "plusmn": "±", "frac12": "½", "frac14": "¼", "frac34": "¾",
        "copy": "©", "reg": "®", "trade": "™", "euro": "€", "pound": "£", "cent": "¢",
        "yen": "¥", "sect": "§", "para": "¶", "dagger": "†", "Dagger": "‡", "shy": "\u{00AD}",
        "iexcl": "¡", "iquest": "¿", "rarr": "→", "larr": "←", "harr": "↔",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß",
        "eacute": "é", "egrave": "è", "ecirc": "ê", "Eacute": "É", "aacute": "á", "agrave": "à",
        "acirc": "â", "ccedil": "ç", "iacute": "í", "oacute": "ó", "uacute": "ú", "ntilde": "ñ",
        "oslash": "ø", "aring": "å", "Aring": "Å", "aelig": "æ",
        "thinsp": "\u{2009}", "ensp": "\u{2002}", "emsp": "\u{2003}", "zwnj": "\u{200C}", "zwj": "\u{200D}",
    ]
}
