import Combine
import Foundation

// MARK: - Threads marked "ungelesen"
//
// "Als ungelesen markieren" for a thread (iOS #280; the web's chat-web#84). Matrix has no thread
// flag, so the web keeps one in the room's account data, and the app reads and writes the same:
//
//     type     de.iphoneblog.marked_unread_threads
//     content  { "roots": ["$root", …] }
//
// The app owns the event (App/Sources/Matrix/ThreadMarks.swift): it loads the flags, hands them
// in here, and writes what the views ask for. Opening a thread or "Gelesen" takes its flag away
// (ChatThreadActivity.markSeen), as on the web.

/// The flagged threads, as the app last read them, and the way back to the app.
@MainActor
public final class ChatThreadMarks: ObservableObject {
    public static let shared = ChatThreadMarks()

    /// `roomID|rootEventID` of every thread marked "ungelesen".
    @Published public var marked: Set<String> = []
    /// Set by the app: flags (`true`) or clears a thread's mark. The answer comes back in `marked`.
    public var set: ((_ roomID: String, _ rootEventID: String, _ marked: Bool) -> Void)?
    /// Set by the app: reads the flags again (the Threads list opened; the web may have set one).
    public var refresh: (() -> Void)?

    public func isMarked(roomID: String, rootEventID: String) -> Bool {
        marked.contains("\(roomID)|\(rootEventID)")
    }

    /// Marks a thread "ungelesen".
    func mark(roomID: String, rootEventID: String) {
        guard !isMarked(roomID: roomID, rootEventID: rootEventID) else { return }
        set?(roomID, rootEventID, true)
    }

    /// The thread was opened or read: its flag goes, where it has one. No write otherwise.
    func clear(roomID: String, rootEventID: String) {
        guard isMarked(roomID: roomID, rootEventID: rootEventID) else { return }
        set?(roomID, rootEventID, false)
    }
}
