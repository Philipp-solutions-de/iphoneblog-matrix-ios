import Foundation

/// The account's `de.iphoneblog.push_defaults` entry: which one-time push steps this account has
/// had (`messages_quiet`, and the keys of later steps beside it). The web chat reads and writes the
/// same entry, so a write keeps every key already in it.
enum PushDefaults {
    static let type = "de.iphoneblog.push_defaults"

    /// What a read found. Only the server's "not found" counts as missing: a network error or a
    /// timeout said nothing, and a start with a bad connection set the defaults again and wrote
    /// the entry back with only its first key (ios#565).
    enum Read: Equatable {
        case missing
        case present([String: Int])
        case unknown
    }

    /// The account data's path for this account.
    static func path(userID: String) -> String {
        "/_matrix/client/v3/user/\(MatrixREST.segment(userID))/account_data/\(type)"
    }

    static func read(_ get: () async throws -> Data) async -> Read {
        do {
            let data = try await get()
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            return .present(object.compactMapValues { ($0 as? NSNumber)?.intValue ?? (($0 as? Bool).map { $0 ? 1 : 0 }) })
        } catch where MatrixREST.status(of: error) == 404 {
            return .missing
        } catch {
            return .unknown
        }
    }

    /// The entry with `key` added, every key already there kept. JSON true for `messages_quiet`,
    /// as the first version wrote it; numbers for the rest.
    static func body(_ existing: [String: Int], adding key: String) -> Data {
        var entry: [String: Any] = existing.mapValues { $0 }
        if key == "messages_quiet" || existing["messages_quiet"] != nil { entry["messages_quiet"] = true }
        if key != "messages_quiet" { entry[key] = 1 }
        return (try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}
