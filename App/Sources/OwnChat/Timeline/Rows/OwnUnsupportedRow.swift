// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// A kind our rows do not draw yet (video, file, poll …): one quiet line naming it. two-media
/// and two-rows replace these one kind at a time.
struct OwnUnsupportedRow: View {
    let what: String

    var body: some View {
        Text("\(what) – in „two“ noch nicht zu sehen")
            .font(.system(size: 14))
            .foregroundStyle(Theme.ink3)
            .accessibilityIdentifier("two.message.unsupported")
    }
}

#endif
