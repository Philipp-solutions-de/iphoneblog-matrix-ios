import SwiftUI

/// A shared place from another client, as in "one" (Shim/LeftOut.swift): a pin and the text; a
/// tap opens Apple Maps.
struct OwnLocationRow: View {
    let description: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Label(description.isEmpty ? "Standort" : description, systemImage: "mappin.and.ellipse")
                .font(Theme.Font.body)
                .foregroundStyle(Theme.teal)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("two.message.location")
    }
}
