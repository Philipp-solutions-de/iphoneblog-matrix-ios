import SwiftUI

/// Ich › Privatsphäre, for App Review 1.2: the blocked list and the moderation contact.
struct MeModerationRows: View {
    let session: ChatSession
    @State private var showBlocked = false

    var body: some View {
        SettingsGroup {
            LinkRow(label: "Blockiert") { showBlocked = true }
                .accessibilityIdentifier("me.blocked")
            if let address = Moderation.contactAddress, let url = URL(string: "mailto:\(address)") {
                LinkRow(label: "Moderation: \(address)", external: true) { UIApplication.shared.open(url) }
                    .accessibilityIdentifier("me.moderation")
            }
        }
        .sheet(isPresented: $showBlocked) {
            NavigationStack {
                BlockedUsersView(backend: SessionModeration(session: session))
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { showBlocked = false } } }
            }
        }
    }
}

/// Ich › Konto, for App Review 5.1.1(v): "Konto löschen" opens the screen that explains it.
struct MeDeleteAccountRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var router: Router
    @State private var deleting = false

    var body: some View {
        LinkRow(label: "Konto löschen") { deleting = true }
            .accessibilityIdentifier("me.deleteAccount")
            .sheet(isPresented: $deleting) { AccountDeletionSheet(model: model, router: router) }
    }
}
