//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// A conversation of two (hub#234): the room's timeline and composer under the other one's picture
// and name, and a menu with the steps Folgen and Stumm.

#if DIRECT_MESSAGES
import IBChatKit
import SwiftUI

struct ConversationScreen: View {
    let roomID: String
    /// A notification's message: the conversation opens there.
    let eventID: String?
    /// The views of the tab it stands in.
    let screens: ChatScreenProviding
    let session: ChatSession
    @ObservedObject var router: Router
    /// On the iPad's card, which has no bar: what the card lifts its content by (PageHeader).
    var card: CGFloat?
    /// On a card, over a list: the way back stands before the name. "Für dich" has its list beside it.
    var goesBack = false
    @ObservedObject private var steps = ChatSteps.shared
    @State private var focused: String?
    @State private var confirmsLeaving = false

    private var person: ForYouModel.Conversation.Person { session.partners[roomID] ?? .init(id: "", name: "Gespräch") }

    var body: some View {
        Group {
            if let card {
                // The thread's header (ResolvedThreadScreen.cardHeader), with the same fade below it.
                timeline.modifier(PageHeader(cardLift: card, goesBack: goesBack) {
                    CardHeader {
                        if goesBack { PageBackButton(id: "direct.back") }
                        title.frame(maxWidth: .infinity, alignment: .leading)
                        // The bar draws the glass on the iPhone; here it is the way back's.
                        menu.font(.system(size: 20)).modifier(BackButtonSurface())
                    }
                })
            } else {
                timeline
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .principal) { title }
                        ToolbarItem(placement: .topBarTrailing) { menu }
                    }
            }
        }
        .confirmationDialog("Gespräch verlassen?", isPresented: $confirmsLeaving, titleVisibility: .visible) {
            Button("Verlassen", role: .destructive) { Task { await leave() } }.accessibilityIdentifier("conversation.confirmLeave")
            Button("Abbrechen", role: .cancel) { }
        } message: {
            Text("Du siehst es danach nicht mehr und kannst nicht zurück. \(person.name) kann weiter lesen, was ihr geschrieben habt.")
        }
    }

    private var timeline: some View {
        screens.roomScreenUnderBar(roomID: roomID, host: session)
            .id(roomID)
            // A push for a later message moves the open conversation there; coming back to it does not.
            .task(id: eventID) {
                guard let eventID, focused != eventID else { return }
                focused = eventID
                screens.focus(roomID: roomID, eventID: eventID, isNews: true)
            }
    }

    private var title: some View {
        Button { openProfile() } label: {
            HStack(spacing: 8) {
                MemberAvatar(userID: person.id, name: person.name, roomID: roomID, size: 30)
                    .activeDot(person.id, size: 30, on: Theme.background)
                Text(person.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                if steps.room(roomID) == .muted { ChatStepSign(step: .muted).foregroundStyle(Theme.ink3) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([person.name, steps.room(roomID) == .muted ? ChatStepSign.spoken(.muted) : nil].compactMap(\.self).joined(separator: ", "))
        .activeValue(person.id)
        .accessibilityHint("Öffnet das Profil")
        .accessibilityAddTraits([.isButton, .isHeader])
        .accessibilityIdentifier("conversation.title")
    }

    private var menu: some View {
        Menu {
            if steps.actions != nil {
                ChatStepPicker(step: steps.room(roomID), steps: ChatStepPicker.conversationSteps) { steps.choose($0, roomID: roomID) }
            }
            // Blockieren and Melden are there, as for everyone.
            Button { openProfile() } label: { Label("Profil ansehen", systemImage: "person.crop.circle") }
                .disabled(person.id.isEmpty)
            Button(role: .destructive) { confirmsLeaving = true } label: {
                Label("Gespräch verlassen", systemImage: "rectangle.portrait.and.arrow.right")
            }
        } label: {
            let side: CGFloat = card == nil ? 36 : 44
            Image(systemName: "ellipsis").frame(width: side, height: side).contentShape(Rectangle())
        }
        .accessibilityLabel("Mehr")
        .accessibilityIdentifier("conversation.menu")
    }

    private func openProfile() {
        if !person.id.isEmpty { session.openUser(userID: person.id) }
    }

    /// Matrix's own leave: nobody can come back in, a new request can follow.
    private func leave() async {
        do {
            guard let room = try session.client.getRoom(roomId: roomID) else { return }
            try await room.leave()
            router.closeConversation(roomID)
        } catch {
            router.notice = "Das hat nicht geklappt. Versuch es noch einmal."
        }
    }
}
#endif
