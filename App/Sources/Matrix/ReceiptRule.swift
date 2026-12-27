import Foundation
import MatrixRustSDK

/// Which receipt goes out for a room, the one rule for every way of reading: a timeline, a menu,
/// "Alle gelesen", a step, a push's button, and one sent later. In a conversation of two it is a
/// private one, so the other one does not see when it was read (hub#234).
///
/// Public only where the room is known to be one of #one's or the Blog's. A conversation the app has
/// not recognised yet, opened from its first push, is private too; so is a room of #one before the
/// app knows it, which changes nothing but the small pictures of who has read.
enum ReceiptRule {
    static func isPrivate(_ roomID: String, conversations: Set<String> = SharedStorage.conversations,
                          sharedRooms: Set<String> = SharedStorage.sharedRooms) -> Bool {
        conversations.contains(roomID) || !sharedRooms.contains(roomID)
    }

    /// A conversation shows a reply in a thread among its messages, so one receipt reads both.
    static func receipt(in roomID: String, thread: ReceiptThread, isPrivate asked: Bool = false,
                        conversations: Set<String> = SharedStorage.conversations,
                        sharedRooms: Set<String> = SharedStorage.sharedRooms) -> (type: ReceiptType, thread: ReceiptThread) {
        let isPrivate = asked || Self.isPrivate(roomID, conversations: conversations, sharedRooms: sharedRooms)
        return (isPrivate ? .readPrivate : .read, conversations.contains(roomID) ? .unthreaded : thread)
    }
}
