import Foundation

/// Which #one rooms each list shows: one rule for the hub's tiles (the iPhone's hub and the
/// iPad's Mediathek), the Foyer's rows and the room bar's pills (#390). Before, each list had its
/// own, and the iPad could show other rooms than the iPhone.
enum OneRoomList {
    enum Place {
        /// The hub's room tiles, on the iPhone's hub and in the iPad's Mediathek.
        case tiles
        /// The rows in the Foyer's sidebar (iPad).
        case foyer
        /// The pills of the room bar above an open room (iPhone).
        case bar
    }

    /// The rooms `place` lists, in #one's order. The tiles and the Foyer list every room the
    /// server lists, locked ones too, as the iPhone always did (Thorsten, 2026-12-15: "show locked
    /// rooms on both sizes"); the Foyer used to leave them out. The room bar leaves out only the
    /// rooms it never offers (`OneRoomBar`).
    static func rooms(_ all: [ChatSession.OneRoom], in place: Place) -> [ChatSession.OneRoom] {
        switch place {
        case .tiles, .foyer: return all
        case .bar: return all.filter(OneRoomBar.shows)
        }
    }
}
