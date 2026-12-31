//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// "Adresse kopieren" and "Telefonnummer kopieren" in a message's menu (hub#260): the first postal
// address and the first phone number in its text, copied as they are written there. Looked for only
// when the menu opens (TimelineItemMenuActionProvider, patch), never while the list scrolls.

import Foundation

struct ChatTextParts: Equatable {
    var address: String?
    var phoneNumber: String?

    /// The last text and its answer: the menu's sheet asks again each time it is drawn.
    private static var last: (text: String, parts: ChatTextParts)?

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue
        | NSTextCheckingResult.CheckingType.phoneNumber.rawValue
        | NSTextCheckingResult.CheckingType.link.rawValue) // so that digits in a link are the link's

    static func find(in text: String) -> ChatTextParts {
        if let last, last.text == text { return last.parts }
        var parts = ChatTextParts()
        // Both have a digit; most messages have none.
        if text.contains(where: \.isNumber) {
            for match in detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
                guard let range = Range(match.range, in: text) else { continue }
                let found = String(text[range])
                if match.resultType == .address, parts.address == nil, found.contains(where: \.isNumber) {
                    parts.address = found
                } else if match.resultType == .phoneNumber, parts.phoneNumber == nil, isPhoneNumber(range, in: text) {
                    parts.phoneNumber = found
                }
            }
        }
        last = (text, parts)
        return parts
    }

    // MARK: - Phone numbers

    // The system takes an order number for a phone number ("4711-0815"). In doubt it is none.

    private static func isPhoneNumber(_ range: Range<String.Index>, in text: String) -> Bool {
        let number = text[range]
        let digits = number.filter(\.isNumber)
        guard digits.count >= 8, digits.count <= 15, number.hasPrefix("+") || digits.hasPrefix("0"),
              // A date or a version.
              number.hasPrefix("+") || !number.contains("."),
              // Part of a longer number or code.
              !(text[..<range.lowerBound].last.map { $0.isLetter || $0.isNumber || "#-_/".contains($0) } ?? false),
              !(text[range.upperBound...].first.map { $0.isLetter || $0.isNumber || "-_/".contains($0) } ?? false) else { return false }
        if let isPhone = saysPhone(text[..<range.lowerBound].suffix(40)) { return isPhone }
        // No word says what it is: only what is written as phone numbers are.
        let isMobile = ["015", "016", "017"].contains { digits.hasPrefix($0) } && (11...12).contains(digits.count)
        return number.hasPrefix("+") || isMobile || (digits.count >= 9 && number.contains { " /(\u{a0}".contains($0) })
    }

    /// What the nearest word before the number calls it: a phone number, another number, or nothing.
    private static func saysPhone(_ before: Substring) -> Bool? {
        for word in before.lowercased().split(whereSeparator: { !$0.isLetter }).reversed() {
            if ["bestell", "sendung", "auftrag", "rechnung", "vertrag", "tracking", "artikel", "ticket", "vorgang", "konto", "iban", "imei"]
                .contains(where: word.contains) || ["id", "pin", "code"].contains(word) { return false }
            if ["tel", "fon"].contains(word)
                || ["telef", "phone", "handy", "mobil", "ruf", "anruf", "festnetz", "hotline", "whatsapp"].contains(where: word.hasPrefix) { return true }
            // "Kundennummer"; a bare "Nummer" says nothing.
            if word != "nummer", word != "nr", ["nummer", "nr", "code"].contains(where: word.hasSuffix) { return false }
        }
        return nil
    }
}
