import Foundation

/// Philip's icon per #one room (SF Symbols), shared by the hub's tiles and the room bar's pills.
/// A room he named none for gets a plain number sign.
enum OneRoomIcon {
    static func symbol(forRoom name: String) -> String {
        switch name.lowercased() {
        case "allgemein": return "bubble.left.and.bubble.right"
        case "entertainment": return "face.smiling"
        case "market": return "tag"
        case "bugs": return "ladybug"
        case "releases": return "shippingbox"
        default: return "number"
        }
    }
}
