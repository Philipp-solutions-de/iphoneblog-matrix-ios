import Foundation

/// How a person shows in text: never with the server part of their ID (#356, #443). The app,
/// ChatKit and the notification extension each compile this file, so it is pure Foundation.
/// Links and `m.mentions` keep the full ID; this is only what a reader sees.
nonisolated enum UserIDText {
    /// "anna" for "@anna:iphoneblog.de".
    static func localpart(_ userID: String) -> String {
        let id = userID.drop(while: isAt)
        return String(id.prefix { $0 != ":" })
    }

    /// "@anna" for "@anna:iphoneblog.de".
    static func shownID(_ userID: String) -> String {
        "@" + localpart(userID)
    }

    /// The display name, or "@anna" when there is none or it is itself a full ID.
    static func name(_ displayName: String?, userID: String) -> String {
        guard let displayName, !displayName.trimmingCharacters(in: .whitespaces).isEmpty else { return shownID(userID) }
        return isFullID(displayName) ? shownID(displayName) : displayName
    }

    /// A mention: "@Name" with one at sign, whatever the name starts with.
    static func mention(_ displayName: String?, userID: String) -> String {
        "@" + name(displayName, userID: userID).drop(while: isAt)
    }

    /// Element X adds the full ID to a name two people share; we add "@anna". nil without a name,
    /// as upstream, so the caller's own fallback applies.
    static func disambiguated(_ displayName: String?, userID: String, ambiguous: Bool) -> String? {
        guard let displayName else { return nil }
        let shown = name(displayName, userID: userID)
        return ambiguous && shown != shownID(userID) ? "\(shown) (\(shownID(userID)))" : shown
    }

    /// Full IDs written out in a text ("@anna:iphoneblog.de schau mal") as "@anna". IDs inside a
    /// URL and mail addresses stay as they are.
    static func shortening(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<![\w/.@＠])[@＠]+([A-Za-z0-9._=+\-/]+):"# + server,
                                  with: "@$1", options: .regularExpression)
    }

    private static let server = #"(?:(?:[A-Za-z0-9\-]+\.)+[A-Za-z]{2,}|localhost|\d{1,3}(?:\.\d{1,3}){3})(?::\d+)?"#

    private static func isFullID(_ text: String) -> Bool {
        text.range(of: #"^[@＠]+[A-Za-z0-9._=+\-/]+:[A-Za-z0-9.\-]+(:\d+)?$"#, options: .regularExpression) != nil
    }

    private static func isAt(_ character: Character) -> Bool {
        character == "@" || character == "＠"
    }
}
