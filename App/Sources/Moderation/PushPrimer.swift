import SwiftUI
import UserNotifications

/// Asks for push permission where it makes sense: on the first visit to #one, after one
/// sentence on what is pushed, not the moment sign-in ends (App Review asks for permission
/// requests in context; Human Interface Guidelines, "Requesting permission").
enum PushPrimer {
    static let askedKey = "pushPrimerShown"

    /// Show the primer only when iOS has not been asked yet and the primer was not dismissed.
    static func shouldShow(status: UNAuthorizationStatus, alreadyShown: Bool) -> Bool {
        status == .notDetermined && !alreadyShown
    }
}

/// The primer as a card at the top of #one: the hub's page (iPhone, compact window) or the
/// Mediathek (wide layout, #439).
struct PushPrimerCard: View {
    /// Its width at most in the wide layout, margins included: a card, not a band across the iPad.
    static let wideWidth: CGFloat = 600

    /// Ask iOS (UNUserNotificationCenter.requestAuthorization), then register.
    let allow: () -> Void
    let later: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mitteilungen")
                .font(Theme.Font.name).foregroundStyle(Theme.ink)
            Text("Wir melden dir neue Artikel, Antworten auf deine Beiträge und Erwähnungen. Was genau, stellst du unter Ich ein.")
                .font(Theme.Font.footnote).foregroundStyle(Theme.ink2)
            HStack {
                Button(action: allow) {
                    Text("Erlauben").padding(.horizontal, 18).frame(minHeight: 40)
                }
                    // It stands only on #one: no teal there (#306); filled buttons in #one are
                    // the neutral grey (Kyrios, 2026-12-05), as "Anmelden".
                    .buttonStyle(FilledButton(fill: Theme.neutralButton))
                    .accessibilityIdentifier("pushPrimer.allow")
                Button("Später", action: later)
                    .foregroundStyle(Theme.oneAccent)
                    .padding(.leading, 8)
            }
        }
        .padding(14)
        .background(Theme.cell, in: RoundedRectangle(cornerRadius: Theme.Size.corner))
        .padding(.horizontal, Theme.Space.page)
    }
}

/// The card where it belongs: at the top of the #one hub's page or of the iPad's Mediathek,
/// scrolling with it (#360, #439), once, until iOS has been asked or the member said "Später".
struct PushPrimerSlot: View {
    @ObservedObject private var push = PushCenter.shared
    @AppStorage(PushPrimer.askedKey) private var shown = false
    /// Gone at the tap, whatever the stored flag reads: a launch argument can mask the defaults
    /// (the UI test sets `-pushPrimerShown NO`), and the card must not wait for the store.
    @State private var dismissed = false

    var body: some View {
        if !dismissed, PushPrimer.shouldShow(status: push.authorization, alreadyShown: shown) {
            PushPrimerCard(
                allow: {
                    shown = true
                    dismissed = true
                    Task { await push.requestPermission() }
                },
                later: {
                    shown = true
                    dismissed = true
                }
            )
            .padding(.vertical, 8)
            // A container: its buttons keep their own identifiers ("pushPrimer.allow").
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pushPrimer")
        }
    }
}
