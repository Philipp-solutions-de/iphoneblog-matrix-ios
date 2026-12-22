import SwiftUI

/// "Kontaktdaten von anderen empfangen" (GDPR audit, #217; server infra#136): a #one member turns
/// off receiving contact details from other members. Reads `receive` from the share GET and
/// writes it with PUT; a failed PUT puts the switch back and says so. Same switch as the web chat.
@MainActor
final class ReceiveContactsModel: ObservableObject {
    /// The server's value; nil until the GET answered.
    @Published private(set) var receive: Bool?
    /// Only #one members send and receive contact details.
    @Published private(set) var isMember = false
    @Published private(set) var saving = false
    @Published private(set) var error: String?

    static let loadFailed = "Die Einstellung lädt gerade nicht. Versuch es später noch einmal."
    static let saveFailed = "Die Einstellung ließ sich gerade nicht speichern. Versuch es später noch einmal."

    private let load: () async throws -> ContactShare.Offer
    private let save: (Bool) async throws -> Bool

    init(load: @escaping () async throws -> ContactShare.Offer, save: @escaping (Bool) async throws -> Bool) {
        self.load = load
        self.save = save
    }

    convenience init(session: ChatSession) {
        self.init(load: { try await ContactShare(session: session).offer() },
                  save: { try await ContactShare(session: session).setReceive($0) })
    }

    func refresh() async {
        do {
            let offer = try await load()
            isMember = offer.member
            receive = offer.receive
            error = nil
        } catch ContactShare.Failure.notMember {
            isMember = false
        } catch {
            // Members only see the failure: a non-member's GET answers 403 above.
            self.error = Self.loadFailed
        }
    }

    /// The switch moves at once; the server's answer decides where it stays.
    func set(_ on: Bool) async {
        guard let before = receive, !saving, on != before else { return }
        receive = on
        saving = true
        error = nil
        do {
            receive = try await save(on)
        } catch {
            receive = before
            self.error = Self.saveFailed
        }
        saving = false
    }
}

/// Ich › Privatsphäre › Kontaktdaten.
struct ReceiveContactsRows: View {
    @StateObject private var model: ReceiveContactsModel

    init(session: ChatSession) {
        _model = StateObject(wrappedValue: ReceiveContactsModel(session: session))
    }

    var body: some View {
        // A stack, not a Group: an empty Group has no view to run the task on.
        VStack(spacing: 0) {
            if model.isMember || model.error == ReceiveContactsModel.loadFailed {
                GroupHeader("Kontaktdaten")
                SettingsGroup {
                    SettingsRow(label: "Kontaktdaten von anderen empfangen") {
                        Toggle("Kontaktdaten von anderen empfangen", isOn: Binding(
                            get: { model.receive ?? false },
                            set: { on in Task { await model.set(on) } }))
                            .labelsHidden()
                            .accessibilityIdentifier("me.receiveContacts")
                    }
                }
                .tint(Theme.tealBright)
                .disabled(model.receive == nil || model.saving)
                if let error = model.error {
                    note(error, color: .red).accessibilityIdentifier("me.receiveContacts.error")
                }
                note("Hier stellst du nur ein, ob andere #one-Mitglieder dir ihre E-Mail-Adresse oder Telefonnummer per E-Mail schicken können. "
                     + "Deine eigenen Kontaktdaten teilst du über die Person: auf ihren Namen tippen, dann „Kontaktdaten an … senden“. Gilt auch im Web-Chat.")
            }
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
