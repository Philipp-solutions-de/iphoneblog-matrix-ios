import Foundation
import os
import Security

/// The phone number and the other email address of the last "Kontaktdaten senden", filled in next
/// time (hub#163). Per account, in this device's keychain only: never in iCloud or a backup, and
/// deleted when the account signs out or is deleted (AppModel.forgetAccount).
struct RememberedContacts {
    struct Values: Codable, Equatable {
        var phone: String?
        /// Another address than the account's.
        var email: String?
    }

    var service = Brand.bundleID + ".contact-share"
    var accessGroup: String? = Self.privateGroup

    /// Readable while the device is unlocked, and never moved to another one.
    static let accessibility = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

    /// A keychain group only the app's entitlements name (project.yml): the share and
    /// notification extensions read the session's group and have no use for a phone number.
    /// Nil in builds signed without a team, as `SharedStorage.keychainAccessGroup`.
    private static var privateGroup: String? { SharedStorage.keychainAccessGroup.map { $0 + ".private" } }

    private static let log = Logger(subsystem: Brand.bundleID, category: "contact-share")

    /// What no longer passes the check is left out.
    @MainActor
    func load(for userID: String) -> Values {
        var query = query(userID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              var values = try? JSONDecoder().decode(Values.self, from: data) else { return Values() }
        if let phone = values.phone, !ContactShare.isPhoneNumber(phone) { values.phone = nil }
        if let email = values.email, !ContactShare.isEmailAddress(email) { values.email = nil }
        return values
    }

    /// After a share went out. Where there was a choice of address (`offer`), one with the
    /// account's own forgets the other; what was not shared stays.
    @MainActor
    func remember(_ sent: ContactShare.Request, offer: ContactShare.Offer?, for userID: String) {
        var values = load(for: userID)
        if let phone = sent.phone { values.phone = phone }
        if offer?.customEmail == true, sent.fields.contains(.email) { values.email = sent.email }
        save(values, for: userID)
    }

    func forget(userID: String) {
        SecItemDelete(query(userID) as CFDictionary)
    }

    private func save(_ values: Values, for userID: String) {
        forget(userID: userID)
        guard values != Values(), let data = try? JSONEncoder().encode(values) else { return }
        var item = query(userID)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = Self.accessibility
        let status = SecItemAdd(item as CFDictionary, nil)
        // Typed again next time; the log names no value.
        if status != errSecSuccess { Self.log.error("could not remember the contact details: \(status)") }
    }

    private func query(_ userID: String) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: userID,
                                    kSecAttrSynchronizable as String: false]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }
}
