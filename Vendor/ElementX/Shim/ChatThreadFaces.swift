//
// Copyright 2026 Philipp Solutions. All rights reserved.
//

import Foundation

/// **Whose faces a thread's card shows** (ios#608, as the web chat): the repliers, newest first,
/// each once, at most three, without the people this account blocked, and no gap where one
/// was. A deleted account keeps its place with the letter avatar (ChatKitDeletedAccounts). The
/// card keeps room for one face from its first drawing on (ChatThreadCard.faceHeight), so a
/// face that comes later does not move the list (ios#555, ios#566).
enum ChatThreadFaces {
    static let limit = 3

    static func shown(_ repliers: [TimelineItemSender], blocked: Set<String>) -> [TimelineItemSender] {
        var seen: Set<String> = []
        var faces: [TimelineItemSender] = []
        for sender in repliers where !blocked.contains(sender.id) && seen.insert(sender.id).inserted {
            faces.append(sender)
            if faces.count == limit { break }
        }
        return faces
    }

    /// VoiceOver says the line once, the names after the count: "von Alex, Bea und Chris".
    static func spoken(_ faces: [TimelineItemSender]) -> String? {
        let names = faces.map { UserIDText.name($0.displayName, userID: $0.id) }
        guard let last = names.last else { return nil }
        let list = names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " und " + last
        return "von \(list)"
    }
}
