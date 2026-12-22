import SwiftUI

/// The unread badge of the room bar's open pill (#390). The hub's tiles and the Foyer's rows draw
/// design C3's marks instead (`OneRooms.mark`, `FoyerRoomRow`, ios#460): the red dot, or the red
/// bubble with the count of mentions. The counts come from the caller: the badge only draws them.
struct RoomBadge: View {
    enum Look: Equatable {
        /// The room bar's open pill: "@" and the count on white; "@" alone for a mention with no
        /// unread room message (a mention in a thread, which never counts for the room, hub#148).
        case pill
    }

    let count: Int
    let mention: Bool
    let look: Look

    /// Whether a room has news for its pill: unread messages or a mention, as its hub tile.
    static func shows(count: Int, mention: Bool, look: Look) -> Bool { count > 0 || mention }

    /// The text the badge reads.
    static func text(count: Int, mention: Bool, look: Look) -> String {
        (mention ? "@" : "") + (count > 0 ? capped(count) : "")
    }

    /// What VoiceOver reads for a room's pill: "software, 3 ungelesen, Erwähnung".
    static func spoken(name: String, count: Int, mention: Bool) -> String {
        name + (count > 0 ? ", \(count) ungelesen" : "") + (mention ? ", Erwähnung" : "")
    }

    /// A count, 99+ as the cap.
    static func capped(_ count: Int) -> String { count > 99 ? "99+" : "\(count)" }

    var body: some View {
        HStack(spacing: 2) {
            if mention { Text("@") }
            if count > 0 { Text(Self.capped(count)) }
        }
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(Theme.roomPillOpen)
        .padding(.horizontal, 6)
        .frame(minWidth: 20, minHeight: 20)
        .background(Color.white, in: Capsule())
    }
}
