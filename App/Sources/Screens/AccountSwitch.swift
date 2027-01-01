import SwiftUI

/// A switch kept in the account's data and on until the member turns it off, such as "In der Mitgliedersuche
/// erscheinen" (hub#206). The server reads it and answers accordingly, so it holds in every client.
@MainActor
final class AccountSwitch: ObservableObject {
    /// The account data entry and the field in it.
    struct Entry: Sendable {
        let type: String, key: String
        static let memberSearch = Entry(type: "de.iphoneblog.member_search", key: "listed")
        static let personPosts = Entry(type: "de.iphoneblog.profile_posts", key: "show")
    }

    /// nil until the server answered.
    @Published private(set) var isOn: Bool?
    @Published private(set) var saving = false
    @Published private(set) var error: String?

    private let key: String
    /// The entry's content; empty when the account has none.
    private let load: () async throws -> [String: Any]
    private let save: ([String: Any]) async throws -> Void

    init(key: String, load: @escaping () async throws -> [String: Any], save: @escaping ([String: Any]) async throws -> Void) {
        self.key = key
        self.load = load
        self.save = save
    }

    convenience init(_ entry: Entry, session: ChatSession) {
        let path = "/_matrix/client/v3/user/\(MatrixREST.segment(session.userID))/account_data/\(entry.type)"
        self.init(key: entry.key, load: {
            let (data, status) = try await session.call("GET", path)
            if status == 404 { return [:] }
            guard status == 200, let content = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw URLError(.badServerResponse) }
            return content
        }, save: { content in
            let (_, status) = try await session.call("PUT", path, body: try JSONSerialization.data(withJSONObject: content))
            guard status == 200 else { throw URLError(.badServerResponse) }
        })
    }

    /// As the server reads it: no entry or no field is on, anything but true and false is off.
    static func isOn(_ content: [String: Any], _ key: String) -> Bool {
        guard let value = content[key] else { return true }
        return (value as? NSNumber).map { $0 === kCFBooleanTrue } ?? false
    }

    func refresh() async {
        do {
            isOn = Self.isOn(try await load(), key)
            error = nil
        } catch {
            self.error = ReceiveContactsModel.loadFailed
        }
    }

    /// The switch moves at once and goes back when the server did not take it.
    func set(_ on: Bool) async {
        guard let before = isOn, !saving, on != before else { return }
        isOn = on
        saving = true
        error = nil
        do {
            var content = try await load()
            content[key] = on
            try await save(content)
        } catch {
            isOn = before
            self.error = ReceiveContactsModel.saveFailed
        }
        saving = false
    }
}

/// One such switch under Ich › Privatsphäre, with its heading and what it does. Shown only where the server
/// heeds it.
struct AccountSwitchRows: View {
    private let title: String, label: String, explanation: String, identifier: String
    @StateObject private var model: AccountSwitch

    /// Ich › Privatsphäre › Mitgliedersuche, for #one members (only they are in it).
    static func memberSearch(_ session: ChatSession) -> Self {
        Self(title: "Mitgliedersuche", label: "In der Mitgliedersuche erscheinen",
             explanation: "Ist der Schalter aus, erscheinst du nicht in der Suche nach Mitgliedern. In den Räumen, bei ＠ und mit deinen "
                 + "Nachrichten bleibst du sichtbar. Gilt auch im Web-Chat.",
             identifier: "me.memberSearch", entry: .memberSearch, session: session)
    }

    /// Ich › Privatsphäre › Beiträge im Profil (hub#236). It promises our list and nothing more.
    static func personPosts(_ session: ChatSession) -> Self {
        Self(title: "Beiträge im Profil", label: "Meine Beiträge im Profil zeigen",
             explanation: "Andere #one-Mitglieder finden in deinem Profil eine Liste deiner Beiträge: aus Räumen, in denen ihr beide seid, "
                 + "und deine Kommentare unter Artikeln. Ausgeschaltet ist die Liste leer. In den Räumen und in der Suche bleiben deine "
                 + "Beiträge. Gilt auch im Web-Chat.",
             identifier: "me.personPosts", entry: .personPosts, session: session)
    }

    private init(title: String, label: String, explanation: String, identifier: String, entry: AccountSwitch.Entry, session: ChatSession) {
        self.title = title
        self.label = label
        self.explanation = explanation
        self.identifier = identifier
        _model = StateObject(wrappedValue: AccountSwitch(entry, session: session))
    }

    var body: some View {
        VStack(spacing: 0) {
            GroupHeader(title)
            SettingsGroup {
                SettingsRow(label: label) {
                    Toggle(label, isOn: Binding(get: { model.isOn ?? true }, set: { on in Task { await model.set(on) } }))
                        .labelsHidden()
                        .accessibilityIdentifier(identifier)
                }
            }
            .tint(Theme.tealBright)
            .disabled(model.isOn == nil || model.saving)
            if let error = model.error {
                note(error, color: .red).accessibilityIdentifier("\(identifier).error")
            }
            note(explanation)
        }
        .task { await model.refresh() }
    }

    private func note(_ text: String, color: Color = Theme.ink3) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(color)
            .padding(.horizontal, Theme.Space.page + 14)
            .padding(.top, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
