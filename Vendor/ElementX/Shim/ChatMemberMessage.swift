//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Writing to a member straight from the sheet that a tap on their name opens for those who may
// remove or ban (hub#241). Everyone else gets the app's profile at once, which has the same button.
// Who may be written to, and in which words, is the app's to say.

import Compound
import SwiftUI

/// The way to write to someone: a request, or the conversation there is.
@MainActor
public struct ChatMessageOffer {
    public let title: String
    public let start: () -> Void

    public init(title: String, start: @escaping () -> Void) {
        self.title = title
        self.start = start
    }
}

/// "Profil ansehen", and under it the way to write to them. That one is not there until the app says
/// that this person can be written to: it moves "Mitglied entfernen" down, never up under a finger
/// that aimed at something else.
struct ChatMemberRows<Profile: View>: View {
    let userID: String
    @ViewBuilder let profile: Profile
    @State private var offer: ChatMessageOffer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        profile
            .task(id: userID) { offer = await ChatKitAccount.host?.messageOffer(to: userID) }
        if let offer {
            ListRow(label: .default(title: offer.title, icon: \.chat), kind: .navigationLink {
                dismiss()
                offer.start()
            })
            .accessibilityIdentifier("member.message")
        }
    }
}
