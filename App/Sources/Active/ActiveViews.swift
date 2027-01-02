//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only

import IBChatKit
import SwiftUI

/// "Gerade aktiv" on a person's card. Its line is there as long as the server has the dot, so nothing
/// below it moves when the person comes or goes.
struct ActiveLine: View {
    let userID: String
    @ObservedObject var active: ActivePeople

    var body: some View {
        if active.isOn {
            // Only what keeps the place is always there, and nobody hears that: a text that is just clear and
            // `accessibilityHidden`, with an identifier, still stood among what a screen reader finds.
            words.hidden().overlay {
                if ChatActive.shared.person(userID).isActive { words.accessibilityIdentifier("profile.active") }
            }
        }
    }

    private var words: some View {
        Text("Gerade aktiv")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.activeText)
    }
}

/// Ich › Privatsphäre: whether others see this account's green dot, on every device.
struct ShowActiveRows: View {
    @ObservedObject var active: ActivePeople
    /// The choice while the server has not answered it.
    @State private var choice: Bool?
    @State private var failed = false

    var body: some View {
        // A stack, not a Group: an empty Group has no view to run the task on.
        VStack(spacing: 0) {
            if active.isOn, let shows = active.shows {
                GroupHeader("Was andere sehen")
                SettingsGroup {
                    SettingsRow(label: "Zeigen, wenn ich aktiv bin") {
                        Toggle("Zeigen, wenn ich aktiv bin", isOn: Binding(get: { choice ?? shows }, set: { on in Task { await set(on) } }))
                            .labelsHidden()
                            .accessibilityIdentifier("me.showActive")
                    }
                }
                .tint(Theme.tealBright)
                .disabled(choice != nil)
                if failed { note(ReceiveContactsModel.saveFailed, color: .red).accessibilityIdentifier("me.showActive.error") }
                note("Andere #one-Mitglieder sehen einen grünen Punkt an deinem Bild, solange du die App oder den Web-Chat benutzt. "
                     + "Ausgeschaltet sieht ihn niemand, auf keinem deiner Geräte. Die Punkte der anderen siehst du weiter.")
            }
        }
        .task { if active.isOn { await active.readShows() } }
    }

    private func set(_ on: Bool) async {
        choice = on
        failed = await !active.setShows(on)
        choice = nil
    }

    private func note(_ text: String, color: Color = Theme.ink3) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(color)
            .padding(.horizontal, Theme.Space.page + 14)
            .padding(.top, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
