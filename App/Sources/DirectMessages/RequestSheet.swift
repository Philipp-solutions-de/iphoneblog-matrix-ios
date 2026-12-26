//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Asking someone for a conversation (hub#234): the button on a profile and the sheet with one text.

#if DIRECT_MESSAGES
import SwiftUI

/// Under a person's name on their profile. Nothing while direct messages are off. Whether this person
/// may be asked is the server's to say, and it is asked on the tap: a no stands under the button.
struct DirectMessageButton: View {
    let userID: String
    let name: String
    @ObservedObject var direct: DirectMessages
    /// Opens the sheet with the text.
    let write: () -> Void
    /// Leaves the profile for a conversation or a request.
    let open: (Router.DirectRoute) -> Void
    @State private var isAsking = false
    @State private var refusal: DirectMessagesFailure?

    var body: some View {
        VStack(spacing: 0) {
            switch direct.offer(for: userID) {
            case .ask?:
                button("Anfrage schreiben", "bubble.left", id: "profile.dm.ask") { Task { await ask() } }
                    // After a no that another tap cannot change: dimmed, for VoiceOver too.
                    .disabled(isAsking || refusal?.isLasting == true)
            case .waiting(let sent)?: button("Anfrage wartet", "clock", id: "profile.dm.waiting") { open(.sent(sent.id)) }
            case .answer(let request)?:
                button("Anfrage beantworten", "bubble.left", id: "profile.dm.answer") { open(direct.requests.count == 1 ? .requests : .request(request.id)) }
            case .conversation(let roomID)?: button("Gespräch öffnen", "bubble.left", id: "profile.dm.open") { open(.conversation(roomID, eventID: nil)) }
            case nil: EmptyView()
            }
            if let refusal { note(refusal.message(name: name)) }
        }
    }

    private func ask() async {
        guard !isAsking else { return }
        isAsking = true
        refusal = nil
        do {
            try await direct.checkMayAsk(userID)
            write()
        } catch { refusal = error }
        isAsking = false
    }

    private func button(_ title: String, _ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent)
            .tint(Theme.teal)
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, 10)
            .accessibilityIdentifier(id)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote).foregroundStyle(Theme.ink3)
            .multilineTextAlignment(.center)
            // The half-high sheet would cut a long one off after its first line.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, 6)
            .accessibilityIdentifier("profile.dm.note")
    }
}

/// One text of at most 140 characters, counted as the server counts them.
struct RequestSheet: View {
    let userID: String
    let name: String
    @ObservedObject var direct: DirectMessages
    let cancel: () -> Void
    let done: () -> Void
    @State private var text = ""
    @State private var isSending = false
    @State private var error: String?
    @FocusState private var isWriting: Bool

    private var limit: Int { direct.answer?.limits.text ?? 140 }
    private var isTooLong: Bool { DirectMessageText.count(text) > limit }
    private var canSend: Bool { DirectMessageText.fits(text, limit: limit) && !isSending }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    MemberAvatar(userID: userID, name: name, size: 40)
                    Text(name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                }
                .accessibilityElement(children: .combine)
                TextField("Worum geht es?", text: $text, axis: .vertical)
                    .font(Theme.Font.reading)
                    .lineLimit(3...8)
                    .focused($isWriting)
                    .padding(14)
                    .background(Theme.cell, in: CardShape.shape)
                    .accessibilityLabel("Deine Anfrage an \(name)")
                    .accessibilityIdentifier("request.field")
                Text(DirectMessagesTexts.hint(count: DirectMessageText.count(text), limit: limit, name: name))
                    .font(Theme.Font.footnote)
                    .foregroundStyle(isTooLong ? .red : Theme.ink3)
                    .accessibilityIdentifier("request.hint")
                if let error {
                    Text(error).font(Theme.Font.footnote).foregroundStyle(.red).accessibilityIdentifier("request.sendError")
                }
                Button { Task { await send() } } label: {
                    HStack(spacing: 8) {
                        if isSending { ProgressView().tint(.white) }
                        Text("Anfrage senden").font(Theme.Font.button)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.buttonHeight)
                    .background(Theme.button.opacity(canSend ? 1 : 0.4), in: CardShape.shape)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityIdentifier("request.send")
            }
            .padding(Theme.Space.page)
        }
        .background(Theme.group)
        .navigationTitle("Anfrage")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", action: cancel).accessibilityIdentifier("request.cancel") }
        }
        .onAppear { isWriting = true }
    }

    private func send() async {
        guard canSend else { return }
        isSending = true
        error = nil
        do {
            try await direct.ask(userID, text: text)
            done()
        } catch {
            self.error = error.message(name: name)
        }
        isSending = false
    }
}

/// Ich › Privatsphäre: whether others may send requests. Open ones and conversations stay.
struct ReceiveRequestsRows: View {
    @ObservedObject var direct: DirectMessages
    /// The choice while the server has not answered it.
    @State private var choice: Bool?
    @State private var error: String?

    var body: some View {
        if direct.isOn, let receive = direct.answer?.receive {
            GroupHeader("Direktnachrichten")
            SettingsGroup {
                SettingsRow(label: "Anfragen empfangen") {
                    Toggle("Anfragen empfangen", isOn: Binding(get: { choice ?? receive }, set: { on in Task { await set(on) } }))
                        .labelsHidden()
                        .accessibilityIdentifier("me.receiveRequests")
                }
            }
            .tint(Theme.tealBright)
            .disabled(choice != nil)
            if let error { note(error, color: .red).accessibilityIdentifier("me.receiveRequests.error") }
            note("Andere #one-Mitglieder können dir eine Anfrage für ein Gespräch zu zweit schreiben. Ausgeschaltet kommt keine neue mehr an. "
                 + "Offene Anfragen und deine Gespräche bleiben. Gilt auch im Web-Chat.")
        }
    }

    private func set(_ on: Bool) async {
        choice = on
        error = nil
        do { try await direct.setReceive(on) } catch { self.error = ReceiveContactsModel.saveFailed }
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
#endif
