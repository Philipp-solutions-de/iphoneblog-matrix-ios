// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// A deleted message: a quiet line where it was.
struct OwnDeletedRow: View {
    var body: some View {
        Label("Nachricht gelöscht", systemImage: "trash")
            .font(.system(size: 15).italic())
            .foregroundStyle(Theme.ink3)
            .accessibilityIdentifier("two.message.deleted")
    }
}

#endif
