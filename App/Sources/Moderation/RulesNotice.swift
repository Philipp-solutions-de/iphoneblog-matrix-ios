import SwiftUI

/// The rules on the first visit to #one (App Review 1.2, ios#292): a card that says what members
/// agree to with their first post and links the rules page, until "Verstanden".
enum RulesNotice {
    static let shownKey = RulesAgreement.key

    /// Test and screenshot runs (IPHONEBLOG_NO_PUSH_PROMPT=1) keep first-visit cards off the
    /// screen, unless a test asks for this one (IPHONEBLOG_RULES_NOTICE=1).
    static func shouldShow(alreadyShown: Bool, environment: [String: String] = TestSwitches.environment) -> Bool {
        guard !alreadyShown else { return false }
        if environment["IPHONEBLOG_RULES_NOTICE"] == "1" { return true }
        return environment["IPHONEBLOG_NO_PUSH_PROMPT"] != "1"
    }

    /// A UI test that starts from a first visit (IPHONEBLOG_RULES_RESET=1): both stores forget
    /// the card, once per launch, before it is first asked.
    static let resetForTests: Void = {
        #if DEBUG
        if TestSwitches.isOn("IPHONEBLOG_RULES_RESET") {
            RulesAgreement.defaults?.removeObject(forKey: shownKey)
            UserDefaults.standard.removeObject(forKey: shownKey)
        }
        #endif
    }()
}

struct RulesNoticeSlot: View {
    let openRules: () -> Void
    /// In the app group, shared with the share extension (RulesAgreement); the app's own
    /// defaults held it before 1.1.
    @AppStorage(RulesNotice.shownKey, store: RulesAgreement.defaults) private var shown = false
    @AppStorage(RulesNotice.shownKey) private var shownBefore = false
    @State private var dismissed = false

    init(openRules: @escaping () -> Void) {
        _ = RulesNotice.resetForTests
        RulesAgreement.carryOver()
        self.openRules = openRules
    }

    var body: some View {
        if !dismissed, RulesNotice.shouldShow(alreadyShown: shown || shownBefore) {
            VStack(alignment: .leading, spacing: 10) {
                Text(RulesAgreement.title)
                    .font(Theme.Font.name).foregroundStyle(Theme.ink)
                Text(RulesAgreement.text)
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
