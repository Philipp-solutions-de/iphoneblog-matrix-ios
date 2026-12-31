import Foundation

/// Where the app and its notification extension share data: the Matrix store lives in the
/// app group's container, the session in a keychain group both targets may read.
enum SharedStorage {
    /// The app group container, or the app's own folders where no group exists
    /// (unsigned test builds).
    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Brand.appGroupID)
    }

    /// `<TEAMID>.<bundle id>`, the keychain group in both targets' entitlements. Nil in builds
    /// signed without a team, where the default group is used instead.
    static var keychainAccessGroup: String? {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
              !prefix.isEmpty, !prefix.hasPrefix("$") else { return nil }
        return prefix + Brand.bundleID
    }

    /// The accounts the chat server lists as bots, as the app last fetched them. The extension
    /// reads them to write a bot's push without a sender line (Thorsten, 2026-11-30: a blog push
    /// showed "#Blog", "iPhoneBlog" and "@room …", too much above the title).
    static var bots: Set<String> {
        get { Set(UserDefaults(suiteName: Brand.appGroupID)?.stringArray(forKey: "bots") ?? []) }
        set { UserDefaults(suiteName: Brand.appGroupID)?.set(newValue.sorted(), forKey: "bots") }
    }

    /// Why the extension's last push fell back, with the time: "sdk: …" when the SDK path failed
    /// and the direct read stood in, "direct: …" when that failed too. Read it from a tester's
    /// device (Thorsten, 2026-12-01: "Neue Nachricht" with no text on the lock screen).
    static var lastPushProblem: String? {
        get { UserDefaults(suiteName: Brand.appGroupID)?.string(forKey: "lastPushProblem") }
        set { UserDefaults(suiteName: Brand.appGroupID)?.set(newValue, forKey: "lastPushProblem") }
    }

    /// The switch under Ich: whether this phone rings for what I follow (C101), each device its
    /// own; `ChatSteps.Settings.reportsFollowed` shows it. On until someone turns it off. The
    /// extension reads it (RingsOnce).
    static var reportsFollowed: Bool {
        get { UserDefaults(suiteName: Brand.appGroupID)?.object(forKey: "reportsFollowed") as? Bool ?? true }
        set { UserDefaults(suiteName: Brand.appGroupID)?.set(newValue, forKey: "reportsFollowed") }
    }

    /// The rooms that are conversations of two (hub#234), as the app last knew them. The extension
    /// reads them for the switch above, the app for its receipts (ReceiptRule).
    static var conversations: Set<String> {
        get { Set(UserDefaults(suiteName: Brand.appGroupID)?.stringArray(forKey: "conversations") ?? []) }
        set { UserDefaults(suiteName: Brand.appGroupID)?.set(newValue.sorted(), forKey: "conversations") }
    }

    /// What the server counts and the app does not: the unread messages of people blocked since, as the
    /// app last knew it. The extension takes it off a push's number (PushBadge, ios#624).
    static var blockedUnread: Int {
        get { UserDefaults(suiteName: Brand.appGroupID)?.integer(forKey: "blockedUnread") ?? 0 }
        set { UserDefaults(suiteName: Brand.appGroupID)?.set(newValue, forKey: "blockedUnread") }
    }

    /// The rooms many read, #one's and the Blog's, as the app last knew them: only there a receipt is
    /// a public one (ReceiptRule).
    static var sharedRooms: Set<String> {
        get { Set(UserDefaults(suiteName: Brand.appGroupID)?.stringArray(forKey: "sharedRooms") ?? []) }
        set { UserDefaults(suiteName: Brand.appGroupID)?.set(newValue.sorted(), forKey: "sharedRooms") }
    }

    /// Whether what the reader follows there rings on this phone: the switch, which leaves
    /// conversations alone (hub#234).
    static func reportsFollowed(in roomID: String) -> Bool {
        reportsFollowed || conversations.contains(roomID)
    }
}
