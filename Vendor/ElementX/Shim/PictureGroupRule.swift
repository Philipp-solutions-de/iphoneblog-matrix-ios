import Foundation

/// Several pictures sent together show as one small group with their text below (ios#480,
/// tester report 19.12., decided for 1.2; the same rule for the web under chat-web#150).
///
/// Matrix has no message with two pictures: each picture is its own `m.image` event. The app
/// sends the text as the caption of the first picture (picture + text, picture), the web sends
/// the text first and then each picture (text, picture, picture). Drawn one by one, the text
/// sat between the pictures. The rule:
///
/// - **The pictures:** two or more `m.image` events in a row from one sender, each at most
///   `windowSeconds` seconds after the one before, with nothing else between them, none a reply. In a
///   thread the thread's own timeline holds them, so they group there as well.
/// - **The text:** a caption on any of them, and a text message from the same sender (not a
///   reply) right before the first picture, at most `windowSeconds` seconds before it.
/// - **Drawn:** the pictures small and square, side by side, at most `maxPerRow` in a row, and
///   the text below. One picture keeps its own layout.
/// - **Still one event each:** a tap opens that picture, a long press acts on that picture's
///   event (or on the text's), and each event keeps its reactions and its thread.
///
/// Pure, so it is tested without a timeline (PictureGroupRuleTests). Compiled into ChatKit
/// and the app.
enum PictureGroupRule {
    // The two numbers of the rule. The web chat uses the same names and values
    // (chat-web#150): change them in both clients together.
    /// The most seconds between two pictures of a group, and between the text and the first.
    static let windowSeconds: TimeInterval = 10
    /// The most pictures side by side in one row.
    static let maxPerRow = 3

    /// What the rule reads of one timeline item.
    struct Entry: Equatable {
        enum Kind: Equatable { case picture, text, other }
        let id: String
        let sender: String
        let time: Date
        let kind: Kind
        let isReply: Bool

        init(id: String, sender: String, time: Date, kind: Kind, isReply: Bool = false) {
            self.id = id
            self.sender = sender
            self.time = time
            self.kind = kind
            self.isReply = isReply
        }
    }

    /// One group: its pictures in order (the first draws the group) and the text message
    /// before them, if one joined.
    struct Group: Equatable {
        let pictures: [String]
        let text: String?

        var lead: String { pictures[0] }
        /// Every member but the lead: their rows draw only their reactions and thread.
        var others: [String] { (text.map { [$0] } ?? []) + pictures.dropFirst() }
    }

    /// The groups in `entries`, which are in timeline order (oldest first).
    static func groups(_ entries: [Entry]) -> [Group] {
        var result: [Group] = []
        var index = 0
        while index < entries.count {
            let first = entries[index]
            guard first.kind == .picture, !first.isReply else { index += 1; continue }
            var end = index + 1
            while end < entries.count {
                let next = entries[end], previous = entries[end - 1]
                guard next.kind == .picture, !next.isReply, next.sender == first.sender,
                      next.time.timeIntervalSince(previous.time) <= windowSeconds else { break }
                end += 1
            }
            if end - index >= 2 {
                var text: String?
                if index > 0 {
                    let before = entries[index - 1]
                    if before.kind == .text, !before.isReply, before.sender == first.sender,
                       first.time.timeIntervalSince(before.time) <= windowSeconds {
                        text = before.id
                    }
                }
                result.append(Group(pictures: entries[index..<end].map(\.id), text: text))
            }
            index = end
        }
        return result
    }

    /// The pictures' positions, row by row: at most `maxPerRow` in a row, the rows as even as
    /// can be (4 pictures: 2 + 2, not 3 + 1; 5: 3 + 2).
    static func rows(_ count: Int) -> [[Int]] {
        guard count > 0 else { return [] }
        let rowCount = (count + maxPerRow - 1) / maxPerRow
        let base = count / rowCount, extra = count % rowCount
        var rows: [[Int]] = []
        var start = 0
        for row in 0..<rowCount {
            let size = base + (row < extra ? 1 : 0)
            rows.append(Array(start..<start + size))
            start += size
        }
        return rows
    }
}
