import SwiftUI

/// "Anzeigename ändern" (hub#149). The website keeps and checks the name, so that nobody can pose
/// as staff or a bot; the chat takes it from there. The app opens the website's page for it,
/// `/konto/name/`, which holds the name alone: `/konto/` has the subscription and stays closed in
/// the app (App Review 3.1.3(f), `BlogLinks.isPurchase`).
struct NameChangeRow: View {
    @State private var changing = false

    var body: some View {
        Button { changing = true } label: {
            SettingsRow(label: "Anzeigename ändern", detail: "Im Chat erscheint der neue Name nach wenigen Minuten.") {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("me.changeName")
        .sheet(isPresented: $changing) { NameChangeSheet(blogBase: AccountDeletionSheet.blogBase) }
    }
}

struct NameChangeSheet: View {
    let blogBase: URL
    @Environment(\.dismiss) private var dismiss

    static func pageURL(blogBase: URL) -> URL {
        BlogLinks.withAppView(blogBase.appending(path: "konto/name/"))
    }

    var body: some View {
        NavigationStack {
            AccountWebView(url: Self.pageURL(blogBase: blogBase), blogHost: blogBase.host())
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Anzeigename ändern")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}
