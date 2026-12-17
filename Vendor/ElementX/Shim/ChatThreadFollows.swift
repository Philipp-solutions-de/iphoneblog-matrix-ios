import Combine
import Foundation

// MARK: - Threads with notifications on
//
// "Mitteilungen für diesen Thread" (ios#418, the web's chat-web#128): a thread is not a
// notification by default, a mention in it still is. Switched on, every reply in the thread is
// one. The switch is an account push rule, so every device and the web follow it; the app owns
// the rule (NotificationPrefs in App/Sources/Matrix/Mentions.swift), hands the threads that have
// one in here and writes what the Threads list's menu asks for.

/// The threads with notifications on, as the app last read them, and the way back to the app.
@MainActor
public final class ChatThreadFollows: ObservableObject {
    public static let shared = ChatThreadFollows()

    /// `roomID|rootEventID` of every thread with notifications on.
    @Published public var followed: Set<String> = []
    /// The account's `followThread`: turns a thread's notifications on (`true`) or off. The
    /// answer comes back in `followed`. Nil while no account is signed in.
    public var set: ((_ roomID: String, _ rootEventID: String, _ on: Bool) -> Void)? {
        guard let host = ChatKitAccount.host else { return nil }
        return { [weak host] roomID, rootEventID, on in
            host?.followThread(roomID: roomID, rootEventID: rootEventID, on: on)
        }
    }

    public func isFollowed(roomID: String, rootEventID: String) -> Bool {
        followed.contains("\(roomID)|\(rootEventID)")
    }
}
