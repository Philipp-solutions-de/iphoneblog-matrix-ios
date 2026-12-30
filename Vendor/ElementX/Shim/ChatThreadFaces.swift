//
// Copyright 2026 Philipp Solutions. All rights reserved.
//

import Foundation

/// **Whose faces a thread's card shows** (ios#608, as the web chat): who wrote in it, newest first,
/// each once, at most three, without the people this account blocked, and no gap where one
/// was. The start post counts as the oldest: its writer has a face where the repliers leave room
/// (the web's `participants`, whose thread holds its first message too). A deleted account keeps its place with the letter avatar (ChatKitDeletedAccounts). The
/// card keeps room for one face from its first drawing on (ChatThreadCard.faceHeight), so a
/// face that comes later does not move the list (ios#555, ios#566).
enum ChatThreadFaces {
    static let limit = 3

    static func shown(_ repliers: [TimelineItemSender], starter: TimelineItemSender? = nil, blocked: Set<String>) -> [TimelineItemSender] {
        var seen: Set<String> = []
        var faces: [TimelineItemSender] = []
        for sender in repliers + [starter].compactMap(\.self) where !blocked.contains(sender.id) && seen.insert(sender.id).inserted {
            faces.append(sender)
            if faces.count == limit { break }
        }
        return faces
    }

    /// VoiceOver says the line once, the names after the count: "mit Alex, Bea und Chris".
    static func spoken(_ faces: [TimelineItemSender]) -> String? {
        let names = faces.map { UserIDText.name($0.displayName, userID: $0.id) }
        guard let last = names.last else { return nil }
        let list = names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " und " + last
        return "mit \(list)"
    }
}
