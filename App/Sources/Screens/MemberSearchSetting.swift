import SwiftUI

/// "In der Mitgliedersuche erscheinen" (hub#206), kept in the account's data and on until the
/// member turns it off. The chat server reads it and leaves the member out of the answers, so it
/// holds in every client.
@MainActor
final class MemberSearchSetting: ObservableObject {
    static let type = "de.iphoneblog.member_search"

    /// nil until the server answered.
    @Published private(set) var listed: Bool?
    @Published private(set) var saving = false
    @Published private(set) var error: String?

    /// The entry's content; empty when the account has none.
    private let load: () async throws -> [String: Any]
    private let save: ([String: Any]) async throws -> Void

    init(load: @escaping () async throws -> [String: Any], save: @escaping ([String: Any]) async throws -> Void) {
        self.load = load
        self.save = save
    }

    convenience init(session: ChatSession) {
        let path = "/_matrix/client/v3/user/\(MatrixREST.segment(session.userID))/account_data/\(Self.type)"
        self.init(load: {
            let (data, status) = try await session.call("GET", path)
            if status == 404 { return [:] }
            guard status == 200, let content = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw URLError(.badServerResponse) }
            return content
        }, save: { content in
            let (_, status) = try await session.call("PUT", path, body: try JSONSerialization.data(withJSONObject: content))
            guard status == 200 else { throw URLError(.badServerResponse) }
        })
    }

    /// As the server reads it: no entry or no `listed` is on, anything but true and false is off.
    static func isListed(_ content: [String: Any]) -> Bool {
        guard let value = content["listed"] else { return true }
        return (value as? NSNumber).map { $0 === kCFBooleanTrue } ?? false
    }

    func refresh() async {
        do {
            listed = Self.isListed(try await load())
            error = nil
        } catch {
            self.error = ReceiveContactsModel.loadFailed
        }
    }

    /// The switch moves at once and goes back when the server did not take it.
    func set(_ on: Bool) async {
        guard let before = listed, !saving, on != before else { return }
        listed = on
        saving = true
        error = nil
        do {
            var content = try await load()
            content["listed"] = on
            try await save(content)
        } catch {
            listed = before
            self.error = ReceiveContactsModel.saveFailed
        }
        saving = false
    }
}

/// Ich › Privatsphäre › Mitgliedersuche, for #one members (only they are in it), where the server heeds it.
struct MemberSearchRows: View {
    @StateObject private var model: MemberSearchSetting

    init(session: ChatSession) {
        _model = StateObject(wrappedValue: MemberSearchSetting(session: session))
    }

    var body: some View {
        VStack(spacing: 0) {
            GroupHeader("Mitgliedersuche")
            SettingsGroup {
                SettingsRow(label: "In der Mitgliedersuche erscheinen") {
                    Toggle("In der Mitgliedersuche erscheinen", isOn: Binding(
                        get: { model.listed ?? true },
                        set: { on in Task { await model.set(on) } }))
                        .labelsHidden()
                        .accessibilityIdentifier("me.memberSearch")
                }
            }
            .tint(Theme.tealBright)
            .disabled(model.listed == nil || model.saving)
            if let error = model.error {
                note(error, color: .red).accessibilityIdentifier("me.memberSearch.error")
            }
            note("Ist der Schalter aus, erscheinst du nicht in der Suche nach Mitgliedern. In den Räumen, bei ＠ und mit deinen Nachrichten "
                 + "bleibst du sichtbar. Gilt auch im Web-Chat.")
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
