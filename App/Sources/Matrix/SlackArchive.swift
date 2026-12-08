import Foundation

/// Imported archive rooms: frozen, read-only rooms in their own space, each marked by the state
/// event `de.iphoneblog.archive` (state key ""). A room is one when that state exists and says
/// `frozen: true`; the decision never looks at user IDs or names. They leave the #one room
/// list and show in their own section "Slack-Archiv" below it, in the space's child order.
enum SlackArchive {
    /// The marker's event type, in the space and in every archive room.
    static let markerType = "de.iphoneblog.archive"
    /// The section's heading.
    static let sectionTitle = "Slack-Archiv"

    struct Room: Identifiable, Equatable, Codable {
        let id: String
        var name: String
        /// The marker's label; "" when it has none (the banner then says the fallback).
        var label: String
    }

    /// The marker's content as the server writes it; only `frozen` and `label` matter here.
    private struct Marker: Decodable {
        let frozen: Bool?
        let label: String?
    }

    /// The label (or "") when `content` is a frozen archive's marker, else nil. A missing
    /// marker, `frozen` false or missing, or content that is not JSON: not an archive room.
    static func label(fromMarker content: Data) -> String? {
        guard let marker = try? JSONDecoder().decode(Marker.self, from: content), marker.frozen == true else { return nil }
        return marker.label ?? ""
    }

    /// The archive's own alias on this account's server: `#slack-archiv:<server>`.
    static func spaceAlias(userID: String) -> String {
        "#slack-archiv:" + (userID.split(separator: ":", maxSplits: 1).last.map(String.init) ?? "")
    }

    /// The rooms in the space's child order; rooms the space does not list (or a space that could
    /// not be read) follow, by name.
    static func ordered(_ rooms: [Room], spaceOrder: [String]) -> [Room] {
        let index = Dictionary(spaceOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return rooms.sorted { lhs, rhs in
            switch (index[lhs.id], index[rhs.id]) {
            case let (left?, right?): return left < right
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil):
                let order = lhs.name.localizedStandardCompare(rhs.name)
                return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
            }
        }
    }

    /// The path of a room's marker, for GET.
    static func markerPath(roomID: String) -> String? {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#&=+"))
        guard let room = roomID.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return "/_matrix/client/v3/rooms/\(room)/state/\(markerType)/"
    }
}
