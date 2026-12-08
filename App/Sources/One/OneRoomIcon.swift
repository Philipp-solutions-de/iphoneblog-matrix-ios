import Foundation

/// Philip's icon per #one room (SF Symbols), shared by the hub's tiles and the room bar's pills.
/// A room he named none for gets a plain number sign.
enum OneRoomIcon {
    static func symbol(forRoom name: String) -> String {
        switch name.lowercased() {
        case "allgemein": return "bubble.left.and.bubble.right"
        case "entertainment": return "face.smiling"
        case "market": return "tag"
        case "software": return "apps.iphone"
        case "bugs": return "ladybug"
        case "releases": return "shippingbox"
        default: return "number"
        }
    }
}

/// Which #one rooms the room bar above a room offers (Thorsten, 2026-12-06): not #bugs, which the
/// live app will not have, and not #releases, which opens only from its tile on the #one hub.
enum OneRoomBar {
    private static let hidden: Set<String> = ["bugs", "releases"]

    static func shows(_ room: ChatSession.OneRoom) -> Bool {
        !hidden.contains(room.name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "#")))
    }
}
