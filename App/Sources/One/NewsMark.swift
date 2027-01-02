import IBChatKit
import SwiftUI

/// A room's long press, on its tile and in the Foyer: the room as read (all of it, its threads
/// too, C38) or as unread (C40), Stumm / Normal / Folgen (ChatSteps), and "Alles gelesen" for every
/// room (C39).
struct RoomMarkMenu: View {
    let roomID: String
    let mark: ChatNews.Mark
    /// Something is new in this room or another one.
    let anyNews: Bool
    let setMark: (_ unread: Bool) -> Void
    let readAll: () -> Void
    @ObservedObject private var steps = ChatSteps.shared

    init(roomID: String, mark: ChatNews.Mark, anyNews: Bool, setMark: @escaping (_ unread: Bool) -> Void, readAll: @escaping () -> Void) {
        self.roomID = roomID
        self.mark = mark
        self.anyNews = anyNews
        self.setMark = setMark
        self.readAll = readAll
    }

    var body: some View {
        if mark == .none {
            Button { setMark(true) } label: { Label("Als ungelesen markieren", systemImage: "envelope.badge") }
        } else {
            Button { setMark(false) } label: { Label("Als gelesen markieren", systemImage: "envelope.open") }
        }
        if steps.actions != nil {
            ChatStepPicker(step: steps.room(roomID)) { steps.choose($0, roomID: roomID) }
        }
        if anyNews {
            Section { Button(action: readAll) { Label("Alles gelesen", systemImage: "checkmark.circle") } }
        }
    }
}

extension RoomSummary {
    /// The room's mark. Until the server has answered for it, the SDK's counts say what they can:
    /// they know the room's own posts, not its threads'.
    @MainActor
    static func mark(_ id: String, _ summary: RoomSummary?, news: ChatNewsStore = .shared) -> ChatNews.Mark {
        news.mark(roomID: id) ?? fallback(summary)
    }

    static func fallback(_ summary: RoomSummary?) -> ChatNews.Mark {
        guard let summary else { return .none }
        if summary.unreadMentions > 0 { return .mentions(summary.unreadMentions) }
        return summary.unreadMessages > 0 || summary.isMarkedUnread ? .dot : .none
    }
}
