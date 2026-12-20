import Foundation

/// Whether the member has seen the rules for #one (ios#292, ios#491): "Verstanden" on the card in
/// the app, or a first post. Kept in the app group, so the app and the share extension ask the
/// same question; the app kept it in its own defaults before 1.1, and that answer still counts.
enum RulesAgreement {
    static let key = "rulesNoticeShown"

    static let title = "Regeln für #one"
    static let text = "Mit deinem ersten Beitrag stimmst du den Regeln zu: keine Beleidigungen, keine Hetze, keine Werbung, nichts Rechtswidriges. Beiträge und Personen kannst du melden und blockieren."

    static var defaults: UserDefaults? { UserDefaults(suiteName: Brand.appGroupID) }

    static func shown(group: UserDefaults? = defaults, legacy: UserDefaults = .standard) -> Bool {
        group?.bool(forKey: key) == true || legacy.bool(forKey: key)
    }

    /// The app's answer from before 1.1 into the group, where the share extension reads it.
    static func carryOver(group: UserDefaults? = defaults, legacy: UserDefaults = .standard) {
        if legacy.bool(forKey: key), group?.bool(forKey: key) != true { markShown(group: group) }
    }

    static func markShown(group: UserDefaults? = defaults) {
        group?.set(true, forKey: key)
    }
}
