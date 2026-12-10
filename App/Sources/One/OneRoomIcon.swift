import SwiftUI
import UIKit

/// The icon per #one room, shared by the hub's tiles, the room bar's pills and the Foyer. The same
/// set as the web chat (Lucide, chat-web#122): #allgemein `messages-square`, #entertainment `smile`
/// (outlined), #market `tag`, #software `cube`, #bugs `bug`, #releases `save` (a floppy disk).
/// Any other room, or a name we have no symbol for, gets a plain number sign.
enum OneRoomIcon {
    static func symbol(forRoom name: String) -> String {
        switch name.lowercased() {
        case "allgemein": return "bubble.left.and.bubble.right"
        case "entertainment": return "room.entertainment"
        case "market": return "tag"
        // The cube, as the Foyer shows it, in every view (Thorsten, 2026-12-10).
        case "software": return "cube"
        case "bugs": return "ladybug"
        case "releases": return "room.releases"
        default: return "number"
        }
    }

    /// Our own symbols in Assets.xcassets, which weigh and scale like SF Symbols, made from the
    /// web chat's Lucide icons (design/icons, ISC): "room.releases", the "save" floppy disk, which
    /// SF Symbols lacks, and "room.entertainment", the outlined "smile" (the system's face.smiling
    /// showed filled in dark mode).
    static let custom: Set<String> = ["room.releases", "room.entertainment"]

    /// The symbol drawn: an asset for our own, else the system's; the number sign for a name
    /// neither knows, never an empty frame.
    static func image(_ symbol: String) -> Image {
        if custom.contains(symbol) { return UIImage(named: symbol) != nil ? Image(symbol) : Image(systemName: "number") }
        return UIImage(systemName: symbol) != nil ? Image(systemName: symbol) : Image(systemName: "number")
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
