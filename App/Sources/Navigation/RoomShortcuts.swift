import UIKit

/// The #one rooms in the menu of a long press on the app icon (hub#99): a tap opens the room.
/// The rooms of the room bar, in its order, and only those this member may read; without #one
/// there are none. iOS keeps the list while the app is not running, so it is written after every
/// fresh look at the server, beside the share sheet's rooms (ShareTargets), and emptied on sign-out.
@MainActor
enum RoomShortcuts {
    /// iOS shows four at most.
    static let limit = 4
    private static var type: String { Brand.bundleID + ".room" }
    private static let roomKey = "room_id"

    static func update(_ rooms: [ChatSession.OneRoom]) {
        let items = items(for: rooms)
        if UIApplication.shared.shortcutItems ?? [] != items { UIApplication.shared.shortcutItems = items }
    }

    static func clear() {
        UIApplication.shared.shortcutItems = []
    }

    static func items(for rooms: [ChatSession.OneRoom]) -> [UIApplicationShortcutItem] {
        rooms
            .filter { !$0.locked && OneRoomBar.shows($0) && ChatSession.isReadableRoomName($0.name, id: $0.id) }
            .prefix(limit)
            .map { room in
                UIApplicationShortcutItem(type: type, localizedTitle: "#" + room.name, localizedSubtitle: nil,
                                          icon: icon(forRoom: room.name), userInfo: [roomKey: room.id as NSString])
            }
    }

    /// The room a tapped entry names, or nil for an entry that is not ours.
    static func roomID(of item: UIApplicationShortcutItem) -> String? {
        item.type == type ? item.userInfo?[roomKey] as? String : nil
    }

    private static func icon(forRoom name: String) -> UIApplicationShortcutIcon {
        let symbol = OneRoomIcon.symbol(forRoom: name)
        return OneRoomIcon.custom.contains(symbol) ? .init(templateImageName: symbol) : .init(systemImageName: symbol)
    }
}

/// Receives a tap on a room shortcut while the app runs. SwiftUI keeps the window and its scene;
/// it passes on to this class what it does not handle itself. A tap that starts the app arrives in
/// `AppDelegate.application(_:configurationForConnecting:options:)` instead.
final class ShortcutSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(PushCenter.shared.open(shortcut: shortcutItem))
    }
}
