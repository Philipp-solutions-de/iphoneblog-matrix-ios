import SwiftUI

/// The unread badge of the room bar's open pill (#390). The hub's tiles and the Foyer's rows draw
/// design C3's marks instead (`OneRooms.mark`, `FoyerRoomRow`, ios#460): the red dot, or the red
/// bubble with the count of mentions. The counts come from the caller: the badge only draws them.
struct RoomBadge: View {
    enum Look: Equatable {
        /// The room bar's open pill: "@" and the count on white.
        case pill
    }

    let count: Int
    let mention: Bool
    let look: Look

    /// Whether the pill shows a badge at all: only for unread messages.
    static func shows(count: Int, mention: Bool, look: Look) -> Bool { count > 0 }

    /// The text the badge reads.
    static func text(count: Int, mention: Bool, look: Look) -> String {
        (mention ? "@" : "") + capped(count)
    }

    /// A count, 99+ as the cap.
    static func capped(_ count: Int) -> String { count > 99 ? "99+" : "\(count)" }

    var body: some View {
        HStack(spacing: 2) {
            if mention { Text("@") }
            Text(Self.capped(count))
        }
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(Theme.roomPillOpen)
        .padding(.horizontal, 6)
        .frame(minWidth: 20, minHeight: 20)
        .background(Color.white, in: Capsule())
    }
}
