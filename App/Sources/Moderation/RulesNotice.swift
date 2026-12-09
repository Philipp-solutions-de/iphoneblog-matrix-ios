import SwiftUI

/// The rules on the first visit to #one (App Review 1.2, ios#292): a card that says what members
/// agree to with their first post and links the rules page, until "Verstanden".
enum RulesNotice {
    static let shownKey = "rulesNoticeShown"

    /// Test and screenshot runs (IPHONEBLOG_NO_PUSH_PROMPT=1) keep first-visit cards off the
    /// screen, unless a test asks for this one (IPHONEBLOG_RULES_NOTICE=1).
    static func shouldShow(alreadyShown: Bool, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        guard !alreadyShown else { return false }
        if environment["IPHONEBLOG_RULES_NOTICE"] == "1" { return true }
        return environment["IPHONEBLOG_NO_PUSH_PROMPT"] != "1"
    }
}

struct RulesNoticeSlot: View {
    let openRules: () -> Void
    @AppStorage(RulesNotice.shownKey) private var shown = false
    @State private var dismissed = false

    var body: some View {
        if !dismissed, RulesNotice.shouldShow(alreadyShown: shown) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Regeln für #one")
                    .font(Theme.Font.name).foregroundStyle(Theme.ink)
                Text("Mit deinem ersten Beitrag stimmst du den Regeln zu: keine Beleidigungen, keine Hetze, keine Werbung, nichts Rechtswidriges. Beiträge und Personen kannst du melden und blockieren.")
                    .font(Theme.Font.footnote).foregroundStyle(Theme.ink2)
                HStack {
                    Button {
                        shown = true
                        dismissed = true
                    } label: {
                        Text("Verstanden").padding(.horizontal, 18).frame(minHeight: 40)
                    }
                    .buttonStyle(FilledButton(fill: Theme.button))
                    .accessibilityIdentifier("rulesNotice.ok")
                    Button("Regeln lesen", action: openRules)
                        .foregroundStyle(Theme.teal)
                        .padding(.leading, 8)
                        .accessibilityIdentifier("rulesNotice.read")
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.cell, in: RoundedRectangle(cornerRadius: Theme.Size.corner))
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, 8)
            .accessibilityIdentifier("rulesNotice")
        }
    }
}
