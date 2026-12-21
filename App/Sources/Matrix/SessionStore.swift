import Foundation
import MatrixRustSDK
import Security

/// The signed-in session, kept in the keychain. One account per install.
struct StoredSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var userID: String
    var deviceID: String
    var homeserverURL: String
    var oauthData: String?
    /// "native" or "none"; the SDK's enum is not Codable.
    var slidingSyncVersion: String
    /// The folder of this session's Matrix store.
    var storeID: String

    init(_ session: Session, storeID: String) {
        accessToken = session.accessToken
        refreshToken = session.refreshToken
        userID = session.userId
        deviceID = session.deviceId
        homeserverURL = session.homeserverUrl
        oauthData = session.oauthData
        // SDK 26.12 renamed `.native` to `.unstable` (the same endpoint) and added `.stable`. The
        // keychain keeps the old word, so a session written by either build reads in the other
        // (the app and the extension may run different builds for a moment after an update).
        switch session.slidingSyncVersion {
        case .unstable: slidingSyncVersion = "native"
        case .stable: slidingSyncVersion = "stable"
        case .none: slidingSyncVersion = "none"
        }
        self.storeID = storeID
    }

    var sdkSession: Session {
        Session(accessToken: accessToken,
                refreshToken: refreshToken,
                userId: userID,
                deviceId: deviceID,
                homeserverUrl: homeserverURL,
                oauthData: oauthData,
                slidingSyncVersion: Self.sdkVersion(slidingSyncVersion))
    }

    static func sdkVersion(_ stored: String) -> SlidingSyncVersion {
        switch stored {
        case "native": .unstable
        case "stable": .stable
        default: .none
        }
    }
}

/// Reads and writes the session in the keychain group the app and its extension share.
struct SessionStore {
    /// The app's bundle id in both the app and the extension, so both find the same item.
    var service = Brand.bundleID
    var account = "session"
    var accessGroup: String? = SharedStorage.keychainAccessGroup

    func load() -> StoredSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(StoredSession.self, from: data)
    }

    /// Device-bound accessibility: readable by the notification extension after first unlock,
    /// never exported in device backups or migrated to another device.
    static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    func save(_ session: StoredSession) throws {
        let data = try JSONEncoder().encode(session)
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: Self.accessibility,
        ]
        var status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        if status != errSecSuccess {
            if status != errSecItemNotFound {
                // Re-create if migrating an existing item from a different accessibility class.
                SecItemDelete(baseQuery as CFDictionary)
            }
            var add = baseQuery
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = Self.accessibility
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SessionStoreError.keychain(status) }
    }

    func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }
}

enum SessionStoreError: Error {
    case keychain(OSStatus)
    case noSession
}

/// Hands refreshed OAuth tokens from the SDK to the keychain.
final class KeychainSessionDelegate: ClientSessionDelegate, @unchecked Sendable {
    private let store: SessionStore
    private let storeID: String

    init(store: SessionStore, storeID: String) {
        self.store = store
        self.storeID = storeID
    }

    func retrieveSessionFromKeychain(userId: String) throws -> Session {
        guard let stored = store.load(), stored.userID == userId else { throw SessionStoreError.noSession }
        return stored.sdkSession
    }

    func saveSessionInKeychain(session: Session) {
        try? store.save(StoredSession(session, storeID: storeID))
        // The app's AuthGuard: errors from before this moment concern the old token.
        NotificationCenter.default.post(name: Self.didSave, object: nil)
    }

    static let didSave = Notification.Name("iphoneblog.sessionRefreshed")
}
