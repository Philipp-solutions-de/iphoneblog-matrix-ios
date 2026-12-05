import SwiftUI

/// A poll from another client: its question, read-only. Polls are left out in "one" too.
struct OwnPollRow: View {
    let question: String

    var body: some View {
        Label(question, systemImage: "chart.bar")
            .font(Theme.Font.body)
            .foregroundStyle(Theme.ink2)
            .accessibilityIdentifier("two.message.poll")
    }
}
