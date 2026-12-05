import SwiftUI

/// A message of a kind no row draws (an encrypted one, an unknown event): one quiet line.
struct OwnUnsupportedRow: View {
    let what: String

    var body: some View {
        Text(what)
            .font(.system(size: 14))
            .italic()
            .foregroundStyle(Theme.ink3)
            .accessibilityIdentifier("two.message.unsupported")
    }
}
