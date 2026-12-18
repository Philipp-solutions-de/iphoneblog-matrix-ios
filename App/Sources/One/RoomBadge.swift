import SwiftUI

/// The unread badge of a #one room: one view for the room bar's open pill, the hub's tiles and
/// the Foyer's rows (#390). Each place keeps the look it had (`Look`); one look for all of them
/// is #460's question. The counts come from the caller: the badge only draws them.
struct RoomBadge: View {
    enum Look: Equatable {
        /// The room bar's open pill: "@" and the count on white.
        case pill
        /// A hub tile: "@" and the count on the #one red.
        case tile
        /// A Foyer row: "@" alone for a mention, else the count on teal; inverted on the open row.
        case foyer(chosen: Bool)
    }

    let count: Int
    let mention: Bool
    let look: Look

    /// Whether the place shows a badge at all: the pill and the tiles for unread messages, the
    /// Foyer also for a mention alone.
    static func shows(count: Int, mention: Bool, look: Look) -> Bool {
        if case .foyer = look { return mention || count > 0 }
        return count > 0
    }

    /// The text the badge reads.
    static func text(count: Int, mention: Bool, look: Look) -> String {
        if case .foyer = look { return mention ? "@" : capped(count) }
        return (mention ? "@" : "") + capped(count)
    }

    /// A count, 99+ as the cap.
    static func capped(_ count: Int) -> String { count > 99 ? "99+" : "\(count)" }

    var body: some View {
        switch look {
        case .pill:
            HStack(spacing: 2) {
                if mention { Text("@") }
                Text(Self.capped(count))
            }
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Theme.roomPillOpen)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(Color.white, in: Capsule())
        case .tile:
            Text(Self.text(count: count, mention: mention, look: look))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .frame(minWidth: 22, minHeight: 22)
                .background(Theme.oneAccent, in: Capsule())
        case .foyer(let chosen) where mention:
            Text("@").font(.subheadline.weight(.bold)).foregroundStyle(chosen ? .white : Theme.teal)
        case .foyer(let chosen):
            // A count in a round badge, as Mail and Messages mark unread.
            Text(Self.capped(count))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(chosen ? Theme.teal : .white)
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 20)
                .background(chosen ? Color.white : Theme.teal, in: Capsule())
        }
    }
}
