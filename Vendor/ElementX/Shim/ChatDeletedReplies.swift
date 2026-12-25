import Foundation
import os

/// The messages deleted from this phone since the app started. The Matrix SDK can hand a deletion
/// in a thread to another thread it has in memory; the right one then keeps the message, and it is
/// back with its text when the thread is opened again (ios#577). So the timeline shows what is in
/// here as removed, whatever the SDK says. Needed until the SDK is fixed; it does not cover what
/// someone else deleted.
public nonisolated enum ChatDeletedReplies {
    private static let storage = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    /// Deletes a message and remembers it once the server has taken the deletion. A refused one
    /// throws and is not remembered: the message keeps its text. `eventID` is nil for a message
    /// still being sent.
    public static func delete(_ eventID: String?, isolation: isolated (any Actor)? = #isolation, with request: () async throws -> Void) async rethrows {
        try await request()
        if let eventID { storage.withLock { _ = $0.insert(eventID) } }
    }

    public static func contains(_ eventID: String?) -> Bool {
        guard let eventID else { return false }
        return storage.withLock { $0.contains(eventID) }
    }
}
