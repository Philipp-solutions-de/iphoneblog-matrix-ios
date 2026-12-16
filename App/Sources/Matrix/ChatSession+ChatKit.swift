//
// The account's answers to the conversation views about thread names, marks and notifications
// (ChatHost, ios#401). Before, the views reached these through closures that three places set on
// ChatKit's singletons; now ChatKit asks its one host, and the sign-out drops it.

import Foundation

extension ChatSession {
    func loadThreadName(roomID: String, rootEventID: String) {
        Task { @MainActor in await threadNames.load(roomID: roomID, rootEventID: rootEventID) }
    }

    func mayRenameThread(roomID: String, rootEventID: String) async -> Bool {
        await threadNames.mayRename(roomID: roomID, rootEventID: rootEventID)
    }

    func renameThread(roomID: String, rootEventID: String, to name: String) async throws {
        try await threadNames.rename(roomID: roomID, rootEventID: rootEventID, to: name)
    }

    func markThread(roomID: String, rootEventID: String, marked: Bool) {
        Task { @MainActor in await threadMarks.set(roomID: roomID, root: rootEventID, marked: marked) }
    }

    func refreshThreadMarks() {
        Task { @MainActor in threadMarks.reload() }
    }

    func followThread(roomID: String, rootEventID: String, on: Bool) {
        notificationPrefs.setFollowing(on, roomID: roomID, rootEventID: rootEventID)
    }
}
