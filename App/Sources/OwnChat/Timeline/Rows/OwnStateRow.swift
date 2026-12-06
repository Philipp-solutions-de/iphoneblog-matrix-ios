// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// An event that is not a message (someone joined, a profile changed): one quiet, centred line.
struct OwnStateRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Theme.ink3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, 6)
            .accessibilityIdentifier("two.state")
    }
}

#endif
