import Foundation

// MARK: - The hidden list, for the steps
//
// A thread on Stumm is its entry in `de.iphoneblog.hidden_threads`, today's "Ausgeblendet", and
// it loses its pin (contract "Stumm / Normal / Folgen", section 2; the pin is ChatSteps.choose's).
// The app's step model reads and writes the hidden list through these few public calls.

public extension ChatThreadHidden {
    /// `roomID|rootEventID` of every hidden thread, as last read.
    var hiddenKeys: Set<String> {
        Set(list.entries.map { "\($0.roomID)|\($0.rootEventID)" })
    }

    /// Reads the newest copy.
    func reload() async { await load() }

    /// Into the list or out of it; true when the server took it, or nothing had to change.
    func setHidden(_ hidden: Bool, roomID: String, rootEventID: String) async -> Bool {
        await set(hidden, roomID: roomID, rootEventID: rootEventID)
        return isHidden(roomID: roomID, rootEventID: rootEventID) == hidden
    }
}
